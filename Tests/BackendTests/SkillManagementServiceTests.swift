import Foundation
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#endif

@Suite("SkillManagementService")
struct SkillManagementServiceTests {
    @Test func crudProfileAssignmentAndZipExport() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let paths = StudioPaths(
            studioRoot: dir.path("Studio"),
            launchersDirectory: dir.path("Apps"),
            instancesDirectory: dir.path("Instances"),
            defaultInstanceDirectory: dir.path("Default"))
        let services = try StudioServices.make(paths: paths)

        let design = ProfileID(rawValue: "design")
        let research = ProfileID(rawValue: "research")

        let created = try await services.skills.createSkill(SkillDraft(
            name: "review-checklist",
            description: "Use for PR reviews.",
            body: "Check tests and boundaries.",
            profileIDs: [design]))
        #expect(created.profileIDs == [design])

        let updated = try await services.skills.setSkillProfiles(created.id, profiles: [design, research])
        #expect(updated.profileIDs == [design, research])

        let snapshot = try await services.skills.skills()
        #expect(snapshot.skills.count == 1)
        #expect(snapshot.skills[0].profileIDs == [design, research])

        let zipURL = dir.path("review-checklist.zip")
        let report = try await services.skills.exportSkillZip(created.id, to: zipURL)
        #expect(report.skillFolderName == "review-checklist")
        #expect(FileManager.default.fileExists(atPath: zipURL.path))

        try await services.skills.deleteSkill(created.id)
        let afterDelete = try await services.skills.skills()
        #expect(afterDelete.skills.isEmpty)
    }

    @Test func rejectsReservedNamesAndDuplicates() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let paths = StudioPaths(
            studioRoot: dir.path("Studio"),
            launchersDirectory: dir.path("Apps"),
            instancesDirectory: dir.path("Instances"),
            defaultInstanceDirectory: dir.path("Default"))
        let services = try StudioServices.make(paths: paths)

        await #expect(throws: StudioError.invalidName(reason: .forbiddenCharacters)) {
            _ = try await services.skills.createSkill(SkillDraft(name: "claude-helper", description: "desc"))
        }

        _ = try await services.skills.createSkill(SkillDraft(name: "valid-skill", description: "desc"))
        await #expect(throws: StudioError.nameConflict) {
            _ = try await services.skills.createSkill(SkillDraft(name: "valid-skill", description: "desc 2"))
        }
    }

    @Test func exportsAndImportsMarkdownAndZipSkills() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let paths = StudioPaths(
            studioRoot: dir.path("Studio"),
            launchersDirectory: dir.path("Apps"),
            instancesDirectory: dir.path("Instances"),
            defaultInstanceDirectory: dir.path("Default"))
        let services = try StudioServices.make(paths: paths)
        let design = ProfileID(rawValue: "design")

        let created = try await services.skills.createSkill(SkillDraft(
            name: "alpha-skill",
            description: "Alpha description.",
            body: "Do alpha things.",
            profileIDs: [design]))

        let mdURL = dir.path("alpha-skill.md")
        _ = try await services.skills.exportSkillMarkdown(created.id, to: mdURL)
        #expect(FileManager.default.fileExists(atPath: mdURL.path))

        let zipURL = dir.path("alpha-skill.zip")
        _ = try await services.skills.exportSkillZip(created.id, to: zipURL)

        try await services.skills.deleteSkill(created.id)

        let importedFromMD = try await services.skills.importSkill(from: mdURL, assignTo: [design])
        #expect(importedFromMD.name == "alpha-skill")
        #expect(importedFromMD.description == "Alpha description.")
        #expect(importedFromMD.body == "Do alpha things.")
        #expect(importedFromMD.profileIDs == [design])

        try await services.skills.deleteSkill(importedFromMD.id)

        let importedFromZip = try await services.skills.importSkill(from: zipURL, assignTo: [design])
        #expect(importedFromZip.name == "alpha-skill")
        #expect(importedFromZip.description == "Alpha description.")
        #expect(importedFromZip.body == "Do alpha things.")
    }
}
