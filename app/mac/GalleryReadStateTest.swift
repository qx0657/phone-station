import Foundation

/// Pure events for one gallery read. This file never constructs `ClipboardRPC`.
@main
enum GalleryReadStateTest {
    static let revision = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
    static let route = UUID(uuidString: "20000000-0000-0000-0000-000000000001")!
    static let snap = "0123456789abcdef0123456789abcdef"
    static let cursor = "0123456789abcdef0123456789abcdef.1.1"

    static func main() {
        initialState()
        plansFollowGroups()
        negotiation()
        sequence()
        retriesOnlyThemselves()
        lateCancelAndReopen()
        emptyAndLegacy()
        cursorsAndVersion()
        expandedFillWithoutScroll()
        print("GalleryReadStateTest ok")
    }

    static func initialState() {
        let state = GalleryReadState.initial
        same(state.phase, .idle)
        precondition(state.version == nil && state.active == nil && state.interrupted == nil)
        precondition(state.failed == nil && state.failure == nil)
        precondition(state.plans.isEmpty && state.pending.isEmpty && state.later.isEmpty && state.progress.isEmpty)
        precondition(!state.aggregateLegacy && !state.usedLegacyFallback && !state.usedReopen)
        precondition(!state.hasCommittedContent && !state.partial && !state.scrolled)
        same(GalleryReadState.pageLimit, 36)
    }

    static func plansFollowGroups() {
        let summary = library(version: .v2(snapshot: snap))
        let (plans, aggregate) = GalleryReadState.plans(for: summary)
        same(plans.map(\.group), ["camera", "screenshots", "wechat", "other:其他"], plans.map(\.group).joined(separator: ","))
        same(plans.map(\.title), ["相机", "截图", "微信", "其他"])
        same(plans[0].albums.map(\.id), ["DCIM/Camera", "Vendor/Camera"])
        precondition(!aggregate, "v2 plans are not the legacy aggregate")
        precondition(plans.flatMap(\.albums).allSatisfy { $0.count > 0 })
        precondition(!plans.flatMap(\.albums).map(\.id).contains("all"))
        precondition(!plans.flatMap(\.albums).map(\.id).contains("Empty/Camera"))
    }

    static func negotiation() {
        var albums: [[String]] = []
        func open(_ preference: GalleryPreference, fresh: Bool) -> (Machine, GalleryTicket) {
            let machine = Machine()
            let ticket = machine.begin(preference, fresh: fresh)
            albums.append([albumOf(ticket)])
            return (machine, ticket)
        }

        let v1 = open(.preferV2, fresh: false)
        let v1Summary = GallerySummary(version: .v1, albums: [cameraAlbum], partial: false)
        let v1Effects = v1.0.summary(v1.1, v1Summary)
        same(v1.0.state.version, .v1)
        precondition(!v1.0.state.usedLegacyFallback, "a complete old summary is not a downgrade")
        same(sentAlbums(v1Effects), ["DCIM/Camera"])
        precondition(albumsCalls(v1.0) == 1, "legal v1 uses one albums call")

        let v2 = open(.preferV2, fresh: false)
        _ = v2.0.summary(v2.1, GallerySummary(version: .v2(snapshot: snap), albums: [all(1), cameraAlbum], partial: false))
        same(v2.0.state.version, .v2(snapshot: snap))
        precondition(albumsCalls(v2.0) == 1, "legal v2 uses one albums call")

        let once = open(.preferV2, fresh: true)
        let downgraded = onlySend(once.0.apply(.failed(once.1, .remote(.unsupported))))
        same(downgraded.request, .albums(.legacy, fresh: true))
        same(downgraded.revision, revision, "downgrade stays in the same revision")
        precondition(once.0.state.usedLegacyFallback && once.0.state.phase == .opening)
        _ = once.0.summary(downgraded, v1Summary)
        same(once.0.state.version, .v1)
        precondition(albumsCalls(once.0) == 2, "one refusal then v1 is two albums calls")

        let twice = open(.preferV2, fresh: false)
        let legacy = onlySend(twice.0.apply(.failed(twice.1, .remote(.unsupported))))
        let second = twice.0.apply(.failed(legacy, .remote(.unsupported)))
        same(second, [.report(.remote(.unsupported))])
        precondition(twice.0.state.phase == .blocked && twice.0.state.usedLegacyFallback)
        precondition(twice.0.apply(.retry).isEmpty && twice.0.apply(.resume).isEmpty, "a second refusal does not send again")
        precondition(albumsCalls(twice.0) == 2, "two refusals stop at two albums calls")

        for failure in nonDowngrades {
            let machine = Machine()
            let ticket = machine.begin(.preferV2, fresh: false)
            let effects = machine.apply(.failed(ticket, failure))
            same(effects, [.report(failure)], "\(failure) must not downgrade")
            precondition(!machine.state.usedLegacyFallback && machine.state.phase == .blocked)
            precondition(albumsCalls(machine) == 1, "\(failure) uses one albums call")
        }

        let page = open(.preferV2, fresh: false)
        _ = page.0.summary(page.1, GallerySummary(version: .v2(snapshot: snap), albums: [all(2), cameraAlbum], partial: false))
        let inFlight = page.0.state.active!
        let mismatched = GalleryPage(
            request: GalleryPageRequest(album: "DCIM/Camera", position: .offset(0), limit: 36),
            rows: [row("DCIM/Camera")], next: nil, partial: false)
        let before = page.0.state
        same(page.0.apply(.page(inFlight, mismatched)), [])
        same(page.0.state, before, "a v1 page cannot join a v2 generation")
        same(page.0.apply(.failed(inFlight, .malformed)), [.report(.malformed)])
        precondition(page.0.state.progress["DCIM/Camera"]?.firstPageAccepted == false)
        precondition(!page.0.state.hasCommittedContent, "a rejected page is not committed")
    }

