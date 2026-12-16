import Foundation

struct GalleryPlan: Equatable {
    let group: String
    let title: String
    let albums: [GalleryAlbum]
}
struct GalleryTicket: Equatable {
    let revision: UUID
    let route: UUID
    let serial: UUID
    let request: GalleryRequest
}
enum GalleryPhase: Equatable {
    case idle, opening, initial, ready, paging, stale, blocked
}
struct GalleryProgress: Equatable {
    let group: String
    let album: GalleryAlbum
    var next: GalleryPosition?
    var firstPageAccepted: Bool
    var acceptedCursors: Set<String>
}
enum GalleryDemand: Equatable {
    case first(String)
    case more(group: String, album: String)
}
struct GalleryReadState: Equatable {
    var revision: UUID
    var route: UUID
    var phase: GalleryPhase
    var version: GalleryVersion?
    var plans: [GalleryPlan]
    var aggregateLegacy: Bool
    var progress: [String: GalleryProgress]
    var pending: [GalleryDemand]
    var later: [GalleryPlan]
    var active: GalleryTicket?
    var interrupted: GalleryRequest?
    var failed: GalleryRequest?
    var failure: GalleryFailure?
    var usedLegacyFallback: Bool
    var usedReopen: Bool
    var hasCommittedContent: Bool
    var partial: Bool
    var scrolled: Bool

    static let pageLimit = 36

    static let initial = GalleryReadState(
        revision: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!,
        route: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!,
        phase: .idle, version: nil, plans: [], aggregateLegacy: false, progress: [:], pending: [], later: [],
        active: nil, interrupted: nil, failed: nil, failure: nil, usedLegacyFallback: false, usedReopen: false,
        hasCommittedContent: false, partial: false, scrolled: false)

    /// One real album appears in one group. An empty V1 root id becomes the only `__legacy_all__` plan.
    static func plans(for summary: GallerySummary) -> (plans: [GalleryPlan], aggregateLegacy: Bool) {
        if case .v1 = summary.version, let root = summary.albums.first(where: { $0.id.isEmpty }) {
            guard root.count > 0 else { return ([], true) }
            let title = root.name.isEmpty ? "手机存储" : root.name
            return ([GalleryPlan(group: "__legacy_all__", title: title, albums: [root])], true)
        }
        let byID = summary.albums.reduce(into: [String: GalleryAlbum]()) { $0[$1.id] = $1 }
        let grouped = PhotoGroups.plan(summary.albums.map { PhotoAlbumRef(id: $0.id, name: $0.name, count: $0.count) })
        let plans = grouped.map { group in
            GalleryPlan(group: group.id, title: group.title, albums: group.albums.compactMap { byID[$0.id] })
        }
        return (plans, false)
    }
}

enum GalleryEvent: Equatable {
    case begin(revision: UUID, route: UUID, fresh: Bool, preference: GalleryPreference)
    case summary(GalleryTicket, GallerySummary, [GalleryPlan], aggregateLegacy: Bool)
    case page(GalleryTicket, GalleryPage)
    case failed(GalleryTicket, GalleryFailure)
    case scroll
    case loadNextGroup
    case loadMore(String)
    /// The next group’s first page, without treating the list as scrolled.
    case reveal
    /// Further pages of one group, without treating the list as scrolled.
    case fill(String)
    case retry
    case resume
    case expire
    case cancel
}
enum GalleryEffect: Equatable {
    case cancelActive
    case send(GalleryTicket)
    case commit(group: String, page: GalleryPage, replaceOld: Bool)
    case showEmpty
    case report(GalleryFailure)
}
protocol GalleryReducing {
    mutating func apply(_ event: GalleryEvent, newID: () -> UUID) -> [GalleryEffect]
}

