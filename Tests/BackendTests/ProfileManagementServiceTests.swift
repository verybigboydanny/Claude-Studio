import Foundation
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#endif

@Suite("ProfileManagementService")
struct ProfileManagementServiceTests {
    struct Harness {
        let dir: TempDir
        let clock: ManualClock
        let discovery: FakeDiscovery
        let detector: FakeDetector
        let storage: StudioStorage
        let service: ProfileManagementService

        init(profiles: [DiscoveredProfile], running: Set<ProfileID>? = []) throws {
            dir = try TempDir()
            clock = ManualClock()
            discovery = FakeDiscovery(DiscoveryResult(profiles: profiles, warnings: []))
            detector = FakeDetector(running)
            storage = try StudioStorage(paths: dir.studioPaths, clock: clock)
            service = ProfileManagementService(storage: storage, discovery: discovery, detector: detector, clock: clock)
        }

        /// A second service over the same store, as after an app restart.
        func restarted() throws -> ProfileManagementService {
            let storage = try StudioStorage(paths: dir.studioPaths, clock: clock)
            return ProfileManagementService(storage: storage, discovery: discovery, detector: detector, clock: clock)
        }
    }

    private let standard = [
        discovered("default", "Claude (default)", kind: .defaultInstance),
        discovered("alpha", "Claude Alpha"),
        discovered("beta", "Claude Beta"),
    ]

    private func id(_ raw: String) -> ProfileID { ProfileID(rawValue: raw) }

    // MARK: Listing

    @Test func firstRunListsInDiscoveryOrderAndPersists() async throws {
        let h = try Harness(profiles: standard); defer { h.dir.remove() }

        let snapshot = try await h.service.profiles()

        #expect(snapshot.profiles.map(\.id.rawValue) == ["default", "alpha", "beta"])
        #expect(snapshot.profiles.map(\.displayName) == ["Claude (default)", "Claude Alpha", "Claude Beta"])
        #expect(snapshot.profiles.allSatisfy { !$0.isAliased })
        #expect(snapshot.warnings.isEmpty)
        #expect(FileManager.default.fileExists(atPath: h.dir.studioPaths.profilesFile.path))
    }

    @Test func listingAgainWithoutChangesDoesNotWrite() async throws {
        let h = try Harness(profiles: standard); defer { h.dir.remove() }
        _ = try await h.service.profiles()
        let before = try Data(contentsOf: h.dir.studioPaths.profilesFile)

        _ = try await h.service.profiles()

        #expect(try Data(contentsOf: h.dir.studioPaths.profilesFile) == before)
    }

    @Test func detailsCarryRunningStateAndDiscoveredFacts() async throws {
        let when = Date(timeIntervalSince1970: 1_700_000_000)
        var alpha = discovered("alpha", "Claude Alpha")
        alpha = DiscoveredProfile(id: alpha.id, kind: .managed, nativeName: alpha.nativeName, launcherURL: alpha.launcherURL,
                                  dataDirectory: alpha.dataDirectory, fingerprint: alpha.fingerprint,
                                  lastModified: when, lastOpened: when, openCount: 7)
        let h = try Harness(profiles: [alpha, discovered("beta", "Claude Beta")], running: [id("alpha")])
        defer { h.dir.remove() }

        let profiles = try await h.service.profiles().profiles

        #expect(profiles[0].details.isRunning == true)
        #expect(profiles[1].details.isRunning == false)
        #expect(profiles[0].details.openCount == 7)
        #expect(profiles[0].details.lastOpened == when)
        #expect(profiles[0].details.location == alpha.dataDirectory)

        h.detector.set(nil)
        #expect(try await h.service.profiles().profiles.allSatisfy { $0.details.isRunning == nil })
    }

    @Test func renameBehaviorIsStudioAlias() async throws {
        let h = try Harness(profiles: standard); defer { h.dir.remove() }
        #expect(h.service.renameBehavior == .studioAlias)
    }

    // MARK: Rename

    @Test func renameSetsAnAliasAndKeepsTheNativeName() async throws {
        let h = try Harness(profiles: standard); defer { h.dir.remove() }

        let renamed = try await h.service.renameProfile(id("alpha"), to: "  Work  ")

        #expect(renamed.displayName == "Work")
        #expect(renamed.nativeName == "Claude Alpha")
        #expect(renamed.isAliased)
        // Survives a restart.
        let again = try await h.restarted().profiles().profiles.first { $0.id == id("alpha") }
        #expect(again?.displayName == "Work")
    }