    static func sequence() {
        let machine = Machine()
        let summaryTicket = machine.begin(.preferV2, fresh: false)
        let opened = machine.summary(summaryTicket, library(version: .v2(snapshot: snap)))
        let a1 = onlySend(opened)
        same(albumOf(a1), "DCIM/Camera")
        same(limitOf(a1), 36)
        same(machine.state.pending.map(Self.demandAlbum), ["DCIM/Camera", "Vendor/Camera", "Pictures/Screenshots", "Tencent/MicroMsg"])
        same(machine.state.later.map(\.group), ["other:其他"])
        same(machine.state.phase, .initial)
        precondition(machine.apply(.loadNextGroup).isEmpty, "the fourth group waits for a scroll")

        let nextA = GalleryPosition.cursor(snapshot: snap, value: cursor, expectedStart: 1)
        let afterA = machine.apply(.page(a1, page(a1, rows: [row("DCIM/Camera")], next: nextA)))
        let b1 = commitThenSend(afterA, group: "camera", replaceOld: true)
        same(albumOf(b1), "Vendor/Camera")
        precondition(machine.state.hasCommittedContent)
        precondition(machine.state.progress["DCIM/Camera"]?.acceptedCursors == [cursor])
        let committedA = machine.state.progress["DCIM/Camera"]

        let failedB = machine.apply(.failed(b1, .remote(.timeout)))
        same(failedB, [.report(.remote(.timeout))])
        same(machine.state.phase, .blocked)
        same(machine.state.progress["DCIM/Camera"], committedA, "the first album stays committed once")
        precondition(machine.state.progress["Vendor/Camera"]?.firstPageAccepted == false)
        same(machine.state.pending.map(Self.demandAlbum), ["Vendor/Camera", "Pictures/Screenshots", "Tencent/MicroMsg"])
        precondition(machine.state.later.map(\.group) == ["other:其他"])

        let retried = machine.apply(.retry)
        let b2 = onlySend(retried)
        precondition(b2.serial != b1.serial && b2.request == b1.request && b2.revision == b1.revision)
        same(machine.state.phase, .initial)
        precondition(machine.apply(.retry).isEmpty, "one retry is in flight")
        let afterB = machine.apply(.page(b2, page(b2, rows: [row("Vendor/Camera", "b.jpg")], next: nil)))
        let c1 = commitThenSend(afterB, group: "camera", replaceOld: false)

        let afterC = machine.apply(.page(c1, page(c1, rows: [row("Pictures/Screenshots")], next: nil)))
        let d1 = commitThenSend(afterC, group: "screenshots", replaceOld: false)
        let afterD = machine.apply(.page(d1, page(d1, rows: [row("Tencent/MicroMsg")], next: nil)))
        same(afterD.count, 1)
        guard case .commit(let group, _, false) = afterD[0] else { fail("d1 should only commit, got \(afterD)") }
        same(group, "wechat")
        same(machine.state.phase, .ready)
        precondition(machine.state.later.map(\.group) == ["other:其他"], "the fourth group is still waiting")
        precondition(machine.apply(.loadNextGroup).isEmpty)

        same(machine.apply(.scroll), [])
        precondition(machine.apply(.scroll).isEmpty, "a second scroll does not send")
        let e1 = onlySend(machine.apply(.loadNextGroup))
        same(albumOf(e1), "Download/Album")
        same(machine.state.phase, .paging)
        precondition(machine.apply(.loadNextGroup).isEmpty, "the next group waits until this one returns")
        _ = machine.apply(.page(e1, page(e1, rows: [row("Download/Album")], next: nil)))
        same(machine.state.phase, .ready)

        let a2 = onlySend(machine.apply(.loadMore("camera")))
        same(albumOf(a2), "DCIM/Camera")
        same(positionOf(a2), nextA, "the camera continues from its own cursor")
        precondition(machine.apply(.loadMore("camera")).isEmpty)
        let loop = GalleryPosition.cursor(snapshot: snap, value: cursor, expectedStart: 2)
        let looped = machine.apply(.page(a2, page(a2, rows: [row("DCIM/Camera", "c.jpg")], next: loop)))
        same(looped, [.report(.malformed)])
        same(machine.state.progress["DCIM/Camera"]?.next, nextA)
        same(machine.state.progress["DCIM/Camera"]?.acceptedCursors, [cursor])
        precondition(machine.state.hasCommittedContent && machine.state.phase == .blocked)
    }

