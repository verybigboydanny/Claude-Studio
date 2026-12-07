import Foundation
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#endif

@Suite("StudioServices")
struct StudioServicesTests {
    private func seeded(_ dir: TempDir, slugs: [String] = ["alpha", "beta"]) throws -> StudioPaths {
        try StudioServices.seedFixtureProfiles(in: dir.studioPaths, slugs: slugs)
        return dir.studioPaths
    }

    @Test func endToEndThroughTheProtocolsOnlyOnATemporaryLayout() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let services = try StudioServices.make(paths: try seeded(dir), detector: FakeDetector([ProfileID(rawValue: "beta")]))
        let profiles: any ProfileStore = services.profiles
        let prompts: any PromptStore = services.prompts

        #expect(services.isWritable)
        let listed = try await profiles.profiles()
        #expect(listed.profiles.map(\.id.rawValue) == ["default", "alpha", "beta"])
        #expect(listed.profiles.map(\.details.isRunning) == [false, false, true])
        #expect(listed.profiles[1].details.openCount == 2)
        #expect(listed.warnings.isEmpty)

        let renamed = try await profiles.renameProfile(ProfileID(rawValue: "alpha"), to: "Work")
        #expect(renamed.displayName == "Work" && renamed.isAliased)
        try await profiles.setProfileOrder(["beta", "default", "alpha"].map { ProfileID(rawValue: $0) })
        #expect(try await profiles.profiles().profiles.map(\.id.rawValue) == ["beta", "default", "alpha"])

        let scope = PromptScope.profile(ProfileID(rawValue: "alpha"))
        let created = try await prompts.createPrompt(PromptDraft(title: "Hello", summary: "s", category: "C", body: "body"), in: scope)
        let trashed = try await prompts.deletePrompt(created.id)
        #expect(trashed.originalProfileName == "Work")
        #expect(try await prompts.trashedPrompts().items.map(\.prompt.title) == ["Hello"])
        let restored = try await prompts.restorePrompt(created.id, to: nil)
        #expect(restored.scope == scope)
        #expect(try await prompts.prompts(in: scope).prompts.map(\.title) == ["Hello"])

        let zip = dir.path("Exports", "skill.zip")
        try FileManager.default.createDirectory(at: zip.deletingLastPathComponent(), withIntermediateDirectories: true)
        let report = try await prompts.exportSkillBundle([created.id], skill: SkillSpec(name: "work-prompts", description: "Use for work."), to: zip)
        #expect(report.promptCount == 1 && FileManager.default.fileExists(atPath: zip.path))
    }

    @Test func aSecondInstanceIsReadOnlyEverywhereAndTheFirstKeepsWorking() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let paths = try seeded(dir)
        let first = try StudioServices.make(paths: paths)
        let second = try StudioServices.make(paths: paths)

        #expect(first.isWritable)
        #expect(!second.isWritable)
        #expect(try await second.profiles.profiles().warnings.map(\.kind).contains(.storeReadOnly))
        #expect(try await second.prompts.prompts(in: .global).warnings.map(\.kind).contains(.storeReadOnly))
        #expect(try await second.prompts.trashedPrompts().warnings.map(\.kind).contains(.storeReadOnly))
        guard case .storageUnavailable? = await capturedError({ _ = try await second.prompts.createPrompt(PromptDraft(title: "X", body: "b"), in: .global) }) else {
            Issue.record("expected storageUnavailable")
            return
        }
        _ = try await first.prompts.createPrompt(PromptDraft(title: "Fine", body: "b"), in: .global)
        #expect(try await second.prompts.prompts(in: .global).prompts.map(\.title) == ["Fine"])
    }

    @Test func theLockIsReleasedWhenTheServicesAreDeallocated() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let paths = try seeded(dir)
        func openAndDrop() throws -> Bool {
            let services = try StudioServices.make(paths: paths, monitorConfig: fastMonitor)
            return services.isWritable
        }

        #expect(try openAndDrop())
        #expect(try openAndDrop())
        #expect(try openAndDrop())
    }

    @Test func aSubscribedServiceStillReleasesItsLockAfterTheSubscribersAreGone() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let paths = try seeded(dir)
        do {
            let services = try StudioServices.make(paths: paths, monitorConfig: fastMonitor)
            let profileEvents = EventCollector(services.profiles.changes())
            let promptEvents = EventCollector(services.prompts.changes())
            try await Task.sleep(for: .milliseconds(100))
            profileEvents.cancel(); promptEvents.cancel()
            try await Task.sleep(for: .milliseconds(100))
        }

        #expect(await waitUntil { (try? StudioServices.make(paths: paths).isWritable) == true })
    }

    @Test func failuresAreAlwaysStudioErrors() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let blocker = dir.path("blocker")
        try Data("x".utf8).write(to: blocker)
        let paths = StudioPaths(
            studioRoot: blocker.appendingPathComponent("Studio", isDirectory: true),
            launchersDirectory: dir.path("A"), instancesDirectory: dir.path("I"), defaultInstanceDirectory: dir.path("D"))

        let error = capturedError { _ = try StudioServices.make(paths: paths) }

        #expect(error != nil)
    }

    @Test func liveUsesTheStandardLayoutUnderTheGivenHome() async throws {
        let home = try TempDir(); defer { home.remove() }

        let services = try StudioServices.live(home: home.url)

        #expect(services.isWritable)
        #expect(FileManager.default.fileExists(atPath: home.path("Library", "Application Support", "Claude Studio", "studio.lock").path))
        // No profiles exist in an empty home; listing still works and is empty.
        #expect(try await services.profiles.profiles().profiles.isEmpty)
    }

    @Test func changeStreamsWorkThroughTheProtocols() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let services = try StudioServices.make(paths: try seeded(dir), detector: FakeDetector([]), monitorConfig: fastMonitor)
        let profileEvents = EventCollector(services.profiles.changes()); defer { profileEvents.cancel() }
        let promptEvents = EventCollector(services.prompts.changes()); defer { promptEvents.cancel() }

        _ = try await services.profiles.renameProfile(ProfileID(rawValue: "alpha"), to: "Work")
        _ = try await services.prompts.createPrompt(PromptDraft(title: "P", body: "b"), in: .global)

        #expect(await profileEvents.waitFor(.profilesChanged))
        #expect(await promptEvents.waitFor(.promptsChanged(.global)))
    }

    @Test func seedingRefusesAnyLocationOutsideTheTemporaryDirectory() throws {
        let realLooking = StudioPaths.standard(home: URL(fileURLWithPath: "/Users/nobody-\(UUID().uuidString)", isDirectory: true))

        guard case .permissionDenied? = capturedError({ try StudioServices.seedFixtureProfiles(in: realLooking, slugs: ["alpha"]) }) else {
            Issue.record("expected permissionDenied")
            return
        }
        #expect(!FileManager.default.fileExists(atPath: realLooking.launchersDirectory.path))
        #expect(!FileManager.default.fileExists(atPath: realLooking.instancesDirectory.path))
    }

    @Test func seedingRejectsUnusableSlugs() throws {
        let dir = try TempDir(); defer { dir.remove() }

        #expect(capturedError { try StudioServices.seedFixtureProfiles(in: dir.studioPaths, slugs: ["Bad Slug"]) } == .invalidName(reason: .forbiddenCharacters))
    }
}