    @Test func renameWithNilRevertsToTheNativeName() async throws {
        let h = try Harness(profiles: standard); defer { h.dir.remove() }
        _ = try await h.service.renameProfile(id("alpha"), to: "Work")

        let reverted = try await h.service.renameProfile(id("alpha"), to: nil)

        #expect(reverted.displayName == "Claude Alpha")
        #expect(!reverted.isAliased)
    }

    @Test func renamingToTheNativeNameClearsTheAlias() async throws {
        let h = try Harness(profiles: standard); defer { h.dir.remove() }
        _ = try await h.service.renameProfile(id("alpha"), to: "Work")

        let result = try await h.service.renameProfile(id("alpha"), to: "Claude Alpha")

        #expect(!result.isAliased)
        #expect(result.displayName == "Claude Alpha")
    }

    @Test func renamingToTheCurrentNameIsANoOpThatDoesNotWrite() async throws {
        let h = try Harness(profiles: standard); defer { h.dir.remove() }
        _ = try await h.service.renameProfile(id("alpha"), to: "Work")
        let before = try Data(contentsOf: h.dir.studioPaths.profilesFile)

        let result = try await h.service.renameProfile(id("alpha"), to: "Work")

        #expect(result.displayName == "Work")
        #expect(try Data(contentsOf: h.dir.studioPaths.profilesFile) == before)
    }

    @Test func caseOnlyChangeOfOwnNameIsAllowed() async throws {
        let h = try Harness(profiles: standard); defer { h.dir.remove() }
        _ = try await h.service.renameProfile(id("alpha"), to: "work")

        let result = try await h.service.renameProfile(id("alpha"), to: "Work")

        #expect(result.displayName == "Work")
    }

    @Test func conflictsWithAnotherProfilesAliasOrNativeNameAreRejected() async throws {
        let h = try Harness(profiles: standard); defer { h.dir.remove() }
        _ = try await h.service.renameProfile(id("alpha"), to: "Work")

        // Another profile's alias, compared case-insensitively.
        #expect(await capturedError { _ = try await h.service.renameProfile(id("beta"), to: "WORK") } == .nameConflict)
        // Another profile's native name.
        #expect(await capturedError { _ = try await h.service.renameProfile(id("beta"), to: "Claude (default)") } == .nameConflict)
        // Diacritic-insensitive.
        _ = try await h.service.renameProfile(id("beta"), to: "Café")
        #expect(await capturedError { _ = try await h.service.renameProfile(id("alpha"), to: "cafe") } == .nameConflict)
        // Nothing changed.
        #expect(try await h.service.profiles().profiles.map(\.displayName) == ["Claude (default)", "Work", "Café"])
    }

    @Test func clearingAnAliasThatWouldDuplicateAnotherProfileIsRejected() async throws {
        let h = try Harness(profiles: standard); defer { h.dir.remove() }
        _ = try await h.service.renameProfile(id("alpha"), to: "Work")
        // beta takes the name alpha used to show.
        _ = try await h.service.renameProfile(id("beta"), to: "Claude Alpha")

        // Reverting alpha would show "Claude Alpha" twice.
        #expect(await capturedError { _ = try await h.service.renameProfile(self.id("alpha"), to: nil) } == .nameConflict)
        #expect(try await h.service.profiles().profiles.map(\.displayName) == ["Claude (default)", "Work", "Claude Alpha"])
    }

    @Test func invalidNamesAreRejectedWithReasons() async throws {
        let h = try Harness(profiles: standard); defer { h.dir.remove() }

        #expect(await capturedError { _ = try await h.service.renameProfile(id("alpha"), to: "   ") } == .invalidName(reason: .empty))
        #expect(await capturedError { _ = try await h.service.renameProfile(id("alpha"), to: "a\nb") } == .invalidName(reason: .forbiddenCharacters))
        #expect(await capturedError { _ = try await h.service.renameProfile(id("alpha"), to: String(repeating: "x", count: 65)) } == .invalidName(reason: .tooLong(max: 64)))
    }

    @Test func renamingAnUnknownProfileIsNotFound() async throws {
        let h = try Harness(profiles: standard); defer { h.dir.remove() }

        #expect(await capturedError { _ = try await h.service.renameProfile(id("nope"), to: "X") } == .notFound)
    }

    // MARK: Order

    @Test func setProfileOrderPersistsAcrossRestarts() async throws {
        let h = try Harness(profiles: standard); defer { h.dir.remove() }

        try await h.service.setProfileOrder([id("beta"), id("default"), id("alpha")])

        #expect(try await h.service.profiles().profiles.map(\.id.rawValue) == ["beta", "default", "alpha"])
        #expect(try await h.restarted().profiles().profiles.map(\.id.rawValue) == ["beta", "default", "alpha"])
    }