    static func retriesOnlyThemselves() {
        let atC = drive(untilAlbum: "Pictures/Screenshots")
        let c1 = atC.state.active!
        let before = atC.state.progress
        same(atC.apply(.failed(c1, .remote(.timeout))), [.report(.remote(.timeout))])
        same(atC.state.progress["DCIM/Camera"], before["DCIM/Camera"])
        same(atC.state.progress["Vendor/Camera"], before["Vendor/Camera"])
        let resent = onlySend(atC.apply(.retry))
        same(albumOf(resent), "Pictures/Screenshots")
        precondition(resent.serial != c1.serial && resent.request == c1.request)
        precondition(atC.state.pending.map(Self.demandAlbum).first == "Pictures/Screenshots")

        let atE = drive(untilAlbum: "Download/Album", scroll: true)
        let e1 = atE.state.active!
        same(atE.apply(.failed(e1, .remote(.source))), [.report(.remote(.source))])
        let e2 = onlySend(atE.apply(.resume))
        same(albumOf(e2), "Download/Album")
        precondition(e2.serial != e1.serial && e2.request == e1.request)
        precondition(atE.apply(.resume).isEmpty)

        let atA2 = drive(untilAlbum: "DCIM/Camera", scroll: true, continueCamera: true)
        let a2 = atA2.state.active!
        let cursors = atA2.state.progress["DCIM/Camera"]?.acceptedCursors
        let next = atA2.state.progress["DCIM/Camera"]?.next
        same(atA2.apply(.failed(a2, .transport("请更新手机工位后重试"))), [.report(.transport("请更新手机工位后重试"))])
        same(atA2.state.progress["DCIM/Camera"]?.acceptedCursors, cursors)
        same(atA2.state.progress["DCIM/Camera"]?.next, next)
        let a3 = onlySend(atA2.apply(.retry))
        same(a3.request, a2.request)
        precondition(a3.serial != a2.serial)
        precondition(atA2.state.pending.map(Self.demandAlbum) == ["DCIM/Camera"])
    }

