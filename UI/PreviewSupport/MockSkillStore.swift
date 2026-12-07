#if DEBUG
import Foundation
import Synchronization

/// TEMPORARY, for previews and unit tests only. Never wired into the shipping app.
final class MockSkillStore: SkillStore, Sendable {
    private struct State: Sendable {
        var skills: [Skill]
        var warnings: [StoreWarning]
        var counter = 1
        var continuations: [AsyncStream<StoreChange>.Continuation] = []
    }

    private let state: Mutex<State>

    init(skills: [Skill] = MockSkillStore.defaultSkills, warnings: [StoreWarning] = []) {
        self.state = Mutex(State(skills: skills, warnings: warnings))
    }

    static var defaultSkills: [Skill] {
        [
            Skill(
                id: SkillID(rawValue: "sk_1"),
                name: "code-review-helper",
                description: "Use when reviewing Swift or TypeScript pull requests.",
                body: "Check concurrency safety, edge cases, and error handling.",
                profileIDs: [PromptFixtures.design],
                createdAt: ProfileFixtures.referenceDate,
                modifiedAt: ProfileFixtures.referenceDate,
                revision: Revision(rawValue: "r1")),
            Skill(
                id: SkillID(rawValue: "sk_2"),
                name: "research-synthesis",
                description: "Use when summarizing multiple technical documents.",
                body: "Extract key claims, cite sources, and list open questions.",
                profileIDs: [PromptFixtures.design, PromptFixtures.research],
                createdAt: ProfileFixtures.referenceDate,
                modifiedAt: ProfileFixtures.referenceDate,
                revision: Revision(rawValue: "r1")),
        ]
    }

    func skills() async throws -> SkillSnapshot {
        state.withLock { SkillSnapshot(skills: $0.skills, warnings: $0.warnings) }
    }

    func createSkill(_ draft: SkillDraft) async throws -> Skill {
        let now = Date()
        let created = state.withLock { s -> Skill in
            s.counter += 1
            let skill = Skill(
                id: SkillID(rawValue: "sk_\(s.counter)"),
                name: draft.name,
                description: draft.description,
                body: draft.body,
                profileIDs: draft.profileIDs,
                createdAt: now,
                modifiedAt: now,
                revision: Revision(rawValue: "r1"))
            s.skills.append(skill)
            return skill
        }
        emit(.skillsChanged)
        return created
    }

    func updateSkill(_ id: SkillID, with draft: SkillDraft, expecting revision: Revision) async throws -> Skill {
        let now = Date()
        let updated = try state.withLock { s -> Skill in
            guard let index = s.skills.firstIndex(where: { $0.id == id }) else { throw StudioError.notFound }
            var skill = s.skills[index]
            skill.name = draft.name
            skill.description = draft.description
            skill.body = draft.body
            skill.profileIDs = draft.profileIDs
            s.skills[index] = Skill(
                id: skill.id,
                name: draft.name,
                description: draft.description,
                body: draft.body,
                profileIDs: draft.profileIDs,
                createdAt: skill.createdAt,
                modifiedAt: now,
                revision: Revision(rawValue: "r\(Int.random(in: 2...9999))"))
            return s.skills[index]
        }
        emit(.skillsChanged)
        return updated
    }

    func setSkillProfiles(_ id: SkillID, profiles: Set<ProfileID>) async throws -> Skill {
        let now = Date()
        let updated = try state.withLock { s -> Skill in
            guard let index = s.skills.firstIndex(where: { $0.id == id }) else { throw StudioError.notFound }
            let old = s.skills[index]
            let next = Skill(
                id: old.id,
                name: old.name,
                description: old.description,
                body: old.body,
                profileIDs: profiles,
                createdAt: old.createdAt,
                modifiedAt: now,
                revision: Revision(rawValue: "r\(Int.random(in: 2...9999))"))
            s.skills[index] = next
            return next
        }
        emit(.skillsChanged)
        return updated
    }

    func deleteSkill(_ id: SkillID) async throws {
        try state.withLock { s in
            guard let index = s.skills.firstIndex(where: { $0.id == id }) else { throw StudioError.notFound }
            s.skills.remove(at: index)
        }
        emit(.skillsChanged)
    }

    func exportSkillZip(_ id: SkillID, to destination: URL) async throws -> SkillExportReport {
        let skill = try state.withLock { s -> Skill in
            guard let found = s.skills.first(where: { $0.id == id }) else { throw StudioError.notFound }
            return found
        }
        return SkillExportReport(destination: destination, skillFolderName: skill.name, promptCount: 1, byteCount: 256)
    }

    func exportSkillMarkdown(_ id: SkillID, to destination: URL) async throws -> SkillExportReport {
        let skill = try state.withLock { s -> Skill in
            guard let found = s.skills.first(where: { $0.id == id }) else { throw StudioError.notFound }
            return found
        }
        return SkillExportReport(destination: destination, skillFolderName: skill.name, promptCount: 1, byteCount: 128)
    }

    func importSkill(from source: URL, assignTo profiles: Set<ProfileID>) async throws -> Skill {
        let name = source.deletingPathExtension().lastPathComponent.lowercased()
        return try await createSkill(SkillDraft(
            name: name.isEmpty ? "imported-skill" : name,
            description: "Imported skill.",
            body: "Imported instructions.",
            profileIDs: profiles))
    }

    func changes() -> AsyncStream<StoreChange> {
        AsyncStream { continuation in
            state.withLock { $0.continuations.append(continuation) }
        }
    }

    private func emit(_ change: StoreChange) {
        let continuations = state.withLock { $0.continuations }
        for c in continuations { c.yield(change) }
    }
}
#endif