    @Test func setProfileOrderRejectsMismatchedSets() async throws {
        let h = try Harness(profiles: standard); defer { h.dir.remove() }

        #expect(await capturedError { try await h.service.setProfileOrder([self.id("alpha"), self.id("beta")]) } == .orderMismatch)
        #expect(await capturedError { try await h.service.setProfileOrder([self.id("alpha"), self.id("beta"), self.id("default"), self.id("extra")]) } == .orderMismatch)
        #expect(await capturedError { try await h.service.setProfileOrder([self.id("alpha"), self.id("alpha"), self.id("beta")]) } == .orderMismatch)
        #expect(try await h.service.profiles().profiles.map(\.id.rawValue) == ["default", "alpha", "beta"])
    }

    @Test func newProfilesAreAppendedAfterTheSavedOrder() async throws {
        let h = try Harness(profiles: standard); defer { h.dir.remove() }
        try await h.service.setProfileOrder([id("beta"), id("alpha"), id("default")])

        h.discovery.set(standard + [discovered("gamma", "Claude Gamma")])

        #expect(try await h.service.profiles().profiles.map(\.id.rawValue) == ["beta", "alpha", "default", "gamma"])
    }

    // MARK: Missing profiles

    @Test func aMissingProfileIsHiddenButKeepsAliasAndPositionWhenItReturns() async throws {
        let h = try Harness(profiles: standard); defer { h.dir.remove() }
        _ = try await h.service.renameProfile(id("beta"), to: "Mine")
        try await h.service.setProfileOrder([id("beta"), id("default"), id("alpha")])

        h.discovery.set([standard[0], standard[1]])
        #expect(try await h.service.profiles().profiles.map(\.id.rawValue) == ["default", "alpha"])

        h.clock.advance(5 * 86_400)
        h.discovery.set(standard)
        let back = try await h.service.profiles().profiles
        #expect(back.map(\.id.rawValue) == ["beta", "default", "alpha"])
        #expect(back[0].displayName == "Mine")
    }

    @Test func aProfileMissingForMoreThanThirtyDaysIsForgottenButItsNameIsRemembered() async throws {
        let h = try Harness(profiles: standard); defer { h.dir.remove() }
        _ = try await h.service.renameProfile(id("beta"), to: "Mine")

        h.discovery.set([standard[0], standard[1]])
        _ = try await h.service.profiles()
        h.clock.advance(31 * 86_400)
        _ = try await h.service.profiles()

        h.discovery.set(standard)
        let back = try await h.service.profiles().profiles.first { $0.id == id("beta") }
        #expect(back?.isAliased == false)
        #expect(try await h.service.lastKnownName(for: id("beta")) == "Claude Beta")
        #expect(try await h.service.lastKnownName(for: id("nope")) == nil)
    }

    @Test func lastKnownNameCoversMissingAndPrunedProfiles() async throws {
        let h = try Harness(profiles: standard); defer { h.dir.remove() }
        _ = try await h.service.renameProfile(id("beta"), to: "Mine")
        h.discovery.set([standard[0], standard[1]])
        _ = try await h.service.profiles()

        #expect(try await h.service.lastKnownName(for: id("beta")) == "Mine")

        h.clock.advance(31 * 86_400)
        _ = try await h.service.profiles()
        #expect(try await h.service.lastKnownName(for: id("beta")) == "Mine")
        #expect(try await h.service.existingProfileIDs() == [.defaultInstance, id("alpha")])
    }

    @Test func aChangedFingerprintRaisesARecycledWarningOnce() async throws {
        let h = try Harness(profiles: [discovered("alpha", "Claude Alpha", fingerprint: "old")]); defer { h.dir.remove() }
        _ = try await h.service.profiles()
        _ = try await h.service.renameProfile(id("alpha"), to: "Mine")

        h.discovery.set([discovered("alpha", "Claude Alpha", fingerprint: "new")])
        let first = try await h.service.profiles()
        let second = try await h.service.profiles()

        #expect(first.warnings.map(\.kind) == [.profileRecycled])
        #expect(first.profiles[0].displayName == "Mine")
        #expect(second.warnings.isEmpty)
    }

    @Test func discoveryWarningsArePassedThrough() async throws {
        let h = try Harness(profiles: standard); defer { h.dir.remove() }
        let warning = StoreWarning(kind: .orphanDataDirectory, subject: id("ghost"), detail: "ghost")
        h.discovery.set(standard, warnings: [warning])

        #expect(try await h.service.profiles().warnings == [warning])
    }

    // MARK: Failure handling