    static func lateCancelAndReopen() {
        let machine = Machine()
        let first = machine.begin(.preferV2, fresh: false)
        let otherRevision = UUID(uuidString: "10000000-0000-0000-0000-000000000002")!
        let otherRoute = UUID(uuidString: "20000000-0000-0000-0000-000000000002")!
        let restarted = machine.apply(.begin(revision: otherRevision, route: otherRoute, fresh: true, preference: .legacy))
        same(restarted.map(kind), ["cancelActive", "send"])
        guard case .send(let second) = restarted[1] else { fail(restarted) }
        same(second.request, .albums(.legacy, fresh: true))
        let frozen = machine.state
        same(machine.apply(.summary(first, GallerySummary(version: .v1, albums: [cameraAlbum], partial: false), [], aggregateLegacy: false)), [])
        same(machine.apply(.failed(first, .remote(.timeout))), [])
        same(machine.state, frozen, "a late result after refresh changes nothing")

        let left = Machine()
        let summaryTicket = left.begin(.legacy, fresh: false)
        same(left.apply(.cancel), [.cancelActive])
        same(left.state.interrupted, summaryTicket.request)
        precondition(left.state.active == nil && !left.state.scrolled)
        same(left.apply(.cancel), [])
        same(left.state.interrupted, summaryTicket.request, "a second cancel keeps the saved request")
        same(left.apply(.failed(summaryTicket, .remote(.timeout))), [])
        let resumed = onlySend(left.apply(.resume))
        precondition(resumed.serial != summaryTicket.serial && resumed.request == summaryTicket.request)
        precondition(left.state.interrupted == nil && left.apply(.resume).isEmpty)
        same(left.apply(.summary(summaryTicket, GallerySummary(version: .v1, albums: [cameraAlbum], partial: false), [], aggregateLegacy: false)), [])

        let paging = Machine()
        let opened = paging.begin(.preferV2, fresh: false)
        _ = paging.summary(opened, GallerySummary(version: .v2(snapshot: snap), albums: [all(1), cameraAlbum], partial: false))
        let pageTicket = paging.state.active!
        same(paging.apply(.cancel), [.cancelActive])
        same(paging.state.interrupted, pageTicket.request)
        same(paging.apply(.page(pageTicket, page(pageTicket, rows: [row("DCIM/Camera")], next: nil))), [])
        let again = onlySend(paging.apply(.resume))
        precondition(again.serial != pageTicket.serial && again.request == pageTicket.request)
        same(paging.apply(.page(pageTicket, page(pageTicket, rows: [row("DCIM/Camera")], next: nil))), [])

        let expired = Machine()
        let old = expired.begin(.preferV2, fresh: true)
        let mark = expired.ids.n
        let reopened = onlySend(expired.apply(.failed(old, .remote(.expired))))
        same(reopened.revision, expired.uuid(mark))
        same(reopened.serial, expired.uuid(mark + 1))
        same(reopened.request, .albums(.preferV2, fresh: false))
        precondition(expired.state.usedReopen && !expired.state.usedLegacyFallback)
        precondition(expired.state.progress.isEmpty && !expired.state.hasCommittedContent)
        let blocked = expired.apply(.failed(reopened, .remote(.expired)))
        same(blocked, [.report(.remote(.expired))])
        precondition(expired.apply(.resume).isEmpty, "the second expiry waits for an explicit refresh")

        let denied = Machine()
        let deniedTicket = denied.begin(.preferV2, fresh: false)
        same(denied.apply(.failed(deniedTicket, .remote(.permission))), [.report(.remote(.permission))])
        let deniedState = denied.state
        same(denied.apply(.resume), [])
        same(denied.apply(.retry), [])
        same(denied.state, deniedState, "permission is not sent again")

        let changed = drive(untilAlbum: "DCIM/Camera")
        _ = changed.apply(.scroll)
        same(changed.apply(.expire), [.cancelActive])
        same(changed.state.phase, .stale)
        precondition(changed.apply(.loadNextGroup).isEmpty && changed.apply(.loadMore("camera")).isEmpty)
        precondition(changed.state.later.map(\.group) == ["other:其他"])
        let refreshed = onlySend(changed.apply(.resume))
        same(refreshed.request, .albums(.preferV2, fresh: true))
        precondition(!changed.state.usedReopen && !changed.state.usedLegacyFallback && !changed.state.scrolled)

        let settled = drive(untilAlbum: "Download/Album", scroll: true)
        _ = settled.apply(.page(settled.state.active!, page(settled.state.active!, rows: [row("Download/Album")], next: nil)))
        same(settled.state.phase, .ready)
        same(settled.apply(.expire), [])
        same(settled.state.phase, .stale)
        let beforeLater = settled.state.later
        same(settled.apply(.loadNextGroup), [])
        same(settled.apply(.loadMore("camera")), [])
        same(settled.state.later, beforeLater, "a stale generation does not take another group")

        let idle = Machine()
        var one = GalleryReadState.initial
        let two = GalleryReadState.initial
        _ = one.apply(.begin(revision: revision, route: route, fresh: false, preference: .legacy), newID: idle.ids.next)
        precondition(two == GalleryReadState.initial, "another value is a separate machine")
        _ = idle
    }

