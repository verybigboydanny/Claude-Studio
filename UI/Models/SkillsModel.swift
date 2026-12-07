import Foundation
import Observation

/// Presentation state for Studio-managed Skills, over the `SkillStore` contract.
@MainActor
@Observable
final class SkillsModel {
    private let store: any SkillStore

    private(set) var state: LoadState<[Skill]> = .idle
    private(set) var warnings: [StoreWarning] = []
    private(set) var presentedError: PresentedError?
    private(set) var isMutating = false

    @ObservationIgnored private var observationTask: Task<Void, Never>?
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private var refreshQueued = false

    init(store: any SkillStore) {
        self.store = store
    }

    var skills: [Skill] { state.value ?? [] }
    var isEditingDisabled: Bool { StoreWarningPresentation.disablesEditing(warnings) }
    var canEdit: Bool { !isEditingDisabled && !isMutating }

    func skill(for id: SkillID) -> Skill? {
        skills.first { $0.id == id }
    }

    func skills(for profileID: ProfileID) -> [Skill] {
        skills.filter { $0.profileIDs.contains(profileID) }
    }

    func start() {
        guard observationTask == nil else { return }
        let changes = store.changes()
        observationTask = Task { [weak self] in
            for await change in changes where change == .skillsChanged {
                guard let self else { return }
                await self.refresh()
            }
        }
    }

    func stop() {
        observationTask?.cancel()
        observationTask = nil
    }

    func load() async {
        state = .loading
        await fetch(userInitiated: false)
    }

    func loadIfNeeded() async {
        switch state {
        case .idle, .failed: await load()
        case .loading, .loaded: break
        }
    }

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

    func dismissError() { presentedError = nil }

    @discardableResult
    func create(draft: SkillDraft) async -> Skill? {
        await mutate {
            do {
                let created = try await store.createSkill(draft)
                var current = skills
                current.append(created)
                state = .loaded(current)
                return created
            } catch {
                fail(error)
                return nil
            }
        }
    }

    @discardableResult
    func update(_ skill: Skill, with draft: SkillDraft) async -> Skill? {
        await mutate {
            do {
                let updated = try await store.updateSkill(skill.id, with: draft, expecting: skill.revision)
                replace(updated)
                return updated
            } catch {
                fail(error)
                return nil
            }
        }
    }

    @discardableResult
    func setProfiles(_ profiles: Set<ProfileID>, for skill: Skill) async -> Skill? {
        await mutate {
            do {
                let updated = try await store.setSkillProfiles(skill.id, profiles: profiles)
                replace(updated)
                return updated
            } catch {
                fail(error)
                return nil
            }
        }
    }

    @discardableResult
    func toggleProfile(_ profileID: ProfileID, for skill: Skill) async -> Skill? {
        var next = skill.profileIDs
        if next.contains(profileID) {
            next.remove(profileID)
        } else {
            next.insert(profileID)
        }
        return await setProfiles(next, for: skill)
    }

    @discardableResult
    func delete(_ skill: Skill) async -> Bool {
        let result = await mutate { () -> Bool? in
            do {
                try await store.deleteSkill(skill.id)
                var current = skills
                current.removeAll { $0.id == skill.id }
                state = .loaded(current)
                return true
            } catch {
                fail(error)
                return false
            }
        }
        return result ?? false
    }

    func exportZip(_ skill: Skill, to url: URL) async -> Result<SkillExportReport, StudioError> {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            return .success(try await store.exportSkillZip(skill.id, to: url))
        } catch {
            return .failure(StudioError(wrapping: error))
        }
    }

    func exportMarkdown(_ skill: Skill, to url: URL) async -> Result<SkillExportReport, StudioError> {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            return .success(try await store.exportSkillMarkdown(skill.id, to: url))
        } catch {
            return .failure(StudioError(wrapping: error))
        }
    }

    @discardableResult
    func importSkill(from url: URL, assignTo profiles: Set<ProfileID>) async -> Skill? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        return await mutate {
            do {
                let imported = try await store.importSkill(from: url, assignTo: profiles)
                var current = skills
                current.append(imported)
                state = .loaded(current)
                return imported
            } catch {
                fail(error)
                return nil
            }
        }
    }

    // MARK: - Internals

    private func mutate<T>(_ body: () async -> T?) async -> T? {
        guard canEdit else { return nil }
        isMutating = true
        let result = await body()
        isMutating = false
        if refreshQueued {
            refreshQueued = false
            await fetch(userInitiated: false)
        }
        return result
    }

    private func fetch(userInitiated: Bool) async {
        do {
            let snapshot = try await store.skills()
            state = .loaded(snapshot.skills)
            warnings = snapshot.warnings
        } catch is CancellationError {
            return
        } catch {
            let studioError = StudioError(wrapping: error)
            if case .loaded = state {
                if userInitiated { presentedError = PresentedError(presentation: StudioErrorPresentation(studioError)) }
            } else {
                state = .failed(studioError)
            }
        }
    }

    private func fail(_ error: Error) {
        if error is CancellationError { return }
        presentedError = PresentedError(presentation: StudioErrorPresentation(StudioError(wrapping: error)))
        refreshQueued = true
    }

    private func replace(_ updated: Skill) {
        guard case .loaded(var list) = state,
              let index = list.firstIndex(where: { $0.id == updated.id }) else { return }
        list[index] = updated
        state = .loaded(list)
    }
}