extension GalleryReadState: GalleryReducing {
    mutating func apply(_ event: GalleryEvent, newID: () -> UUID) -> [GalleryEffect] {
        switch event {
        case .begin(let revision, let route, let fresh, let preference):
            return begin(revision: revision, route: route, fresh: fresh, preference: preference, newID: newID)
        case .summary(let ticket, let summary, let plans, let aggregateLegacy):
            return acceptSummary(ticket, summary, plans, aggregateLegacy, newID: newID)
        case .page(let ticket, let page):
            return acceptPage(ticket, page, newID: newID)
        case .failed(let ticket, let failure):
            return acceptFailure(ticket, failure, newID: newID)
        case .scroll:
            guard !scrolled else { return [] }
            scrolled = true
            return []
        case .loadNextGroup:
            return loadNextGroup(newID)
        case .loadMore(let group):
            return loadMore(group, newID)
        case .reveal:
            return reveal(newID)
        case .fill(let group):
            return fill(group, newID)
        case .retry:
            return retry(newID)
        case .resume:
            return resume(newID)
        case .expire:
            return expire()
        case .cancel:
            return cancel()
        }
    }

    private mutating func begin(revision: UUID, route: UUID, fresh: Bool, preference: GalleryPreference, newID: () -> UUID) -> [GalleryEffect] {
        var effects: [GalleryEffect] = []
        if active != nil { effects.append(.cancelActive) }
        self.revision = revision
        self.route = route
        clearRound(keepBudgets: false)
        phase = .opening
        let ticket = summaryTicket(preference, fresh: fresh, newID: newID)
        active = ticket
        effects.append(.send(ticket))
        return effects
    }

    private mutating func acceptSummary(_ ticket: GalleryTicket, _ summary: GallerySummary, _ plans: [GalleryPlan], _ aggregateLegacy: Bool, newID: () -> UUID) -> [GalleryEffect] {
        guard matches(ticket), isSummary(ticket.request) else { return [] }
        version = summary.version
        self.plans = plans
        self.aggregateLegacy = aggregateLegacy
        partial = summary.partial
        active = nil
        var nextProgress: [String: GalleryProgress] = [:]
        for plan in plans {
            for album in plan.albums {
                nextProgress[album.id] = GalleryProgress(
                    group: plan.group, album: album, next: firstPosition(summary.version),
                    firstPageAccepted: false, acceptedCursors: [])
            }
        }
        progress = nextProgress
        let pageable = plans.contains { $0.albums.contains { $0.count > 0 } }
        if !pageable {
            let claimed = summary.albums.contains { $0.count > 0 }
            if summary.partial || claimed {
                return block(.malformed, ticket.request)
            }
            phase = .ready
            return [.showEmpty]
        }
        pending = plans.prefix(3).flatMap { plan in plan.albums.map { GalleryDemand.first($0.id) } }
        later = Array(plans.dropFirst(3))
        return sendHead(newID)
    }

    private mutating func acceptPage(_ ticket: GalleryTicket, _ page: GalleryPage, newID: () -> UUID) -> [GalleryEffect] {
        guard matches(ticket), case .items(let requested) = ticket.request, requested == page.request else { return [] }
        guard versionAgrees(requested.position) else { return block(.malformed, ticket.request) }
        if page.rows.isEmpty, page.next != nil { return block(.malformed, ticket.request) }
        let albumID = requested.album
        guard var row = progress[albumID] else { return [] }
        if case .cursor(_, let value, _) = page.next, let value, row.acceptedCursors.contains(value) {
            return block(.malformed, ticket.request)
        }
        if case .cursor(_, let value, _) = page.next, let value { row.acceptedCursors.insert(value) }
        row.next = page.next
        row.firstPageAccepted = true
        progress[albumID] = row
        if pending.first.map(Self.albumID) == albumID { pending.removeFirst() }
        if interrupted == ticket.request { interrupted = nil }
        active = nil
        let replaceOld = !hasCommittedContent && !page.rows.isEmpty
        if replaceOld { hasCommittedContent = true }
        if page.partial { partial = true }
        failed = nil
        failure = nil
        var effects: [GalleryEffect] = [.commit(group: row.group, page: page, replaceOld: replaceOld)]
        if pending.isEmpty {
            phase = .ready
            return effects
        }
        effects.append(contentsOf: sendHead(newID))
        return effects
    }