    static func emptyAndLegacy() {
        let empty = Machine()
        let ticket = empty.begin(.legacy, fresh: false)
        let effects = empty.summary(ticket, GallerySummary(version: .v1, albums: [all(0)], partial: false))
        same(effects, [.showEmpty])
        same(empty.state.phase, .ready)
        precondition(empty.state.pending.isEmpty && empty.state.active == nil)

        let claimed = Machine()
        let claimedTicket = claimed.begin(.legacy, fresh: false)
        same(claimed.summary(claimedTicket, GallerySummary(version: .v1, albums: [all(4)], partial: false)), [.report(.malformed)])
        same(claimed.state.phase, .blocked)
        precondition(claimed.state.pending.isEmpty)

        let truncated = Machine()
        let truncatedTicket = truncated.begin(.preferV2, fresh: false)
        same(truncated.summary(truncatedTicket, GallerySummary(version: .v2(snapshot: snap), albums: [], partial: true)), [.report(.malformed)])
        precondition(truncated.state.phase == .blocked)

        let legacy = GallerySummary(version: .v1, albums: [
            GalleryAlbum(id: "", name: "", count: 3, bytes: 30, path: "/storage/emulated/0"),
            cameraAlbum,
        ], partial: false)
        let (plans, aggregate) = GalleryReadState.plans(for: legacy)
        same(plans.map(\.group), ["__legacy_all__"])
        same(plans[0].title, "手机存储")
        precondition(aggregate && plans[0].albums.map(\.id) == [""])
        let machine = Machine()
        let opened = machine.begin(.legacy, fresh: false)
        let sent = onlySend(machine.summary(opened, legacy))
        same(albumOf(sent), "")
        precondition(machine.state.aggregateLegacy && machine.state.later.isEmpty)
        precondition(machine.state.pending.map(Self.demandAlbum) == [""])

        let named = GallerySummary(version: .v1, albums: [
            GalleryAlbum(id: "", name: "全部", count: 1, bytes: 1, path: nil),
        ], partial: false)
        same(GalleryReadState.plans(for: named).plans.map(\.title), ["全部"])

        let contradictory = GallerySummary(version: .v1, albums: [
            GalleryAlbum(id: "", name: "", count: 0, bytes: 0, path: nil),
            cameraAlbum,
        ], partial: false)
        precondition(GalleryReadState.plans(for: contradictory).plans.isEmpty)
        let bad = Machine()
        let badTicket = bad.begin(.legacy, fresh: false)
        same(bad.summary(badTicket, contradictory), [.report(.malformed)])
    }

