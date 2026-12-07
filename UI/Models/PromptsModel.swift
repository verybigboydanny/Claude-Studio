import Foundation
import Observation

/// Presentation state for prompts: every scope's list, the trash, and all prompt operations, over the
/// `PromptStore` contract. Source: Docs/UI/app-shell-architecture.md section 4, Docs/Contracts/02 v3.
///
/// One shared instance serves every window. It never persists anything itself; the store is the
/// single source of truth. Unsaved editor text is NOT here (it lives in each editor's
/// `PromptDraftSession`), so a reload or another window can never overwrite it.
///
/// Mutations are serialised: while one is in flight further ones are rejected, which keeps optimistic
/// updates and their rollbacks from interleaving. Copy, search and selection never need a mutation.
@MainActor
@Observable
final class PromptsModel {
    private let store: any PromptStore

    /// Per-scope load state. A scope that was never requested is `.idle`.
    private(set) var scopes: [PromptScope: LoadState<ScopeContent>] = [:]
    /// The trash across all scopes, newest first.
    private(set) var trash: LoadState<[TrashedPrompt]> = .idle
    private(set) var trashWarnings: [StoreWarning] = []
    /// The most recent failed user-initiated operation, until dismissed.
    private(set) var presentedError: PresentedError?
    private(set) var isMutating = false
    /// Set after a delete so the UI can offer Undo; cleared by undo, dismissal or the next delete.
    private(set) var undoOffer: UndoOffer?

    @ObservationIgnored private var observationTask: Task<Void, Never>?
    @ObservationIgnored private var refreshing: Set<PromptScope> = []
    @ObservationIgnored private var queuedRefresh: Set<PromptScope> = []
    @ObservationIgnored private var trashRefreshQueued = false

    init(store: any PromptStore) {
        self.store = store
    }

    // MARK: - Derived state

    func state(for scope: PromptScope) -> LoadState<ScopeContent> { scopes[scope] ?? .idle }
    func prompts(in scope: PromptScope) -> [Prompt] { state(for: scope).value?.prompts ?? [] }
    func categories(in scope: PromptScope) -> [String] { state(for: scope).value?.categories ?? [] }
    func warnings(in scope: PromptScope) -> [StoreWarning] { state(for: scope).value?.warnings ?? [] }

    func prompt(_ id: PromptID, in scope: PromptScope) -> Prompt? {
        prompts(in: scope).first { $0.id == id }
    }

    /// True when any loaded part of the store reported that writes will fail.
    var isEditingDisabled: Bool {
        let all = scopes.values.compactMap(\.value).flatMap(\.warnings) + trashWarnings
        return StoreWarningPresentation.disablesEditing(all)
    }

    var canEdit: Bool { !isEditingDisabled && !isMutating }
    var trashedPrompts: [TrashedPrompt] { trash.value ?? [] }

    // MARK: - Lifecycle

    /// Observes external changes. Safe to call from every window.
    func start() {
        guard observationTask == nil else { return }
        let changes = store.changes()
        observationTask = Task { [weak self] in
            for await change in changes {
                guard let self else { return }
                await self.handle(change)
            }
        }
    }

    func stop() {
        observationTask?.cancel()
        observationTask = nil
    }

    private func handle(_ change: StoreChange) async {
        switch change {
        case .promptsChanged(let scope):
            if let scope { await refresh(scope) } else { await refreshAll() }
        case .trashChanged:
            await refreshTrash()
        case .profilesChanged, .runningStateChanged, .skillsChanged:
            break
        }
    }

    // MARK: - Loading

    func load(_ scope: PromptScope) async {
        scopes[scope] = .loading
        await fetch(scope, userInitiated: false)
    }

    /// Loads a scope the first time it is shown (or after a failure); otherwise does nothing.
    func loadIfNeeded(_ scope: PromptScope) async {
        switch state(for: scope) {
        case .idle, .failed: await load(scope)
        case .loading, .loaded: break
        }
    }

