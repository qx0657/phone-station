import Combine
import Foundation

/// The phone a cached page belongs to. A token rotation or a local/remote channel switch keeps it;
/// another gateway or another adb device starts a separate cache.
struct LibraryCacheKey: Hashable {
    let endpoint: String
    let device: String?
}

/// What a page does when it appears: read with a loading state, refresh behind the shown result, or keep it.
enum LibraryFreshness: Equatable {
    case missing, stale, fresh

    /// `maxAge == nil` keeps a result until the user refreshes. A cleared `loadedAt` marks a known change.
    static func judge(hasValue: Bool, loadedAt: Date?, maxAge: TimeInterval?, now: Date) -> Self {
        guard hasValue else { return .missing }
        guard let loadedAt else { return .stale }
        guard let maxAge else { return .fresh }
        return now.timeIntervalSince(loadedAt) >= maxAge ? .stale : .fresh
    }
}

/// Page reads held by Station, so switching sidebar pages shows the last result at once.
/// Reads run outside the view and finish even after the page is left.
@MainActor
final class LibraryStore<Item: Hashable, Value>: ObservableObject {
    struct Slot {
        var value: Value?
        var loadedAt: Date?
        var loading = false
        var failure = ""
        /// A read is running behind content that stays on screen.
        var refreshing: Bool { loading && value != nil }
        /// Nothing to show yet and no failure: the page shows its loading state.
        var waiting: Bool { value == nil && failure.isEmpty }
        /// A failure only replaces the page when nothing was read before.
        var blockingFailure: String { value == nil ? failure : "" }
        var refreshFailure: String { value == nil || loading ? "" : failure }
    }

    @Published private(set) var slots: [Item: Slot] = [:]
    let maxAge: TimeInterval?
    let capacity: Int
    private let clock: () -> Date
    private var owner: LibraryCacheKey?
    private var reads: [Item: (session: AnyHashable, id: Int, task: Task<Void, Never>)] = [:]
    private var nextRead = 0

    init(maxAge: TimeInterval?, capacity: Int = 1, clock: @escaping () -> Date = Date.init) {
        self.maxAge = maxAge
        self.capacity = max(1, capacity)
        self.clock = clock
    }

    func slot(_ item: Item, owner: LibraryCacheKey) -> Slot {
        owner == self.owner ? slots[item] ?? Slot() : Slot()
    }

    func freshness(_ item: Item, owner: LibraryCacheKey) -> LibraryFreshness {
        let current = slot(item, owner: owner)
        return LibraryFreshness.judge(hasValue: current.value != nil, loadedAt: current.loadedAt, maxAge: maxAge, now: clock())
    }

    /// Call when a page appears. `session` is the route the reply is bound to; a newer route replaces an older read.
    func ensure(_ item: Item, owner: LibraryCacheKey, session: AnyHashable,
                fetch: @escaping @MainActor () async throws -> Value) {
        adopt(owner)
        if let read = reads[item] {
            if read.session == session { return }
            // The older route refuses its reply, so the wanted read restarts on the current one.
            start(item, session: session, fetch: fetch)
            return
        }
        guard freshness(item, owner: owner) != .fresh else { return }
        start(item, session: session, fetch: fetch)
    }

    /// The user asked to refresh, or this page just changed what the phone holds.
    func reload(_ item: Item, owner: LibraryCacheKey, session: AnyHashable,
                fetch: @escaping @MainActor () async throws -> Value) {
        adopt(owner)
        start(item, session: session, fetch: fetch)
    }

    /// Show a disk copy at once. A later ensure still refreshes because the copy is not marked fresh.
    func present(_ item: Item, owner: LibraryCacheKey, _ value: Value) {
        adopt(owner)
        if slots[item]?.value != nil { return }
        var current = slots[item] ?? Slot()
        current.value = value
        current.loadedAt = nil
        slots[item] = current
    }

    /// Show rows already read while this item's fetch is still collecting later pages.
    func reveal(_ item: Item, owner: LibraryCacheKey, _ value: Value) {
        guard owner == self.owner, reads[item] != nil, var current = slots[item] else { return }
        current.value = value
        slots[item] = current
    }

    /// Apply a change already confirmed by the phone without another read.
    func edit(_ item: Item, owner: LibraryCacheKey, _ change: (inout Value) -> Void) {
        guard owner == self.owner, var current = slots[item], var value = current.value else { return }
        change(&value)
        current.value = value
        slots[item] = current
    }

    /// Keep shown results but refresh them on the next visit, after a change made from another page.
    func expire(owner: LibraryCacheKey, except kept: Item? = nil) {
        guard owner == self.owner else { return }
        for item in slots.keys where item != kept { slots[item]?.loadedAt = nil }
    }

    private func adopt(_ next: LibraryCacheKey) {
        guard next != owner else { return }
        for read in reads.values { read.task.cancel() }
        reads = [:]
        slots = [:]
        owner = next
    }

    private func start(_ item: Item, session: AnyHashable, fetch: @escaping @MainActor () async throws -> Value) {
        reads[item]?.task.cancel()
        nextRead += 1
        let id = nextRead
        var current = slots[item] ?? Slot()
        current.loading = true
        current.failure = ""
        slots[item] = current
        let task = Task { @MainActor [weak self] in
            let result: Result<Value, Error>
            do { result = .success(try await fetch()) } catch { result = .failure(error) }
            self?.finish(item, id: id, result)
        }
        reads[item] = (session, id, task)
        trim(keeping: item)
    }

    private func finish(_ item: Item, id: Int, _ result: Result<Value, Error>) {
        guard reads[item]?.id == id else { return }
        reads[item] = nil
        guard var current = slots[item] else { return }
        current.loading = false
        switch result {
        case .success(let value):
            current.value = value
            current.loadedAt = clock()
            current.failure = ""
        case .failure(let error):
            // A route change refuses the reply; the rebuilt page asks again on the new route.
            if !(error is CancellationError) { current.failure = error.localizedDescription }
        }
        slots[item] = current
    }

    private func trim(keeping kept: Item) {
        while slots.count > capacity {
            let victim = slots.filter { $0.key != kept && reads[$0.key] == nil }
                .min { ($0.value.loadedAt ?? .distantPast) < ($1.value.loadedAt ?? .distantPast) }?.key
            guard let victim else { return }
            slots[victim] = nil
        }
    }
}

/// Small per-phone values fetched in batches, such as app icons.
@MainActor
final class LibraryShelf<Value>: ObservableObject {
    @Published private(set) var items: [String: Value] = [:]
    let capacity: Int
    private var owner: LibraryCacheKey?

    init(capacity: Int) { self.capacity = max(1, capacity) }

    func value(_ key: String, owner: LibraryCacheKey) -> Value? {
        owner == self.owner ? items[key] : nil
    }

    func merge(_ found: [String: Value], owner: LibraryCacheKey) {
        if owner != self.owner { items = [:]; self.owner = owner }
        guard !found.isEmpty else { return }
        var next = items.count + found.count > capacity ? [:] : items
        next.merge(found) { _, new in new }
        items = next
    }
}