    static func cursorsAndVersion() {
        let machine = Machine()
        let opened = machine.begin(.v1Preference, fresh: false)
        _ = machine.summary(opened, GallerySummary(version: .v1, albums: [cameraAlbum, vendorAlbum], partial: false))
        let first = machine.state.active!
        let advanced = GalleryPosition.offset(37)
        let effects = machine.apply(.page(first, page(first, rows: [row("DCIM/Camera")], next: advanced)))
        let second = commitThenSend(effects, group: "camera", replaceOld: true)
        same(machine.state.progress["DCIM/Camera"]?.next, advanced, "offset follows the raw next position")
        let empty = machine.apply(.page(second, page(second, rows: [], next: nil)))
        guard case .commit(_, _, false) = empty[0] else { fail("an empty last page still commits: \(empty)") }
        precondition(empty.count == 1 && machine.state.phase == .ready)

        let blanks = Machine()
        let start = blanks.begin(.legacy, fresh: false)
        _ = blanks.summary(start, GallerySummary(version: .v1, albums: [vendorAlbum, cameraAlbum], partial: false))
        let head = blanks.state.active!
        let blank = blanks.apply(.page(head, page(head, rows: [], next: nil)))
        guard blank.count == 2, case .commit(_, _, false) = blank[0], case .send(let follower) = blank[1] else { fail(blank) }
        precondition(!blanks.state.hasCommittedContent, "an empty page does not replace the previous generation")
        let filled = blanks.apply(.page(follower, page(follower, rows: [row("DCIM/Camera")], next: nil)))
        guard case .commit(_, _, true) = filled[0] else { fail(filled) }
        precondition(blanks.state.hasCommittedContent)

        let loop = Machine()
        let loopOpen = loop.begin(.preferV2, fresh: false)
        _ = loop.summary(loopOpen, GallerySummary(version: .v2(snapshot: snap), albums: [all(2), cameraAlbum], partial: false))
        let a1 = loop.state.active!
        let next = GalleryPosition.cursor(snapshot: snap, value: cursor, expectedStart: 1)
        let committed = loop.apply(.page(a1, page(a1, rows: [row("DCIM/Camera")], next: next)))
        same(committed.count, 1)
        same(loop.apply(.scroll), [])
        let a2 = onlySend(loop.apply(.loadMore("camera")))
        let zero = loop.apply(.page(a2, page(a2, rows: [], next: GalleryPosition.cursor(snapshot: snap, value: "0123456789abcdef0123456789abcdee", expectedStart: 2))))
        same(zero, [.report(.malformed)])
        same(loop.state.progress["DCIM/Camera"]?.next, next)
        same(loop.state.progress["DCIM/Camera"]?.acceptedCursors, [cursor])

        let kept = Machine()
        let prefer = kept.begin(.preferV2, fresh: true)
        let legacy = onlySend(kept.apply(.failed(prefer, .remote(.unsupported))))
        let mark = kept.ids.n
        let again = onlySend(kept.apply(.failed(legacy, .remote(.expired))))
        same(again.request, .albums(.legacy, fresh: false))
        precondition(kept.state.usedLegacyFallback && kept.state.usedReopen)
        same(again.revision, kept.uuid(mark))
        same(kept.apply(.failed(again, .remote(.unsupported))), [.report(.remote(.unsupported))])
        let refresh = onlySend(kept.apply(.begin(revision: revision, route: route, fresh: true, preference: .preferV2)))
        same(refresh.request, .albums(.preferV2, fresh: true))
        precondition(!kept.state.usedLegacyFallback && !kept.state.usedReopen && kept.state.interrupted == nil)

        let both = Machine()
        let bothOpen = both.begin(.preferV2, fresh: false)
        _ = both.summary(bothOpen, GallerySummary(version: .v2(snapshot: snap), albums: [all(4), cameraAlbum, vendorAlbum], partial: false))
        let left = both.state.active!
        let leftNext = GalleryPosition.cursor(snapshot: snap, value: cursor, expectedStart: 1)
        let rightNext = GalleryPosition.cursor(snapshot: snap, value: "0123456789abcdef0123456789abcd02", expectedStart: 1)
        let toRight = both.apply(.page(left, page(left, rows: [row("DCIM/Camera")], next: leftNext)))
        let right = commitThenSend(toRight, group: "camera", replaceOld: true)
        _ = both.apply(.page(right, page(right, rows: [row("Vendor/Camera")], next: rightNext)))
        same(both.state.phase, .ready)
        same(both.apply(.loadMore("camera")), [], "more pages wait until the list has scrolled")
        same(both.apply(.scroll), [])
        let more = both.apply(.loadMore("camera"))
        let firstMore = onlySend(more)
        same(albumOf(firstMore), "DCIM/Camera")
        same(both.state.pending.map(Self.demandAlbum), ["DCIM/Camera", "Vendor/Camera"])
        precondition(both.state.phase == .paging)
    }