    /// Reloads without flashing the loading state. Overlapping calls collapse into one follow-up.
    func refresh(_ scope: PromptScope, userInitiated: Bool = false) async {
        if isMutating || refreshing.contains(scope) {
            queuedRefresh.insert(scope)
            return
        }
        refreshing.insert(scope)
        repeat {
            queuedRefresh.remove(scope)
            await fetch(scope, userInitiated: userInitiated)
        } while queuedRefresh.contains(scope) && !isMutating
        refreshing.remove(scope)
    }

    func refreshAll() async {
        for scope in scopes.keys { await refresh(scope) }
        if case .loaded = trash { await refreshTrash() }
    }

    func loadTrash() async {
        trash = .loading
        await fetchTrash(userInitiated: false)
    }

    func loadTrashIfNeeded() async {
        switch trash {
        case .idle, .failed: await loadTrash()
        case .loading, .loaded: break
        }
    }

    func refreshTrash() async {
        if isMutating { trashRefreshQueued = true; return }
        await fetchTrash(userInitiated: false)
    }

    func dismissError() { presentedError = nil }
    func dismissUndo() { undoOffer = nil }

    // MARK: - Mutations

    /// Creates a prompt (a valid "Untitled Prompt" by default) and returns it so the UI can select it.
    @discardableResult
    func create(in scope: PromptScope, draft: PromptDraft? = nil) async -> Prompt? {
        let draft = draft ?? PromptDraft(title: PromptInput.defaultTitle, body: "")
        return await mutate { () -> Prompt? in
            do {
                let prompt = try await store.createPrompt(draft, in: scope)
                append(prompt, to: scope)
                return prompt
            } catch {
                fail(error, refreshing: [scope])
                return nil
            }
        }
    }

    /// Stores an edited prompt. Never shows an alert: the editor owns how a failure is presented,
    /// because losing typed text is worse than any message.
    func save(_ prompt: Prompt, with draft: PromptDraft) async -> SaveOutcome {
        let outcome = await mutate { () -> SaveOutcome? in
            do {
                let updated = try await store.updatePrompt(prompt.id, with: draft, expecting: prompt.revision)
                replace(updated)
                if updated.category != prompt.category { queuedRefresh.insert(updated.scope) }
                return .saved(updated)
            } catch is CancellationError {
                return .busy
            } catch {
                let studioError = StudioError(wrapping: error)
                if case .conflict(let current) = studioError {
                    replace(current)
                    return .conflict(current)
                }
                switch studioError {
                case .notFound, .orderMismatch: queuedRefresh.insert(prompt.scope)
                default: break
                }
                return .failed(StudioErrorPresentation(studioError))
            }
        }
        if let outcome { return outcome }
        return isEditingDisabled ? .readOnly : .busy
    }

    /// Moves a prompt to another scope (same id; appended to the end of the target).
    @discardableResult
    func move(_ prompt: Prompt, to target: PromptScope) async -> Prompt? {
        guard target != prompt.scope else { return prompt }
        return await mutate { () -> Prompt? in
            do {
                let moved = try await store.movePrompt(prompt.id, to: target, expecting: prompt.revision)
                remove(prompt.id, from: prompt.scope)
                append(moved, to: target)
                queuedRefresh.insert(prompt.scope)
                queuedRefresh.insert(target)
                return moved
            } catch {
                fail(error, refreshing: [prompt.scope, target])
                return nil
            }
        }
    }

    /// Moves a prompt to the trash and offers Undo. Always recoverable, so no confirmation.
    @discardableResult
    func delete(_ prompt: Prompt) async -> Bool {
        let result = await mutate { () -> Bool? in
            do {
                let trashed = try await store.deletePrompt(prompt.id)
                remove(prompt.id, from: prompt.scope)
                if case .loaded(var items) = trash {
                    items.insert(trashed, at: 0)
                    trash = .loaded(items)
                }
                undoOffer = UndoOffer(promptID: prompt.id, title: prompt.title)
                queuedRefresh.insert(prompt.scope)
                return true
            } catch {
                fail(error, refreshing: [prompt.scope])
                return false
            }
        }
        return result ?? false
    }

    /// Brings back the most recently deleted prompt, to its original position.
    @discardableResult
    func undoDelete() async -> Prompt? {
        guard let offer = undoOffer else { return nil }
        undoOffer = nil
        return await restore(offer.promptID, to: nil)
    }

