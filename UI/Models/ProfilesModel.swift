import Foundation
import Observation

/// Presentation state for the profile list, over the `ProfileStore` contract.
/// Source: Docs/UI/app-shell-architecture.md section 4 and Docs/Contracts/04 section 2.
///
/// One shared instance serves every window (data is shared; selection and editing state are per
/// window). It never persists anything and never reads Claude's files: every change goes through
/// the store, and the store is the single source of truth.
///
/// Mutations are serialised: while one is in flight (`isMutating`) further ones are rejected and the
/// UI disables them. This keeps optimistic updates and their rollbacks from interleaving.
@MainActor
@Observable
final class ProfilesModel {
    private let store: any ProfileStore

    /// Load state of the profile list.
    private(set) var state: LoadState<[Profile]> = .idle
    /// Non-fatal problems returned with the last snapshot.
    private(set) var warnings: [StoreWarning] = []
    /// The most recent failed user-initiated operation, until dismissed.
    private(set) var presentedError: PresentedError?
    /// True while a rename or reorder is in flight.
    private(set) var isMutating = false
    /// Rolling resource samples (newest last, capped at 30) per profile for graph rendering.
    private(set) var resourceHistory: [ProfileID: [ProfileResourceUsage]] = [:]

    @ObservationIgnored private var observationTask: Task<Void, Never>?
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private var refreshQueued = false

    init(store: any ProfileStore) {
        self.store = store
    }

    // MARK: - Derived state

    /// Profiles in the user's order (empty until loaded).
    var profiles: [Profile] { state.value ?? [] }

    var renameBehavior: ProfileRenameBehavior { store.renameBehavior }

    /// True when the store reported that writes will fail (another Claude Studio process owns it).
    var isEditingDisabled: Bool { StoreWarningPresentation.disablesEditing(warnings) }

    /// Whether a rename or reorder can start right now.
    var canEdit: Bool { !isEditingDisabled && !isMutating }

    func profile(for id: ProfileID) -> Profile? {
        profiles.first { $0.id == id }
    }

    func canMoveUp(_ id: ProfileID) -> Bool {
        guard canEdit, let index = profiles.firstIndex(where: { $0.id == id }) else { return false }
        return Reorder.offsetForMovingUp(from: index) != nil
    }

    func canMoveDown(_ id: ProfileID) -> Bool {
        guard canEdit, let index = profiles.firstIndex(where: { $0.id == id }) else { return false }
        return Reorder.offsetForMovingDown(from: index, count: profiles.count) != nil
    }

    // MARK: - Lifecycle

    /// Starts loading and observing external changes. Safe to call from every window: only the
    /// first call does anything.
    func start() {
        guard observationTask == nil else { return }
        let changes = store.changes()
        observationTask = Task { [weak self] in
            for await _ in changes {
                guard let self else { return }
                await self.refresh()
            }
        }
        Task { await load() }
    }

    /// Stops observing external changes.
    func stop() {
        observationTask?.cancel()
        observationTask = nil
    }

    /// Loads from scratch, showing the loading state. Used for the first load and for Retry.
    func load() async {
        state = .loading
        await fetch(userInitiated: false)
    }

    /// Reloads without flashing the loading state. Calls that arrive while a refresh or a mutation
    /// is running are coalesced into one follow-up refresh.
    func refresh(userInitiated: Bool = false) async {
        if isMutating || isRefreshing {
            refreshQueued = true
            return
        }
        isRefreshing = true
        repeat {
            refreshQueued = false
            await fetch(userInitiated: userInitiated)
        } while refreshQueued && !isMutating
        isRefreshing = false
    }

    func dismissError() {
        presentedError = nil
    }

    // MARK: - Mutations

    /// Sets (or, with `nil`, removes) the Studio alias. Returns whether it succeeded.
    /// The backend is the authority on validity; this only presents its answer.
    @discardableResult
    func rename(_ id: ProfileID, to newName: String?) async -> Bool {
        await mutate {
            do {
                let updated = try await store.renameProfile(id, to: newName)
                if case .loaded(var current) = state, let index = current.firstIndex(where: { $0.id == id }) {
                    current[index] = updated
                    state = .loaded(current)
                }
                return true
            } catch {
                fail(error, nameKind: .profileAlias)
                return false
            }
        }
    }

    /// Reorders optimistically, then submits the full new order; rolls back if the store refuses.
    @discardableResult
    func move(fromOffsets offsets: IndexSet, toOffset destination: Int) async -> Bool {
        let previous = profiles
        let reordered = Reorder.move(previous, fromOffsets: offsets, toOffset: destination)
        guard reordered.map(\.id) != previous.map(\.id) else { return false }

        return await mutate {
            state = .loaded(reordered)
            do {
                try await store.setProfileOrder(reordered.map(\.id))
                return true
            } catch {
                state = .loaded(previous)
                fail(error)
                return false
            }
        }
    }