    static func expandedFillWithoutScroll() {
        let machine = Machine()
        let opened = machine.begin(.preferV2, fresh: false)
        _ = machine.summary(opened, library(version: .v2(snapshot: snap)))
        let order = ["DCIM/Camera", "Vendor/Camera", "Pictures/Screenshots", "Tencent/MicroMsg"]
        let nextA = GalleryPosition.cursor(snapshot: snap, value: cursor, expectedStart: 1)
        for id in order {
            guard let ticket = machine.state.active else { fail("no active request before \(id)") }
            let next: GalleryPosition? = id == "DCIM/Camera" ? nextA : nil
            let name = id == "Vendor/Camera" ? "b.jpg" : "a.jpg"
            _ = machine.apply(.page(ticket, page(ticket, rows: [row(id, name)], next: next)))
        }
        same(machine.state.phase, .ready)
        precondition(!machine.state.scrolled)
        same(machine.state.later.map(\.group), ["other:其他"])
        same(machine.apply(.loadMore("camera")), [], "a folded group does not page")
        same(machine.apply(.loadNextGroup), [], "the next group still waits for a scroll")
        let filled = onlySend(machine.apply(.fill("camera")))
        same(albumOf(filled), "DCIM/Camera")
        same(positionOf(filled), nextA)
        precondition(!machine.state.scrolled, "opening one group does not scroll the list")
        same(machine.state.later.map(\.group), ["other:其他"], "filling camera leaves the later group")
        same(machine.apply(.fill("camera")), [], "the open page waits for its reply")
        _ = machine.apply(.page(filled, page(filled, rows: [row("DCIM/Camera", "c.jpg")], next: nil)))
        same(machine.apply(.fill("camera")), [], "a finished group does not ask again")
        let revealed = onlySend(machine.apply(.reveal))
        same(albumOf(revealed), "Download/Album")
        precondition(!machine.state.scrolled, "the next folded group does not mark a scroll")
        same(machine.apply(.reveal), [], "the next group waits until this page returns")
        same(machine.apply(.fill("missing")), [])
    }

    /// Stops with `album` in flight. The first camera page stays in flight unless `continueCamera` asks for its second page.
    static func drive(untilAlbum album: String, scroll: Bool = false, continueCamera: Bool = false) -> Machine {
        let machine = Machine()
        let opened = machine.begin(.preferV2, fresh: false)
        _ = machine.summary(opened, library(version: .v2(snapshot: snap)))
        let order = ["DCIM/Camera", "Vendor/Camera", "Pictures/Screenshots", "Tencent/MicroMsg"]
        let nextA = GalleryPosition.cursor(snapshot: snap, value: cursor, expectedStart: 1)
        for id in order {
            if id == album && !continueCamera { return machine }
            guard let ticket = machine.state.active else { fail("no active request before \(id)") }
            same(albumOf(ticket), id)
            let next: GalleryPosition? = id == "DCIM/Camera" ? nextA : nil
            let name = id == "Vendor/Camera" ? "b.jpg" : "a.jpg"
            _ = machine.apply(.page(ticket, page(ticket, rows: [row(id, name)], next: next)))
        }
        if !scroll { fail("\(album) is not in the first batch") }
        same(machine.apply(.scroll), [])
        if continueCamera {
            _ = onlySend(machine.apply(.loadMore("camera")))
        } else {
            _ = onlySend(machine.apply(.loadNextGroup))
        }
        guard let active = machine.state.active else { fail("nothing in flight") }
        same(albumOf(active), album)
        return machine
    }

    static let cameraAlbum = GalleryAlbum(id: "DCIM/Camera", name: "相机", count: 2, bytes: 20, path: "/storage/emulated/0/DCIM/Camera")
    static let vendorAlbum = GalleryAlbum(id: "Vendor/Camera", name: "相机", count: 1, bytes: 10, path: "/storage/emulated/0/Vendor/Camera")
    static let nonDowngrades: [GalleryFailure] = [
        .remote(.timeout), .remote(.permission), .remote(.invalidCursor), .remote(.source),
        .malformed, .transport("请更新手机工位后重试"), .routeChanged,
    ]

    static func library(version: GalleryVersion) -> GallerySummary {
        GallerySummary(version: version, albums: [
            all(6), cameraAlbum, vendorAlbum,
            GalleryAlbum(id: "Pictures/Screenshots", name: "截图", count: 1, bytes: 10, path: "/storage/emulated/0/Pictures/Screenshots"),
            GalleryAlbum(id: "Tencent/MicroMsg", name: "微信", count: 1, bytes: 10, path: "/storage/emulated/0/Tencent/MicroMsg"),
            GalleryAlbum(id: "Download/Album", name: "其他", count: 1, bytes: 10, path: "/storage/emulated/0/Download/Album"),
            GalleryAlbum(id: "Empty/Camera", name: "相机", count: 0, bytes: 0, path: "/storage/emulated/0/Empty/Camera"),
        ], partial: false)
    }