    @Test func aCorruptStoreIsRecoveredWithWarningsAndProfilesStillListed() async throws {
        let h = try Harness(profiles: standard); defer { h.dir.remove() }
        _ = try await h.service.profiles()
        try Data("{broken".utf8).write(to: h.dir.studioPaths.profilesFile)

        let snapshot = try await h.service.profiles()

        #expect(snapshot.profiles.map(\.id.rawValue) == ["default", "alpha", "beta"])
        #expect(snapshot.warnings.map(\.kind).contains(.recoveredFromInterruptedOperation))
        #expect(snapshot.warnings.map(\.kind).contains(.orderReset))
        #expect(fileNames(in: h.dir.studioPaths.quarantineDirectory).count == 1)
    }

    @Test func aStoreFromANewerVersionThrowsAndIsLeftAlone() async throws {
        let h = try Harness(profiles: standard); defer { h.dir.remove() }
        try FileManager.default.createDirectory(at: h.dir.studioPaths.studioRoot, withIntermediateDirectories: true)
        let future = Data("""
        {"schemaVersion":42,"revision":1,"updatedAt":"2026-01-01T00:00:00Z","payload":{}}
        """.utf8)
        try future.write(to: h.dir.studioPaths.profilesFile)

        #expect(await capturedError { _ = try await h.service.profiles() } == .schemaTooNew(found: 42, supported: 1))
        #expect(try Data(contentsOf: h.dir.studioPaths.profilesFile) == future)
    }

    @Test func aSecondInstanceIsReadOnlyAndSaysSo() async throws {
        let h = try Harness(profiles: standard); defer { h.dir.remove() }
        _ = try await h.service.renameProfile(id("alpha"), to: "Work")
        let before = try Data(contentsOf: h.dir.studioPaths.profilesFile)

        // The first storage still holds the lock, so this one cannot write.
        let secondStorage = try StudioStorage(paths: h.dir.studioPaths, clock: h.clock)
        #expect(!secondStorage.isWritable)
        let second = ProfileManagementService(storage: secondStorage, discovery: h.discovery, detector: h.detector, clock: h.clock)

        let snapshot = try await second.profiles()
        #expect(snapshot.warnings.map(\.kind).contains(.storeReadOnly))
        #expect(snapshot.profiles.first { $0.id == self.id("alpha") }?.displayName == "Work")

        let renameError = await capturedError { _ = try await second.renameProfile(self.id("beta"), to: "X") }
        guard case .storageUnavailable = renameError else {
            Issue.record("expected storageUnavailable, got \(String(describing: renameError))")
            return
        }
        let orderError = await capturedError { try await second.setProfileOrder([self.id("beta"), self.id("alpha"), self.id("default")]) }
        guard case .storageUnavailable = orderError else {
            Issue.record("expected storageUnavailable, got \(String(describing: orderError))")
            return
        }
        #expect(try Data(contentsOf: h.dir.studioPaths.profilesFile) == before)
    }

    @Test func discoveryFailureIsReportedAsAStudioError() async throws {
        struct Failing: ProfileDiscovering {
            func discover() throws -> DiscoveryResult { throw CocoaError(.fileReadNoPermission) }
        }
        let dir = try TempDir(); defer { dir.remove() }
        let storage = try StudioStorage(paths: dir.studioPaths)
        let service = ProfileManagementService(storage: storage, discovery: Failing(), detector: FakeDetector())

        let error = await capturedError { _ = try await service.profiles() }

        guard case .permissionDenied = error else {
            Issue.record("expected permissionDenied, got \(String(describing: error))")
            return
        }
    }

    // MARK: Studio never writes into Claude data

    @Test func studioOnlyEverWritesInsideItsOwnStore() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let fixture = ClaudeProfilesFixture(dir)
        try fixture.addDefaultInstance()
        try fixture.addProfile(slug: "alpha", displayName: "Alpha", activity: ["2026-03-01 09:30"])
        try fixture.addProfile(slug: "beta", displayName: "Beta")
        func snapshotOfClaudeData() -> [String: Date] {
            var result: [String: Date] = [:]
            for root in [fixture.paths.launchersDirectory, fixture.paths.instancesDirectory, fixture.paths.defaultInstanceDirectory] {
                guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
                for case let url as URL in enumerator {
                    result[url.path] = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                }
            }
            return result
        }
        let before = snapshotOfClaudeData()
        let storage = try StudioStorage(paths: dir.studioPaths)
        let service = ProfileManagementService(storage: storage, discovery: fixture.discovery(), detector: FakeDetector())

        _ = try await service.profiles()
        _ = try await service.renameProfile(ProfileID(rawValue: "alpha"), to: "Work")
        try await service.setProfileOrder([ProfileID(rawValue: "beta"), .defaultInstance, ProfileID(rawValue: "alpha")])

        #expect(snapshotOfClaudeData() == before)
        #expect(FileManager.default.fileExists(atPath: dir.studioPaths.profilesFile.path))
    }
}
