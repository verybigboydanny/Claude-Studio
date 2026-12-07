import Foundation
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#endif

@Suite("BigBoyClaudes and profile customization")
struct BigBoyClaudesTests {
    @Test func createsAndImportsProfilesInBigBoyClaudesAndSetsIcon() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let paths = StudioPaths(
            studioRoot: dir.path("Studio"),
            launchersDirectory: dir.path("Apps"),
            instancesDirectory: dir.path("Instances"),
            defaultInstanceDirectory: dir.path("Default"),
            bigBoyClaudesDirectory: dir.path("BigBoyClaudes"))
        let services = try StudioServices.make(paths: paths)

        let created = try await services.profiles.createProfile(name: "Work Space", iconName: "terminal")
        #expect(created.displayName == "Work Space")
        #expect(created.details.iconName == "terminal")
        #expect(created.details.location?.path.contains("BigBoyClaudes") == true)

        let updated = try await services.profiles.setProfileIcon(created.id, iconName: "sparkles")
        #expect(updated.details.iconName == "sparkles")

        let sourceDir = dir.path("ExternalProfile")
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: sourceDir.appendingPathComponent("note.txt"))

        let imported = try await services.profiles.importProfile(from: sourceDir, name: "Imported One")
        #expect(imported.displayName == "Imported One")
        #expect(FileManager.default.fileExists(atPath: imported.details.location!.appendingPathComponent("note.txt").path))
    }
}
