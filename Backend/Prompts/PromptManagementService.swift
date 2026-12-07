import Foundation

/// Studio-managed prompts: create, edit, move, categories, order, trash, restore, purge.
/// All data lives in Studio's own store (prompts.json). Nothing is ever written into Claude data.
/// Import/export and skill export are in `PromptManagementService+Bundles.swift`.
actor PromptManagementService {
    let storage: StudioStorage
    let store: StudioFileStore<PromptsPayload>
    let profiles: any ProfileDirectory
    let clock: any StudioClock
    let broadcaster: ChangeBroadcaster

    init(storage: StudioStorage, profiles: any ProfileDirectory, clock: any StudioClock = SystemClock()) {
        self.storage = storage
        self.profiles = profiles
        self.clock = clock
        self.store = storage.makeStore(fileURL: storage.paths.promptsFile, schemaVersion: 1, defaultPayload: PromptsPayload())

        // While somebody listens, also follow profile changes: a profile appearing or disappearing
        // changes which prompts are visible and which are offered for recovery.
        let broadcaster = ChangeBroadcaster()
        let link = TaskBox()
        broadcaster.setLifecycle(
            onActive: { [weak broadcaster] in
                link.set(Task {
                    for await change in profiles.changes() where change == .profilesChanged {
                        broadcaster?.send(.promptsChanged(nil))
                        broadcaster?.send(.trashChanged)
                    }
                })
            },
            onIdle: { link.cancel() })
        self.broadcaster = broadcaster
    }

    /// Events (doc 03 section 5): `.promptsChanged(scope)` after this process changes prompts in a scope
    /// (`nil` when several scopes or an unknown scope are affected), `.trashChanged` after delete, restore,
    /// purge or a category rename that touches trashed prompts, and both when the set of profiles changes.
    /// Each call returns an independent stream; the UI treats events as a hint to reload.
    nonisolated func changes() -> AsyncStream<StoreChange> {
        broadcaster.stream()
    }

    // MARK: Reading

    func prompts(in scope: PromptScope) async throws -> PromptSnapshot {
        let directory = try await profiles.directorySnapshot()
        try Self.requireExisting(scope, in: directory)
        let loaded = try await store.load()
        let key = PromptScopeKey.key(for: scope)
        var warnings = loaded.warnings
        if !storage.isWritable { warnings.append(storage.readOnlyWarning) }

        let payload = loaded.payload
        let ordered = payload.orderedIDs(for: key).compactMap { id in payload.prompts.first { $0.id == id } }
        return PromptSnapshot(prompts: ordered.map(\.asPrompt),
                              categories: CategoryKey.derived(from: ordered.map(\.category)),
                              warnings: warnings)
    }

    func trashedPrompts() async throws -> TrashSnapshot {
        let directory = try await profiles.directorySnapshot()
        let loaded = try await store.load()
        var warnings = loaded.warnings
        if !storage.isWritable { warnings.append(storage.readOnlyWarning) }

        var items = loaded.payload.trash.map {
            TrashedPrompt(prompt: $0.prompt.asPrompt, deletedAt: $0.deletedAt, originalProfileName: $0.originalProfileName)
        }
        // Prompts whose profile no longer exists are offered for recovery here; they are never deleted.
        for stored in loaded.payload.prompts {
            guard let profileID = PromptScopeKey.profileID(of: stored.scopeKey), !directory.existing.contains(profileID) else { continue }
            items.append(TrashedPrompt(prompt: stored.asPrompt,
                                       deletedAt: directory.missingSince[profileID] ?? stored.modifiedAt,
                                       originalProfileName: directory.lastKnownNames[profileID]))
        }
        items.sort { ($0.deletedAt, $0.id.rawValue) > ($1.deletedAt, $1.id.rawValue) }
        return TrashSnapshot(items: items, warnings: warnings)
    }

    // MARK: Writing

    func createPrompt(_ draft: PromptDraft, in scope: PromptScope) async throws -> Prompt {
        let clean = try PromptTextRules.normalized(draft)
        let directory = try await profiles.directorySnapshot()
        try Self.requireExisting(scope, in: directory)
        let key = PromptScopeKey.key(for: scope)
        let id = UUID().uuidString.lowercased()
        let now = clock.now()

        let payload = try await store.update { payload in
            payload.prompts.append(StoredPrompt(
                id: id, scopeKey: key, title: clean.title, summary: clean.summary, category: clean.category,
                body: clean.body, createdAt: now, modifiedAt: now))
            payload.appendToOrder(id, key: key)
        }.payload
        broadcaster.send(.promptsChanged(scope))
        return try Self.live(payload, id)
    }

    func updatePrompt(_ id: PromptID, with draft: PromptDraft, expecting revision: Revision) async throws -> Prompt {
        let clean = try PromptTextRules.normalized(draft)
        let directory = try await profiles.directorySnapshot()
        let now = clock.now()

        // Unchanged content with a current revision: succeed without writing.
        let current = try await store.load().payload
        if let stored = current.prompts.first(where: { $0.id == id.rawValue }), Self.isVisible(stored, directory),
           stored.asPrompt.revision == revision, stored.hasSameContent(as: clean) {
            return stored.asPrompt
        }

        let payload = try await store.update { payload in
            guard let index = payload.prompts.firstIndex(where: { $0.id == id.rawValue }),
                  Self.isVisible(payload.prompts[index], directory) else { throw StudioError.notFound }
            let stored = payload.prompts[index]
            if stored.asPrompt.revision != revision { throw StudioError.conflict(currentPrompt: stored.asPrompt) }
            var updated = stored
            updated.title = clean.title
            updated.summary = clean.summary
            updated.category = clean.category
            updated.body = clean.body
            if updated != stored { updated.modifiedAt = now }
            payload.prompts[index] = updated
        }.payload
        let result = try Self.live(payload, id.rawValue)
        broadcaster.send(.promptsChanged(result.scope))
        return result
    }

    func movePrompt(_ id: PromptID, to scope: PromptScope, expecting revision: Revision) async throws -> Prompt {
        let directory = try await profiles.directorySnapshot()
        try Self.requireExisting(scope, in: directory)
        let targetKey = PromptScopeKey.key(for: scope)
        let now = clock.now()

        let payload = try await store.update { payload in
            guard let index = payload.prompts.firstIndex(where: { $0.id == id.rawValue }),
                  Self.isVisible(payload.prompts[index], directory) else { throw StudioError.notFound }
            let stored = payload.prompts[index]
            if stored.asPrompt.revision != revision { throw StudioError.conflict(currentPrompt: stored.asPrompt) }
            guard stored.scopeKey != targetKey else { return }
            payload.removeFromOrder(id.rawValue, key: stored.scopeKey)
            payload.prompts[index].scopeKey = targetKey
            payload.prompts[index].modifiedAt = now
            payload.appendToOrder(id.rawValue, key: targetKey)
        }.payload
        broadcaster.send(.promptsChanged(nil)) // two scopes are affected
        return try Self.live(payload, id.rawValue)
    }

    func setPromptOrder(_ ids: [PromptID], in scope: PromptScope) async throws {
        let directory = try await profiles.directorySnapshot()
        try Self.requireExisting(scope, in: directory)
        let key = PromptScopeKey.key(for: scope)
        let wanted = ids.map(\.rawValue)

        try await store.update { payload in
            let current = payload.orderedIDs(for: key)
            guard wanted.count == current.count, Set(wanted) == Set(current) else { throw StudioError.orderMismatch }
            payload.order[key] = wanted
        }
        broadcaster.send(.promptsChanged(scope))
    }

    func renameCategory(_ name: String, to newName: String?, in scope: PromptScope) async throws -> Int {
        let directory = try await profiles.directorySnapshot()
        try Self.requireExisting(scope, in: directory)
        let key = PromptScopeKey.key(for: scope)
        let sourceKey = CategoryKey.key(name.trimmingCharacters(in: .whitespacesAndNewlines))
        var requested: String?
        if let newName {
            let value = try PromptTextRules.singleLine(newName, field: .category, max: StudioLimits.promptCategoryMax)
            requested = value.isEmpty ? nil : value
        }
        let now = clock.now()
        let counter = ChangeCounter()

        try await store.update { payload in
            var target = requested
            if let wanted = requested, CategoryKey.key(wanted) != sourceKey {
                // A different category that already exists keeps its own spelling.
                let existing = CategoryKey.derived(from: payload.prompts.filter { $0.scopeKey == key }.map(\.category))
                target = CategoryKey.canonicalSpelling(of: wanted, among: existing)
            }
            func retarget(_ stored: inout StoredPrompt) -> Bool {
                guard stored.scopeKey == key, let category = stored.category,
                      CategoryKey.key(category) == sourceKey, category != target else { return false }
                stored.category = target
                stored.modifiedAt = now
                return true
            }
            var count = 0
            for index in payload.prompts.indices where retarget(&payload.prompts[index]) { count += 1 }
            for index in payload.trash.indices where retarget(&payload.trash[index].prompt) { count += 1 }
            counter.value = count
        }
        if counter.value > 0 {
            broadcaster.send(.promptsChanged(scope))
            broadcaster.send(.trashChanged)
        }
        return counter.value
    }

    // MARK: Trash

    func deletePrompt(_ id: PromptID) async throws -> TrashedPrompt {
        let directory = try await profiles.directorySnapshot()
        let now = clock.now()

        let payload = try await store.update { payload in
            guard let index = payload.prompts.firstIndex(where: { $0.id == id.rawValue }),
                  Self.isVisible(payload.prompts[index], directory) else { throw StudioError.notFound }
            let stored = payload.prompts[index]
            let position = payload.orderedIDs(for: stored.scopeKey).firstIndex(of: stored.id) ?? 0
            let name = PromptScopeKey.profileID(of: stored.scopeKey).flatMap { directory.lastKnownNames[$0] }
            payload.removeFromOrder(stored.id, key: stored.scopeKey)
            payload.prompts.remove(at: index)
            payload.trash.append(TrashEntry(prompt: stored, deletedAt: now, originalIndex: position, originalProfileName: name))
        }.payload
        guard let entry = payload.trash.last(where: { $0.prompt.id == id.rawValue }) else { throw StudioError.notFound }
        broadcaster.send(.promptsChanged(PromptScopeKey.scope(for: entry.prompt.scopeKey)))
        broadcaster.send(.trashChanged)
        return TrashedPrompt(prompt: entry.prompt.asPrompt, deletedAt: entry.deletedAt, originalProfileName: entry.originalProfileName)
    }

    func restorePrompt(_ id: PromptID, to scope: PromptScope?) async throws -> Prompt {
        let directory = try await profiles.directorySnapshot()
        if let scope { try Self.requireExisting(scope, in: directory) }
        let now = clock.now()

        let payload = try await store.update { payload in
            var stored: StoredPrompt
            var originalIndex: Int?
            if let trashIndex = payload.trash.firstIndex(where: { $0.prompt.id == id.rawValue }) {
                stored = payload.trash[trashIndex].prompt
                originalIndex = payload.trash[trashIndex].originalIndex
                payload.trash.remove(at: trashIndex)
            } else if let liveIndex = payload.prompts.firstIndex(where: { $0.id == id.rawValue }),
                      Self.isOrphan(payload.prompts[liveIndex], directory) {
                // A prompt whose profile is gone: moving it out of that scope rescues it.
                stored = payload.prompts[liveIndex]
                payload.removeFromOrder(stored.id, key: stored.scopeKey)
                payload.prompts.remove(at: liveIndex)
            } else {
                throw StudioError.notFound
            }

            let originalAvailable = PromptScopeKey.profileID(of: stored.scopeKey).map { directory.existing.contains($0) } ?? true
            let targetKey: String
            if let scope {
                targetKey = PromptScopeKey.key(for: scope)
            } else {
                guard originalAvailable else { throw StudioError.originalScopeUnavailable }
                targetKey = stored.scopeKey
            }
            let sameScope = targetKey == stored.scopeKey
            if !sameScope {
                stored.scopeKey = targetKey
                stored.modifiedAt = now
            }
            payload.prompts.append(stored)

            var ids = payload.orderedIDs(for: targetKey).filter { $0 != stored.id }
            if sameScope, let originalIndex {
                ids.insert(stored.id, at: min(max(originalIndex, 0), ids.count))
            } else {
                ids.append(stored.id)
            }
            payload.order[targetKey] = ids
        }.payload
        broadcaster.send(.promptsChanged(nil))
        broadcaster.send(.trashChanged)
        return try Self.live(payload, id.rawValue)
    }

    func purgePrompts(_ ids: [PromptID]) async throws {
        let wanted = Set(ids.map(\.rawValue))
        guard !wanted.isEmpty else { return }
        let directory = try await profiles.directorySnapshot()

        // Check first, so a bad request does no work at all (and takes no snapshot).
        let current = try await store.load().payload
        for id in wanted where !Self.inTrashFlow(id, current, directory) { throw StudioError.notFound }

        try storage.backup.snapshot(reason: .prePurge)

        try await store.update { payload in
            for id in wanted where !Self.inTrashFlow(id, payload, directory) { throw StudioError.notFound }
            payload.trash.removeAll { wanted.contains($0.prompt.id) }
            for stored in payload.prompts where wanted.contains(stored.id) {
                payload.removeFromOrder(stored.id, key: stored.scopeKey)
            }
            payload.prompts.removeAll { wanted.contains($0.id) }
        }
        broadcaster.send(.trashChanged)
    }

    // MARK: Helpers

    static func requireExisting(_ scope: PromptScope, in directory: ProfileDirectorySnapshot) throws {
        if case .profile(let id) = scope, !directory.existing.contains(id) { throw StudioError.notFound }
    }

    /// A live prompt whose scope exists (global, or a profile that exists).
    static func isVisible(_ stored: StoredPrompt, _ directory: ProfileDirectorySnapshot) -> Bool {
        guard let profileID = PromptScopeKey.profileID(of: stored.scopeKey) else { return true }
        return directory.existing.contains(profileID)
    }

    /// A live prompt whose profile no longer exists.
    static func isOrphan(_ stored: StoredPrompt, _ directory: ProfileDirectorySnapshot) -> Bool {
        !isVisible(stored, directory)
    }

    /// Explicitly trashed, or an orphan of a removed profile.
    static func inTrashFlow(_ id: String, _ payload: PromptsPayload, _ directory: ProfileDirectorySnapshot) -> Bool {
        if payload.trash.contains(where: { $0.prompt.id == id }) { return true }
        if let stored = payload.prompts.first(where: { $0.id == id }) { return isOrphan(stored, directory) }
        return false
    }

    static func live(_ payload: PromptsPayload, _ id: String) throws -> Prompt {
        guard let stored = payload.prompts.first(where: { $0.id == id }) else { throw StudioError.notFound }
        return stored.asPrompt
    }
}