    private mutating func acceptFailure(_ ticket: GalleryTicket, _ failure: GalleryFailure, newID: () -> UUID) -> [GalleryEffect] {
        guard matches(ticket) else { return [] }
        if case .remote(.unsupported) = failure,
           case .albums(.preferV2, let fresh) = ticket.request,
           !usedLegacyFallback {
            usedLegacyFallback = true
            active = nil
            phase = .opening
            let next = summaryTicket(.legacy, fresh: fresh, newID: newID)
            active = next
            return [.send(next)]
        }
        if case .remote(.expired) = failure, !usedReopen {
            let preference = reopenPreference(ticket.request)
            usedReopen = true
            revision = newID()
            clearRound(keepBudgets: true)
            phase = .opening
            let next = summaryTicket(preference, fresh: false, newID: newID)
            active = next
            return [.send(next)]
        }
        return block(failure, ticket.request)
    }

    private mutating func loadNextGroup(_ newID: () -> UUID) -> [GalleryEffect] {
        guard scrolled, phase != .stale, active == nil, failure == nil, pending.isEmpty, !later.isEmpty else { return [] }
        let plan = later.removeFirst()
        pending = plan.albums.filter { $0.count > 0 }.map { .first($0.id) }
        guard !pending.isEmpty else { return [] }
        return sendHead(newID)
    }

    private mutating func loadMore(_ group: String, _ newID: () -> UUID) -> [GalleryEffect] {
        return pageGroup(group, requireScroll: true, newID)
    }

    /// The folded list can bring in the next group while its tail is on screen. That does not open every later page.
    private mutating func reveal(_ newID: () -> UUID) -> [GalleryEffect] {
        guard phase != .stale, active == nil, failure == nil, pending.isEmpty, !later.isEmpty else { return [] }
        let plan = later.removeFirst()
        pending = plan.albums.filter { $0.count > 0 }.map { .first($0.id) }
        guard !pending.isEmpty else { return [] }
        return sendHead(newID)
    }

    /// An expanded group keeps paging until its own albums are finished.
    private mutating func fill(_ group: String, _ newID: () -> UUID) -> [GalleryEffect] {
        return pageGroup(group, requireScroll: false, newID)
    }

    private mutating func pageGroup(_ group: String, requireScroll: Bool, _ newID: () -> UUID) -> [GalleryEffect] {
        guard (!requireScroll || scrolled), phase != .stale, active == nil, failure == nil, pending.isEmpty,
              let plan = plans.first(where: { $0.group == group }) else { return [] }
        let additions = plan.albums.compactMap { album -> GalleryDemand? in
            guard let row = progress[album.id], row.group == group, row.firstPageAccepted, row.next != nil else { return nil }
            return .more(group: group, album: album.id)
        }
        guard !additions.isEmpty else { return [] }
        pending = additions
        return sendHead(newID)
    }

    private mutating func retry(_ newID: () -> UUID) -> [GalleryEffect] {
        guard phase == .blocked, active == nil, let request = failed, let failure, canRetry(failure) else { return [] }
        self.failure = nil
        failed = nil
        return send(request, newID)
    }

    private mutating func resume(_ newID: () -> UUID) -> [GalleryEffect] {
        guard active == nil else { return [] }
        if phase == .stale {
            let preference = reopenPreference(interrupted ?? failed)
            interrupted = nil
            revision = newID()
            clearRound(keepBudgets: false)
            phase = .opening
            let ticket = summaryTicket(preference, fresh: true, newID: newID)
            active = ticket
            return [.send(ticket)]
        }
        if let request = failed, let failure, canRetry(failure) {
            self.failure = nil
            failed = nil
            return send(request, newID)
        }
        if failed != nil { return [] }
        if let request = interrupted {
            interrupted = nil
            return send(request, newID)
        }
        return []
    }