    static func all(_ count: Int) -> GalleryAlbum {
        GalleryAlbum(id: "all", name: "全部", count: count, bytes: Int64(count) * 10, path: nil)
    }

    static func row(_ album: String, _ name: String = "a.jpg") -> GalleryEntry {
        GalleryEntry(path: "/storage/emulated/0/\(album)/\(name)", name: name, kind: .photo, bytes: 1, modified: 1, album: album, duration: nil)
    }

    static func page(_ ticket: GalleryTicket, rows: [GalleryEntry], next: GalleryPosition?) -> GalleryPage {
        guard case .items(let request) = ticket.request else { fail("not a page ticket") }
        return GalleryPage(request: request, rows: rows, next: next, partial: false)
    }

    static func albumOf(_ ticket: GalleryTicket) -> String {
        guard case .items(let request) = ticket.request else { return "albums" }
        return request.album
    }

    static func demandAlbum(_ demand: GalleryDemand) -> String {
        switch demand {
        case .first(let id): return id
        case .more(_, let album): return album
        }
    }

    static func limitOf(_ ticket: GalleryTicket) -> Int {
        guard case .items(let request) = ticket.request else { fail("not a page") }
        return request.limit
    }

    static func positionOf(_ ticket: GalleryTicket) -> GalleryPosition {
        guard case .items(let request) = ticket.request else { fail("not a page") }
        return request.position
    }

    static func onlySend(_ effects: [GalleryEffect]) -> GalleryTicket {
        guard effects.count == 1, case .send(let ticket) = effects[0] else { fail("expected one send, got \(effects)") }
        return ticket
    }

    static func commitThenSend(_ effects: [GalleryEffect], group: String, replaceOld: Bool) -> GalleryTicket {
        guard effects.count == 2, case .commit(let got, _, let replace) = effects[0], case .send(let ticket) = effects[1] else {
            fail("expected commit then send, got \(effects)")
        }
        same(got, group)
        precondition(replace == replaceOld, "replaceOld \(replace) != \(replaceOld)")
        return ticket
    }

    static func sentAlbums(_ effects: [GalleryEffect]) -> [String] {
        effects.compactMap { effect in
            guard case .send(let ticket) = effect, case .items(let request) = ticket.request else { return nil }
            return request.album
        }
    }

    static func albumsCalls(_ machine: Machine) -> Int { machine.albumSends }

    static func kind(_ effect: GalleryEffect) -> String {
        switch effect {
        case .cancelActive: return "cancelActive"
        case .send: return "send"
        case .commit: return "commit"
        case .showEmpty: return "showEmpty"
        case .report: return "report"
        }
    }

    static func same<T: Equatable>(_ got: T, _ want: T, _ message: String = "") {
        if got != want { fail("\(message) got \(got) want \(want)") }
    }

    static func fail(_ message: Any) -> Never {
        fputs("GalleryReadStateTest failed: \(message)\n", stderr)
        exit(1)
    }
}

private extension GalleryPreference {
    static var v1Preference: GalleryPreference { .legacy }
}

final class Machine {
    var state = GalleryReadState.initial
    let ids = Counter()
    private(set) var albumSends = 0

    func apply(_ event: GalleryEvent) -> [GalleryEffect] {
        let ids = self.ids
        let effects = state.apply(event) { ids.next() }
        albumSends += effects.filter { effect in
            guard case .send(let ticket) = effect, case .albums = ticket.request else { return false }
            return true
        }.count
        return effects
    }

    func begin(_ preference: GalleryPreference, fresh: Bool, revision: UUID = GalleryReadStateTest.revision, route: UUID = GalleryReadStateTest.route) -> GalleryTicket {
        GalleryReadStateTest.onlySend(apply(.begin(revision: revision, route: route, fresh: fresh, preference: preference)))
    }

    func summary(_ ticket: GalleryTicket, _ summary: GallerySummary) -> [GalleryEffect] {
        let planned = GalleryReadState.plans(for: summary)
        return apply(.summary(ticket, summary, planned.plans, aggregateLegacy: planned.aggregateLegacy))
    }

    func uuid(_ value: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012x", value))!
    }
}

final class Counter {
    var n = 1
    func next() -> UUID {
        let value = n
        n += 1
        return UUID(uuidString: String(format: "00000000-0000-0000-0000-%012x", value))!
    }
}
