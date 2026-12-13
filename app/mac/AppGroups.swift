import Combine
import Foundation

@MainActor
final class AppGroups: ObservableObject {
    struct Progress: Equatable {
        let processed: Int
        let total: Int
    }

    private struct Layout: Codable, Equatable {
        var members: [String: [String]] = [:]
        // A manual move takes ownership. Automatic placements, and built-in AI apps, can be revised.
        var automatic: Set<String> = []
        // Apps the user moved to 未分组 stay there. Dissolving a group does not park its members.
        var claimed: Set<String> = []

        init(members: [String: [String]] = [:], automatic: Set<String> = [], claimed: Set<String> = []) {
            self.members = members
            self.automatic = automatic
            self.claimed = claimed
        }

        init(from decoder: Decoder) throws {
            let box = try decoder.container(keyedBy: CodingKeys.self)
            members = try box.decodeIfPresent([String: [String]].self, forKey: .members) ?? [:]
            automatic = try box.decodeIfPresent(Set<String>.self, forKey: .automatic) ?? []
            claimed = try box.decodeIfPresent(Set<String>.self, forKey: .claimed) ?? []
        }

        func encode(to encoder: Encoder) throws {
            var box = encoder.container(keyedBy: CodingKeys.self)
            try box.encode(members, forKey: .members)
            try box.encode(automatic, forKey: .automatic)
            try box.encode(claimed, forKey: .claimed)
        }

        private enum CodingKeys: String, CodingKey { case members, automatic, claimed }

        mutating func place(_ packages: Set<String>, into destinations: [String: String]) {
            for name in members.keys {
                members[name]?.removeAll { packages.contains($0) && destinations[$0] != name }
            }
            for (name, additions) in Dictionary(grouping: destinations, by: \.value) {
                members[name] = Set(members[name] ?? []).union(additions.map(\.key)).sorted()
            }
        }
    }

    private struct Decision: Codable {
        let label: String
        let category: AppCategory?
    }

    private struct Saved: Codable {
        var layout: Layout
        var undo: Layout?
        var cache: [String: Decision] = [:]
        // Android identifies an existing shortcut by the title used when it was first pinned.
        var pinnedTitles: [String: String] = [:]
    }