extension PromptsPayload {
    /// Live prompts of `key` in the user's order. Prompts missing from the saved order follow,
    /// by creation date then id (self-healing for a damaged order list).
    func orderedIDs(for key: String) -> [String] {
        let inScope = Dictionary(uniqueKeysWithValues: prompts.filter { $0.scopeKey == key }.map { ($0.id, $0) })
        var result: [String] = []
        var seen: Set<String> = []
        for id in order[key] ?? [] where inScope[id] != nil && seen.insert(id).inserted { result.append(id) }
        let rest = inScope.values.filter { !seen.contains($0.id) }.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        return result + rest.map(\.id)
    }

    mutating func appendToOrder(_ id: String, key: String) {
        var ids = orderedIDs(for: key).filter { $0 != id }
        ids.append(id)
        order[key] = ids
    }

    mutating func removeFromOrder(_ id: String, key: String) {
        order[key] = orderedIDs(for: key).filter { $0 != id }
    }
}

/// Carries a value out of a `store.update` closure.
final class ChangeCounter: @unchecked Sendable {
    var value = 0
}

/// Holds one cancellable task behind a lock.
final class TaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?

    func set(_ new: Task<Void, Never>) {
        let old = lock.withLock { () -> Task<Void, Never>? in
            let previous = task
            task = new
            return previous
        }
        old?.cancel()
    }

    func cancel() {
        let old = lock.withLock { () -> Task<Void, Never>? in
            let previous = task
            task = nil
            return previous
        }
        old?.cancel()
    }
}