    /// Restores from the trash. `scope: nil` means the original scope; a prompt whose profile is gone
    /// needs an explicit scope (`.originalScopeUnavailable` otherwise).
    @discardableResult
    func restore(_ id: PromptID, to scope: PromptScope?) async -> Prompt? {
        await mutate { () -> Prompt? in
            do {
                let restored = try await store.restorePrompt(id, to: scope)
                removeFromTrash([id])
                queuedRefresh.insert(restored.scope)
                return restored
            } catch {
                fail(error)
                trashRefreshQueued = true
                return nil
            }
        }
    }

    /// Permanently deletes from the trash. All-or-nothing.
    @discardableResult
    func purge(_ ids: [PromptID]) async -> Bool {
        let result = await mutate { () -> Bool? in
            do {
                try await store.purgePrompts(ids)
                removeFromTrash(ids)
                return true
            } catch {
                fail(error)
                trashRefreshQueued = true
                return false
            }
        }
        return result ?? false
    }

    /// Reorders the whole scope (Custom Order). Optimistic, rolled back if the store refuses.
    @discardableResult
    func reorder(in scope: PromptScope, fromOffsets offsets: IndexSet, toOffset destination: Int) async -> Bool {
        let previous = prompts(in: scope)
        let reordered = Reorder.move(previous, fromOffsets: offsets, toOffset: destination)
        return await applyOrder(reordered, previous: previous, in: scope)
    }

    /// Reorders within one category (Grouped by Category); `category: nil` is "Uncategorised".
    /// The full flat order is submitted, with every other prompt left where it was.
    @discardableResult
    func reorder(
        in scope: PromptScope, category: String?, fromOffsets offsets: IndexSet, toOffset destination: Int
    ) async -> Bool {
        let previous = prompts(in: scope)
        let reordered = Reorder.moveWithinGroup(
            previous, where: { Self.sameCategory($0.category, category) },
            fromOffsets: offsets, toOffset: destination)
        return await applyOrder(reordered, previous: previous, in: scope)
    }

    /// Renames a category everywhere in the scope; `nil` removes it. Returns how many prompts changed.
    @discardableResult
    func renameCategory(_ name: String, to newName: String?, in scope: PromptScope) async -> Int? {
        await mutate { () -> Int? in
            do {
                let count = try await store.renameCategory(name, to: newName, in: scope)
                queuedRefresh.insert(scope)
                trashRefreshQueued = true
                return count
            } catch {
                fail(error, refreshing: [scope])
                return nil
            }
        }
    }

    // MARK: - Import and export (results are returned, not alerted: sheets show them inline)

    func importPrompts(from url: URL, into scope: PromptScope) async -> Result<ImportReport, StudioError> {
        let result = await mutate { () -> Result<ImportReport, StudioError>? in
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            do {
                let report = try await store.importPrompts(from: url, into: scope)
                queuedRefresh.insert(scope)
                return .success(report)
            } catch {
                return .failure(StudioError(wrapping: error))
            }
        }
        return result ?? .failure(blockedError)
    }