    private static let key = "phoneAppGrouping.v2"
    private let defaults: UserDefaults
    @Published private var saved: Saved
    @Published private(set) var progress: Progress?
    @Published private(set) var failure = ""
    private var task: Task<Void, Never>?
    private var editedDuringRun: Set<String> = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key), let record = try? PropertyListDecoder().decode(Saved.self, from: data) {
            saved = record
        } else {
            let members = defaults.dictionary(forKey: "phoneAppGroups") as? [String: [String]] ?? [:]
            let pinned = Set(defaults.stringArray(forKey: "phoneAppGroupsPinned") ?? []).intersection(members.keys)
            saved = Saved(layout: Layout(members: members), pinnedTitles: Dictionary(uniqueKeysWithValues: pinned.map { ($0, $0) }))
        }
    }

    var members: [String: [String]] { saved.layout.members }
    var canUndo: Bool { saved.undo != nil }
    var names: [String] {
        let fixed = AppCategory.allCases.map(\.rawValue).filter { members[$0] != nil }
        let custom = members.keys.filter { AppCategory(rawValue: $0) == nil }
        return fixed + custom.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func pinnedTitle(_ name: String) -> String? { saved.pinnedTitles[name] }

    func markPinned(_ name: String, title: String) {
        guard members[name] != nil, pinnedTitle(name) != title else { return }
        var next = saved
        next.pinnedTitles[name] = title
        write(next)
    }

    func canName(_ name: String) -> Bool {
        !name.isEmpty && name == name.trimmingCharacters(in: .whitespacesAndNewlines) &&
            name.utf16.count <= 40 && name != "未分组" && members[name] == nil
    }

    func create(_ name: String, packages: Set<String>) {
        guard canName(name) else { return }
        var next = saved
        next.layout.members[name] = []
        next.layout.place(packages, into: Dictionary(uniqueKeysWithValues: packages.map { ($0, name) }))
        manualEdit(next, touching: packages)
    }

    func rename(_ old: String, to name: String) {
        guard canName(name), let packages = members[old] else { return }
        var next = saved
        next.layout.members[old] = nil
        next.layout.members[name] = packages
        next.pinnedTitles[name] = next.pinnedTitles.removeValue(forKey: old)
        manualEdit(next, touching: Set(packages))
    }

    func move(_ packages: Set<String>, to name: String?) {
        guard !packages.isEmpty, name.map({ members[$0] != nil }) ?? true else { return }
        var next = saved
        let targets = name.map { name in Dictionary(uniqueKeysWithValues: packages.map { ($0, name) }) } ?? [:]
        next.layout.place(packages, into: targets)
        manualEdit(next, touching: packages, park: name == nil)
    }

    func dissolve(_ name: String) {
        guard let packages = members[name] else { return }
        var next = saved
        next.layout.members[name] = nil
        next.pinnedTitles[name] = nil
        manualEdit(next, touching: Set(packages))
    }

    private func manualEdit(_ change: Saved, touching packages: Set<String>, park: Bool = false) {
        var next = change
        next.layout.automatic.subtract(packages)
        if park { next.layout.claimed.formUnion(packages) } else { next.layout.claimed.subtract(packages) }
        if progress != nil { editedDuringRun.formUnion(packages) }
        next.undo = nil
        write(next)
    }

    // Apply rules and cached decisions synchronously, before opening a model connection.
    @discardableResult
    func organize(_ apps: [AIAppInfo], isCurrent: @escaping @MainActor () -> Bool = { true },
                  classify: @escaping @MainActor ([AIAppInfo]) async throws -> [String: AppCategory]) -> Task<Void, Never>? {
        cancel()
        failure = ""
        let userApps = apps.filter { !$0.system }
        guard !userApps.isEmpty, isCurrent() else { return nil }
        var next = saved
        next.undo = saved.layout
        // Custom groups and apps parked in 未分组 stay. Built-in AI apps move even without provenance.
        let custom = Set(saved.layout.members.filter { AppCategory(rawValue: $0.key) == nil }.values.joined())
        let owned = Set(saved.layout.members.values.joined()).subtracting(saved.layout.automatic)
        let eligible = userApps.filter { app in
            if custom.contains(app.package) || saved.layout.claimed.contains(app.package) { return false }
            return !owned.contains(app.package) || AppCategory.local(app) == .ai
        }
        var known: [String: AppCategory] = [:]
        var pending: [AIAppInfo] = []
        for app in eligible {
            if let local = AppCategory.local(app) {
                known[app.package] = local
            } else if let cached = saved.cache[app.package], cached.label == app.label {
                known[app.package] = cached.category
            } else {
                pending.append(app)
            }
        }
        Self.apply(known, considering: Set(eligible.map(\.package)), to: &next)
        write(next)
        guard !pending.isEmpty else { return nil }
        let total = userApps.count
        let localCount = total - pending.count
        progress = Progress(processed: localCount, total: total)

        task = Task { @MainActor in
            // An old, cancelled task may complete after the next run has already started.
            defer { if !Task.isCancelled { progress = nil; task = nil } }
            do {
                for start in stride(from: 0, to: pending.count, by: SmartGrouping.batchLimit) {
                    guard !Task.isCancelled, isCurrent() else { return }
                    let end = min(start + SmartGrouping.batchLimit, pending.count)
                    let batch = pending[start..<end].filter { !editedDuringRun.contains($0.package) }
                    if !batch.isEmpty {
                        let answers = try await classify(batch)
                        guard !Task.isCancelled, isCurrent() else { return }
                        var result = saved
                        let packages = Set(batch.map(\.package)).subtracting(editedDuringRun)
                        for app in batch {
                            result.cache[app.package] = Decision(label: app.label, category: answers[app.package])
                        }
                        Self.apply(answers.filter { packages.contains($0.key) }, considering: packages, to: &result)
                        write(result)
                    }
                    progress = Progress(processed: localCount + end, total: total)
                }
            } catch {
                if !Task.isCancelled, isCurrent() { failure = error.localizedDescription }
            }
        }
        return task
    }

    private static func apply(_ answers: [String: AppCategory], considering packages: Set<String>, to saved: inout Saved) {
        saved.layout.place(packages, into: answers.mapValues(\.rawValue))
        saved.layout.automatic.subtract(packages)
        saved.layout.automatic.formUnion(answers.keys)
    }

    func cancel() {
        task?.cancel()
        task = nil
        progress = nil
        editedDuringRun = []
    }

    func undo() {
        guard let layout = saved.undo else { return }
        cancel()
        var next = saved
        next.layout = layout
        next.undo = nil
        next.pinnedTitles = next.pinnedTitles.filter { layout.members[$0.key] != nil }
        failure = ""
        write(next)
    }

    private func write(_ next: Saved) {
        // Membership, its provenance and the undo point must survive a restart together.
        defaults.set(try? PropertyListEncoder().encode(next), forKey: Self.key)
        saved = next
    }
}