    private mutating func expire() -> [GalleryEffect] {
        var effects: [GalleryEffect] = []
        if let active {
            if interrupted == nil { interrupted = active.request }
            effects.append(.cancelActive)
            self.active = nil
        }
        phase = .stale
        return effects
    }

    private mutating func cancel() -> [GalleryEffect] {
        scrolled = false
        guard let active else { return [] }
        if interrupted == nil { interrupted = active.request }
        self.active = nil
        return [.cancelActive]
    }

    private mutating func sendHead(_ newID: () -> UUID) -> [GalleryEffect] {
        guard let demand = pending.first else {
            phase = .ready
            return []
        }
        let album = Self.albumID(demand)
        guard let row = progress[album], let position = row.next else { return [] }
        if case .more(let group, _) = demand, row.group != group { return [] }
        let request = GalleryRequest.items(GalleryPageRequest(album: album, position: position, limit: Self.pageLimit))
        return send(request, newID)
    }

    private mutating func send(_ request: GalleryRequest, _ newID: () -> UUID) -> [GalleryEffect] {
        let ticket = GalleryTicket(revision: revision, route: route, serial: newID(), request: request)
        active = ticket
        phase = requestPhase(request)
        return [.send(ticket)]
    }

    private mutating func summaryTicket(_ preference: GalleryPreference, fresh: Bool, newID: () -> UUID) -> GalleryTicket {
        GalleryTicket(revision: revision, route: route, serial: newID(), request: .albums(preference, fresh: fresh))
    }

    private func requestPhase(_ request: GalleryRequest) -> GalleryPhase {
        if isSummary(request) { return .opening }
        let firstIDs = plans.prefix(3).flatMap(\.albums).map(\.id)
        if firstIDs.contains(where: { progress[$0]?.firstPageAccepted != true }) { return .initial }
        return .paging
    }

    private func firstPosition(_ version: GalleryVersion) -> GalleryPosition {
        switch version {
        case .v1: return .offset(0)
        case .v2(let snapshot): return .cursor(snapshot: snapshot, value: nil, expectedStart: 0)
        }
    }

    private func versionAgrees(_ position: GalleryPosition) -> Bool {
        switch (version, position) {
        case (.v1, .offset), (.v2, .cursor): return true
        default: return false
        }
    }

    private func reopenPreference(_ request: GalleryRequest?) -> GalleryPreference {
        if case .albums(let preference, _) = request { return preference }
        if case .v2 = version { return .preferV2 }
        return .legacy
    }

    private func canRetry(_ failure: GalleryFailure) -> Bool {
        switch failure {
        case .remote(.source), .remote(.busy), .remote(.timeout), .transport: return true
        default: return false
        }
    }

    private mutating func block(_ failure: GalleryFailure, _ request: GalleryRequest) -> [GalleryEffect] {
        active = nil
        phase = .blocked
        failed = request
        self.failure = failure
        return [.report(failure)]
    }

    private mutating func clearRound(keepBudgets: Bool) {
        phase = .idle
        version = nil
        plans = []
        aggregateLegacy = false
        progress = [:]
        pending = []
        later = []
        active = nil
        interrupted = nil
        failed = nil
        failure = nil
        hasCommittedContent = false
        partial = false
        scrolled = false
        if !keepBudgets {
            usedLegacyFallback = false
            usedReopen = false
        }
    }

    private func matches(_ ticket: GalleryTicket) -> Bool {
        active == ticket && revision == ticket.revision && route == ticket.route
    }

    private func isSummary(_ request: GalleryRequest) -> Bool {
        if case .albums = request { return true }
        return false
    }

    private static func albumID(_ demand: GalleryDemand) -> String {
        switch demand {
        case .first(let id): return id
        case .more(_, let album): return album
        }
    }
}