    /// Exporting does not change the store, so it also works when editing is disabled.
    func exportPrompts(_ ids: [PromptID], to url: URL) async -> Result<Void, StudioError> {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            try await store.exportPrompts(ids, to: url)
            return .success(())
        } catch {
            return .failure(StudioError(wrapping: error))
        }
    }

    func exportSkill(
        _ ids: [PromptID], skill: SkillSpec, to url: URL
    ) async -> Result<SkillExportReport, StudioError> {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            return .success(try await store.exportSkillBundle(ids, skill: skill, to: url))
        } catch {
            return .failure(StudioError(wrapping: error))
        }
    }

    // MARK: - Internals

    private var blockedError: StudioError {
        .unknown(message: isEditingDisabled
            ? String(localized: "Editing is turned off because Claude Studio is open in another window or app.")
            : String(localized: "Another change is still in progress. Try again in a moment."))
    }

    private func mutate<T>(_ body: () async -> T?) async -> T? {
        guard canEdit else { return nil }
        isMutating = true
        let result = await body()
        isMutating = false
        await flushQueuedRefreshes()
        return result
    }

    private func flushQueuedRefreshes() async {
        let pending = queuedRefresh
        queuedRefresh.removeAll()
        for scope in pending { await refresh(scope) }
        if trashRefreshQueued {
            trashRefreshQueued = false
            await fetchTrash(userInitiated: false)
        }
    }

    private func applyOrder(_ reordered: [Prompt], previous: [Prompt], in scope: PromptScope) async -> Bool {
        guard reordered.map(\.id) != previous.map(\.id) else { return false }
        let result = await mutate { () -> Bool? in
            setPrompts(reordered, in: scope)
            do {
                try await store.setPromptOrder(reordered.map(\.id), in: scope)
                return true
            } catch {
                setPrompts(previous, in: scope)
                fail(error, refreshing: [scope])
                return false
            }
        }
        return result ?? false
    }

    private func fetch(_ scope: PromptScope, userInitiated: Bool) async {
        do {
            let snapshot = try await store.prompts(in: scope)
            scopes[scope] = .loaded(ScopeContent(
                prompts: snapshot.prompts, categories: snapshot.categories, warnings: snapshot.warnings))
        } catch is CancellationError {
            return
        } catch {
            let studioError = StudioError(wrapping: error)
            if case .loaded = state(for: scope) {
                if userInitiated { presentedError = PresentedError(presentation: StudioErrorPresentation(studioError)) }
            } else {
                scopes[scope] = .failed(studioError)
            }
        }
    }

    private func fetchTrash(userInitiated: Bool) async {
        do {
            let snapshot = try await store.trashedPrompts()
            trash = .loaded(snapshot.items)
            trashWarnings = snapshot.warnings
        } catch is CancellationError {
            return
        } catch {
            let studioError = StudioError(wrapping: error)
            if case .loaded = trash {
                if userInitiated { presentedError = PresentedError(presentation: StudioErrorPresentation(studioError)) }
            } else {
                trash = .failed(studioError)
            }
        }
    }

    private func fail(_ error: Error, refreshing scopes: [PromptScope] = []) {
        if error is CancellationError { return }
        let studioError = StudioError(wrapping: error)
        presentedError = PresentedError(presentation: StudioErrorPresentation(studioError))
        switch studioError {
        case .notFound, .orderMismatch, .conflict:
            for scope in scopes { queuedRefresh.insert(scope) }
            trashRefreshQueued = true
        default:
            break
        }
    }

    // MARK: Local copies (applied after the store confirms, or optimistically for reorder)

    private func setPrompts(_ prompts: [Prompt], in scope: PromptScope) {
        guard case .loaded(var content) = state(for: scope) else { return }
        content.prompts = prompts
        scopes[scope] = .loaded(content)
    }

    private func append(_ prompt: Prompt, to scope: PromptScope) {
        guard case .loaded(var content) = state(for: scope) else { return }
        content.prompts.append(prompt)
        if let category = prompt.category,
           !content.categories.contains(where: { $0.caseInsensitiveCompare(category) == .orderedSame }) {
            content.categories.append(category)
            content.categories.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        scopes[scope] = .loaded(content)
    }

    private func replace(_ prompt: Prompt) {
        guard case .loaded(var content) = state(for: prompt.scope),
              let index = content.prompts.firstIndex(where: { $0.id == prompt.id }) else { return }
        content.prompts[index] = prompt
        scopes[prompt.scope] = .loaded(content)
    }

    private func remove(_ id: PromptID, from scope: PromptScope) {
        guard case .loaded(var content) = state(for: scope) else { return }
        content.prompts.removeAll { $0.id == id }
        scopes[scope] = .loaded(content)
    }

    private func removeFromTrash(_ ids: [PromptID]) {
        guard case .loaded(var items) = trash else { return }
        let removed = Set(ids)
        items.removeAll { removed.contains($0.id) }
        trash = .loaded(items)
    }

    private static func sameCategory(_ a: String?, _ b: String?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case (let a?, let b?): a.caseInsensitiveCompare(b) == .orderedSame
        default: false
        }
    }
}
