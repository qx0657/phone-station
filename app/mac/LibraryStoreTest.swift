import Foundation

private struct Failure: LocalizedError { var errorDescription: String? { "offline" } }

@main
enum LibraryStoreTest {
    @MainActor
    static func main() async {
        let now = Date(timeIntervalSince1970: 1_000)
        precondition(LibraryFreshness.judge(hasValue: false, loadedAt: now, maxAge: 30, now: now) == .missing)
        precondition(LibraryFreshness.judge(hasValue: true, loadedAt: nil, maxAge: nil, now: now) == .stale)
        precondition(LibraryFreshness.judge(hasValue: true, loadedAt: now, maxAge: nil, now: now.addingTimeInterval(86_400)) == .fresh)
        precondition(LibraryFreshness.judge(hasValue: true, loadedAt: now, maxAge: 30, now: now.addingTimeInterval(29)) == .fresh)
        precondition(LibraryFreshness.judge(hasValue: true, loadedAt: now, maxAge: 30, now: now.addingTimeInterval(30)) == .stale)

        var clock = now
        let phone = LibraryCacheKey(endpoint: "http://127.0.0.1:18765/mcp", device: "A")
        let other = LibraryCacheKey(endpoint: "http://127.0.0.1:18765/mcp", device: "B")
        let store = LibraryStore<String, [Int]>(maxAge: 30, capacity: 2) { clock }
        var reads = 0

        // First visit reads with a loading state.
        precondition(store.slot("/", owner: phone).waiting)
        store.ensure("/", owner: phone, session: "t1") { reads += 1; return [1] }
        precondition(store.slot("/", owner: phone).loading && !store.slot("/", owner: phone).refreshing)
        await settle()
        precondition(reads == 1 && store.slot("/", owner: phone).value == [1])

        // Returning within maxAge keeps the result and does not read.
        clock = now.addingTimeInterval(10)
        store.ensure("/", owner: phone, session: "t1") { reads += 1; return [2] }
        await settle()
        precondition(reads == 1 && store.slot("/", owner: phone).value == [1])

        // A token rotation alone does not count as a new phone.
        store.ensure("/", owner: phone, session: "t2") { reads += 1; return [2] }
        await settle()
        precondition(reads == 1)

        // An old result refreshes behind the shown content.
        clock = now.addingTimeInterval(45)
        store.ensure("/", owner: phone, session: "t2") { reads += 1; return [3] }
        precondition(store.slot("/", owner: phone).refreshing && store.slot("/", owner: phone).value == [1])
        await settle()
        precondition(reads == 2 && store.slot("/", owner: phone).value == [3])

        // A failed refresh keeps the shown result and reports beside it.
        store.reload("/", owner: phone, session: "t2") { reads += 1; throw Failure() }
        await settle()
        let failed = store.slot("/", owner: phone)
        precondition(failed.value == [3] && failed.refreshFailure == "offline" && failed.blockingFailure.isEmpty)

        // A refused reply after a route change is not shown as an error.
        store.reload("/x", owner: phone, session: "t2") { throw CancellationError() }
        await settle()
        precondition(store.slot("/x", owner: phone).waiting && !store.slot("/x", owner: phone).loading)

        // A newer route replaces an unfinished read from an older one.
        var gate: CheckedContinuation<Void, Never>?
        store.reload("/y", owner: phone, session: "t2") {
            await withCheckedContinuation { gate = $0 }
            return [9]
        }
        await settle()
        store.ensure("/y", owner: phone, session: "t3") { [7] }
        await settle()
        gate?.resume()
        await settle()
        precondition(store.slot("/y", owner: phone).value == [7])

        // Edits apply confirmed changes; expire refreshes the other folders on the next visit.
        store.edit("/y", owner: phone) { $0.append(8) }
        precondition(store.slot("/y", owner: phone).value == [7, 8])
        store.expire(owner: phone, except: "/y")
        precondition(store.freshness("/y", owner: phone) == .fresh)
        precondition(store.slots.count <= 2)

        // Another phone never sees this phone's results.
        precondition(store.slot("/y", owner: other).value == nil)
        store.ensure("/", owner: other, session: "t3") { [5] }
        await settle()
        precondition(store.slot("/", owner: other).value == [5] && store.slot("/y", owner: phone).value == nil)

        // A store without maxAge keeps its result until the user refreshes.
        let scan = LibraryStore<String, Int>(maxAge: nil) { clock }
        var scans = 0
        scan.ensure("report", owner: phone, session: "t1") { scans += 1; return 1 }
        await settle()
        clock = clock.addingTimeInterval(86_400)
        scan.ensure("report", owner: phone, session: "t1") { scans += 1; return 2 }
        await settle()
        precondition(scans == 1 && scan.slot("report", owner: phone).value == 1)

        let paged = LibraryStore<String, [Int]>(maxAge: 30, capacity: 2) { clock }
        var release: CheckedContinuation<Void, Never>?
        paged.reload("/paged", owner: phone, session: "t1") {
            paged.reveal("/paged", owner: phone, [1])
            await withCheckedContinuation { release = $0 }
            return [1, 2]
        }
        await settle()
        let partial = paged.slot("/paged", owner: phone)
        precondition(partial.value == [1] && partial.refreshing && !partial.waiting)
        release?.resume()
        await settle()
        let done = paged.slot("/paged", owner: phone)
        precondition(done.value == [1, 2] && !done.loading)

        let icons = LibraryShelf<Int>(capacity: 2)
        icons.merge(["a": 1, "b": 2], owner: phone)
        precondition(icons.value("a", owner: phone) == 1 && icons.value("a", owner: other) == nil)
        icons.merge(["c": 3], owner: phone)
        precondition(icons.items.count <= 2 && icons.value("c", owner: phone) == 3)
        icons.merge(["d": 4], owner: other)
        precondition(icons.value("c", owner: phone) == nil && icons.value("d", owner: other) == 4)
        print("LibraryStoreTest ok")
    }

    @MainActor
    private static func settle() async {
        for _ in 0..<50 { await Task.yield() }
    }
}