    @discardableResult
    func moveUp(_ id: ProfileID) async -> Bool {
        guard let index = profiles.firstIndex(where: { $0.id == id }),
              let destination = Reorder.offsetForMovingUp(from: index) else { return false }
        return await move(fromOffsets: [index], toOffset: destination)
    }

    @discardableResult
    func moveDown(_ id: ProfileID) async -> Bool {
        guard let index = profiles.firstIndex(where: { $0.id == id }),
              let destination = Reorder.offsetForMovingDown(from: index, count: profiles.count) else { return false }
        return await move(fromOffsets: [index], toOffset: destination)
    }

    // MARK: - Process control

    func open(_ id: ProfileID) async {
        do {
            try await store.openProfile(id)
            await refresh()
        } catch {
            fail(error)
        }
    }

    func openSelected(_ ids: [ProfileID]) async {
        do {
            try await store.openProfiles(ids)
            await refresh()
        } catch {
            fail(error)
        }
    }

    func openAll() async {
        do {
            try await store.openAllProfiles()
            await refresh()
        } catch {
            fail(error)
        }
    }

    func quit(_ id: ProfileID) async {
        do {
            try await store.quitProfile(id)
            try? await Task.sleep(for: .milliseconds(300))
            await refresh()
        } catch {
            fail(error)
        }
    }

    func quitSelected(_ ids: [ProfileID]) async {
        do {
            try await store.quitProfiles(ids)
            try? await Task.sleep(for: .milliseconds(300))
            await refresh()
        } catch {
            fail(error)
        }
    }

    func quitAll() async {
        do {
            try await store.quitAllProfiles()
            try? await Task.sleep(for: .milliseconds(300))
            await refresh()
        } catch {
            fail(error)
        }
    }

    // MARK: - Profile creation, import & icon customisation

    @discardableResult
    func setIcon(_ iconName: String?, for id: ProfileID) async -> Bool {
        await mutate {
            do {
                let updated = try await store.setProfileIcon(id, iconName: iconName)
                if case .loaded(var current) = state, let idx = current.firstIndex(where: { $0.id == id }) {
                    current[idx] = updated
                    state = .loaded(current)
                }
                return true
            } catch {
                fail(error)
                return false
            }
        }
    }

    @discardableResult
    func createProfile(name: String, iconName: String?) async -> Profile? {
        guard canEdit else { return nil }
        isMutating = true
        defer { isMutating = false }
        do {
            let created = try await store.createProfile(name: name, iconName: iconName)
            await fetch(userInitiated: false)
            return created
        } catch {
            fail(error, nameKind: .profileAlias)
            return nil
        }
    }

    func fetchImportableProfiles() async -> [ImportableProfile] {
        do {
            return try await store.importableProfiles()
        } catch {
            fail(error)
            return []
        }
    }

    @discardableResult
    func importProfile(from url: URL, name: String? = nil) async -> Profile? {
        guard canEdit else { return nil }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        isMutating = true
        defer { isMutating = false }
        do {
            let imported = try await store.importProfile(from: url, name: name)
            await fetch(userInitiated: false)
            return imported
        } catch {
            fail(error, nameKind: .profileAlias)
            return nil
        }
    }

    // MARK: - Internals

    private func mutate(_ body: () async -> Bool) async -> Bool {
        guard canEdit else { return false }
        isMutating = true
        let succeeded = await body()
        isMutating = false
        if refreshQueued { await refresh() }
        return succeeded
    }

    private func fetch(userInitiated: Bool) async {
        do {
            let snapshot = try await store.profiles()
            state = .loaded(snapshot.profiles)
            warnings = snapshot.warnings
            recordResourceSamples(snapshot.profiles)
        } catch is CancellationError {
            return
        } catch {
            let studioError = StudioError(wrapping: error)
            if case .loaded = state {
                // Keep showing the data we have; only tell the user if they asked for the refresh.
                if userInitiated { presentedError = PresentedError(presentation: StudioErrorPresentation(studioError)) }
            } else {
                state = .failed(studioError)
            }
        }
    }

    private func recordResourceSamples(_ profiles: [Profile]) {
        for profile in profiles {
            guard profile.details.isRunning == true, let usage = profile.details.resources else { continue }
            var history = resourceHistory[profile.id] ?? []
            history.append(usage)
            if history.count > 30 {
                history.removeFirst(history.count - 30)
            }
            resourceHistory[profile.id] = history
        }
    }

    private func fail(_ error: Error, nameKind: StudioErrorPresentation.NameKind = .profileAlias) {
        if error is CancellationError { return }
        let studioError = StudioError(wrapping: error)
        presentedError = PresentedError(presentation: StudioErrorPresentation(studioError, nameKind: nameKind))
        // The list changed underneath us: reload rather than trust our copy.
        switch studioError {
        case .notFound, .orderMismatch: refreshQueued = true
        default: break
        }
    }
}
