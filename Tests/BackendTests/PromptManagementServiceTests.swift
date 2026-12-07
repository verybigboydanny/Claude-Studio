import Foundation
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#endif

final class FakeProfileDirectory: ProfileDirectory, @unchecked Sendable {
    private let lock = NSLock()
    private var snapshot: ProfileDirectorySnapshot
    private let broadcaster = ChangeBroadcaster()

    init(existing: [String], names: [String: String] = [:]) {
        var all = names
        for slug in existing where all[slug] == nil { all[slug] = "Name of \(slug)" }
        snapshot = ProfileDirectorySnapshot(
            existing: Set(existing.map { ProfileID(rawValue: $0) }),
            lastKnownNames: Dictionary(uniqueKeysWithValues: all.map { (ProfileID(rawValue: $0.key), $0.value) }),
            missingSince: [:])
    }

    func remove(_ slug: String, missingSince: Date) {
        lock.lock(); defer { lock.unlock() }
        snapshot.existing.remove(ProfileID(rawValue: slug))
        snapshot.missingSince[ProfileID(rawValue: slug)] = missingSince
        broadcaster.send(.profilesChanged)
    }

    func add(_ slug: String) {
        lock.lock(); defer { lock.unlock() }
        snapshot.existing.insert(ProfileID(rawValue: slug))
        snapshot.missingSince.removeValue(forKey: ProfileID(rawValue: slug))
        broadcaster.send(.profilesChanged)
    }

    func changes() -> AsyncStream<StoreChange> { broadcaster.stream() }
    var subscriberCount: Int { broadcaster.subscriberCount }

    func directorySnapshot() async throws -> ProfileDirectorySnapshot {
        lock.withLock { snapshot }
    }
}

@Suite("PromptManagementService")
struct PromptManagementServiceTests {
    struct Harness {
        let dir: TempDir
        let clock: ManualClock
        let directory: FakeProfileDirectory
        let storage: StudioStorage
        let service: PromptManagementService

        init() throws {
            dir = try TempDir()
            clock = ManualClock()
            directory = FakeProfileDirectory(existing: ["alpha", "beta"], names: ["alpha": "Work", "beta": "Home"])
            storage = try StudioStorage(paths: dir.studioPaths, clock: clock)
            service = PromptManagementService(storage: storage, profiles: directory, clock: clock)
        }

        func restarted() throws -> PromptManagementService {
            PromptManagementService(storage: try StudioStorage(paths: dir.studioPaths, clock: clock), profiles: directory, clock: clock)
        }

        @discardableResult
        func make(_ title: String, in scope: PromptScope = .global, category: String? = nil, body: String = "body") async throws -> Prompt {
            clock.advance(1)
            return try await service.createPrompt(PromptDraft(title: title, category: category, body: body), in: scope)
        }

        func titles(_ scope: PromptScope = .global) async throws -> [String] {
            try await service.prompts(in: scope).prompts.map(\.title)
        }
    }

    private let alpha = PromptScope.profile(ProfileID(rawValue: "alpha"))
    private let beta = PromptScope.profile(ProfileID(rawValue: "beta"))

    // MARK: Create and read

    @Test func createsPromptsInOrderAndPersists() async throws {
        let h = try Harness(); defer { h.dir.remove() }

        let first = try await h.make("One")
        try await h.make("Two")

        #expect(first.scope == .global)
        #expect(first.title == "One")
        #expect(first.createdAt == first.modifiedAt)
        #expect(try await h.titles() == ["One", "Two"])
        #expect(try await h.restarted().prompts(in: .global).prompts.map(\.title) == ["One", "Two"])
    }

    @Test func scopesAreIndependent() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        try await h.make("G")
        try await h.make("A", in: alpha)

        #expect(try await h.titles() == ["G"])
        #expect(try await h.titles(alpha) == ["A"])
        #expect(try await h.titles(beta) == [])
    }

    @Test func createValidatesTextAndScope() async throws {
        let h = try Harness(); defer { h.dir.remove() }

        #expect(await capturedError { _ = try await h.service.createPrompt(PromptDraft(title: " ", body: "x"), in: .global) } == .invalidPrompt(reason: .emptyTitle))
        #expect(await capturedError { _ = try await h.service.createPrompt(PromptDraft(title: "T", body: "x"), in: .profile(ProfileID(rawValue: "ghost"))) } == .notFound)
        #expect(try await h.titles() == [])
    }

    @Test func readingAMissingProfileScopeIsNotFound() async throws {
        let h = try Harness(); defer { h.dir.remove() }

        #expect(await capturedError { _ = try await h.service.prompts(in: .profile(ProfileID(rawValue: "ghost"))) } == .notFound)
    }

    @Test func textIsNormalisedOnCreate() async throws {
        let h = try Harness(); defer { h.dir.remove() }

        let prompt = try await h.service.createPrompt(PromptDraft(title: "  T  ", summary: " s ", category: "  Cat ", body: "a\r\nb"), in: .global)

        #expect(prompt.title == "T")
        #expect(prompt.summary == "s")
        #expect(prompt.category == "Cat")
        #expect(prompt.body == "a\nb")
    }

    // MARK: Update

    @Test func updateReplacesTheDraftAndChangesTheRevision() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        let created = try await h.make("Old")
        h.clock.advance(60)

        let updated = try await h.service.updatePrompt(created.id, with: PromptDraft(title: "New", body: "new body"), expecting: created.revision)

        #expect(updated.title == "New")
        #expect(updated.revision != created.revision)
        #expect(updated.createdAt == created.createdAt)
        #expect(updated.modifiedAt > created.modifiedAt)
    }

    @Test func staleRevisionIsAConflictCarryingTheCurrentPrompt() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        let created = try await h.make("V1")
        let second = try await h.service.updatePrompt(created.id, with: PromptDraft(title: "V2", body: "b"), expecting: created.revision)

        let error = await capturedError { _ = try await h.service.updatePrompt(created.id, with: PromptDraft(title: "V3", body: "b"), expecting: created.revision) }

        #expect(error == .conflict(currentPrompt: second))
        #expect(try await h.titles() == ["V2"])
    }

    @Test func unchangedUpdateSucceedsKeepsTheRevisionAndDoesNotWrite() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        let created = try await h.service.createPrompt(PromptDraft(title: "T", summary: "s", category: "C", body: "b"), in: .global)
        let before = try Data(contentsOf: h.dir.studioPaths.promptsFile)
        h.clock.advance(60)

        let same = try await h.service.updatePrompt(created.id, with: PromptDraft(title: " T ", summary: "s", category: "C", body: "b"), expecting: created.revision)

        #expect(same == created)
        #expect(try Data(contentsOf: h.dir.studioPaths.promptsFile) == before)
    }

    @Test func updatingAnUnknownPromptIsNotFound() async throws {
        let h = try Harness(); defer { h.dir.remove() }

        #expect(await capturedError { _ = try await h.service.updatePrompt(PromptID(rawValue: "nope"), with: PromptDraft(title: "T", body: "b"), expecting: Revision(rawValue: "x")) } == .notFound)
    }

    @Test func revisionDependsOnContentAndScopeNotTime() async throws {
        let a = StoredPrompt(id: "1", scopeKey: "global", title: "T", summary: "", category: nil, body: "b",
                             createdAt: Date(timeIntervalSince1970: 1), modifiedAt: Date(timeIntervalSince1970: 1))
        var later = a
        later.modifiedAt = Date(timeIntervalSince1970: 999)
        var otherScope = a
        otherScope.scopeKey = "profile:alpha"
        var otherBody = a
        otherBody.body = "c"
        var noCategory = a
        noCategory.category = nil
        var emptyCategory = a
        emptyCategory.category = ""

        #expect(a.asPrompt.revision == later.asPrompt.revision)
        #expect(a.asPrompt.revision != otherScope.asPrompt.revision)
        #expect(a.asPrompt.revision != otherBody.asPrompt.revision)
        #expect(noCategory.asPrompt.revision != emptyCategory.asPrompt.revision)
        #expect(a.asPrompt.revision.rawValue.count == 64)
    }

    // MARK: Move

    @Test func movePreservesIdentityAppendsAndKeepsCategory() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        let moving = try await h.make("Mover", category: "Writing")
        try await h.make("Resident", in: alpha)
        try await h.make("Other")

        let moved = try await h.service.movePrompt(moving.id, to: alpha, expecting: moving.revision)

        #expect(moved.id == moving.id)
        #expect(moved.createdAt == moving.createdAt)
        #expect(moved.scope == alpha)
        #expect(moved.category == "Writing")
        #expect(moved.revision != moving.revision)
        #expect(try await h.titles(alpha) == ["Resident", "Mover"])
        #expect(try await h.titles() == ["Other"])
    }

    @Test func movingToTheSameScopeIsUnchanged() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        let prompt = try await h.make("P")

        let result = try await h.service.movePrompt(prompt.id, to: .global, expecting: prompt.revision)

        #expect(result == prompt)
    }

    @Test func moveRejectsStaleRevisionAndMissingTarget() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        let prompt = try await h.make("P")

        #expect(await capturedError { _ = try await h.service.movePrompt(prompt.id, to: .profile(ProfileID(rawValue: "ghost")), expecting: prompt.revision) } == .notFound)
        let error = await capturedError { _ = try await h.service.movePrompt(prompt.id, to: self.alpha, expecting: Revision(rawValue: "stale")) }
        guard case .conflict = error else {
            Issue.record("expected conflict, got \(String(describing: error))")
            return
        }
        #expect(try await h.titles() == ["P"])
    }

    // MARK: Order

    @Test func setPromptOrderReordersAndPersists() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        let one = try await h.make("1"), two = try await h.make("2"), three = try await h.make("3")

        try await h.service.setPromptOrder([three.id, one.id, two.id], in: .global)

        #expect(try await h.titles() == ["3", "1", "2"])
        #expect(try await h.restarted().prompts(in: .global).prompts.map(\.title) == ["3", "1", "2"])
    }

    @Test func setPromptOrderRejectsMismatchedSets() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        let one = try await h.make("1"), two = try await h.make("2")
        let other = try await h.make("A", in: alpha)

        #expect(await capturedError { try await h.service.setPromptOrder([one.id], in: .global) } == .orderMismatch)
        #expect(await capturedError { try await h.service.setPromptOrder([one.id, two.id, other.id], in: .global) } == .orderMismatch)
        #expect(await capturedError { try await h.service.setPromptOrder([one.id, one.id], in: .global) } == .orderMismatch)
        #expect(try await h.titles() == ["1", "2"])
    }

    // MARK: Categories

    @Test func categoriesAreDerivedWithFirstSeenSpellingAndSorted() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        try await h.make("a", category: "writing")
        try await h.make("b", category: "Writing")
        try await h.make("c", category: "Coding")
        try await h.make("d", category: "Écrire")
        try await h.make("e")

        let snapshot = try await h.service.prompts(in: .global)

        #expect(snapshot.categories == ["Coding", "Écrire", "writing"])
    }

    @Test func renameCategoryChangesAllMatchingPromptsIncludingTrashed() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        try await h.make("a", category: "Writing")
        let b = try await h.make("b", category: "writing")
        try await h.make("c", category: "Coding")
        try await h.make("a-other-scope", in: alpha, category: "Writing")
        _ = try await h.service.deletePrompt(b.id)

        let count = try await h.service.renameCategory("WRITING", to: "Prose", in: .global)

        #expect(count == 2)
        #expect(try await h.service.prompts(in: .global).categories == ["Coding", "Prose"])
        #expect(try await h.service.trashedPrompts().items.first?.prompt.category == "Prose")
        #expect(try await h.service.prompts(in: alpha).categories == ["Writing"])
    }

    @Test func renameCategoryToNilUncategorisesAndZeroMatchesIsNotAnError() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        try await h.make("a", category: "Writing")

        #expect(try await h.service.renameCategory("Nothing", to: "X", in: .global) == 0)
        #expect(try await h.service.renameCategory("Writing", to: nil, in: .global) == 1)
        #expect(try await h.service.prompts(in: .global).prompts.first?.category == nil)
    }

    @Test func renamingIntoAnExistingCategoryAdoptsItsSpelling() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        try await h.make("a", category: "Coding")
        try await h.make("b", category: "Drafts")

        _ = try await h.service.renameCategory("Drafts", to: "coding", in: .global)

        #expect(try await h.service.prompts(in: .global).categories == ["Coding"])
    }

    @Test func caseOnlyRenameOfACategoryIsApplied() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        try await h.make("a", category: "writing")

        let count = try await h.service.renameCategory("writing", to: "Writing", in: .global)

        #expect(count == 1)
        #expect(try await h.service.prompts(in: .global).categories == ["Writing"])
    }

    @Test func renameCategoryValidatesTheNewName() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        try await h.make("a", category: "Writing")

        #expect(await capturedError { _ = try await h.service.renameCategory("Writing", to: "a\nb", in: .global) } == .invalidPrompt(reason: .forbiddenCharacters(field: .category)))
        #expect(try await h.service.renameCategory("Writing", to: "   ", in: .global) == 1) // blank becomes uncategorised
    }

    // MARK: Trash

    @Test func deleteMovesToTrashAndRestoreReturnsToTheOriginalPosition() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        let one = try await h.make("1"), two = try await h.make("2")
        try await h.make("3")

        let trashed = try await h.service.deletePrompt(two.id)
        #expect(trashed.prompt.id == two.id)
        #expect(try await h.titles() == ["1", "3"])
        #expect(try await h.service.trashedPrompts().items.map(\.prompt.title) == ["2"])

        let restored = try await h.service.restorePrompt(two.id, to: nil)
        #expect(restored.id == two.id)
        #expect(try await h.titles() == ["1", "2", "3"])
        #expect(try await h.service.trashedPrompts().items.isEmpty)
        _ = one
    }

    @Test func restoreClampsTheOriginalPositionToTheEndOfTheList() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        try await h.make("1")
        try await h.make("2")
        let last = try await h.make("3")
        _ = try await h.service.deletePrompt(last.id)
        let remaining = try await h.service.prompts(in: .global).prompts
        _ = try await h.service.deletePrompt(remaining[1].id)
        _ = try await h.service.deletePrompt(remaining[0].id)

        _ = try await h.service.restorePrompt(last.id, to: nil)

        #expect(try await h.titles() == ["3"])
    }

    @Test func trashKeepsTheProfileNameAndRestoresToADifferentScopeOnRequest() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        let prompt = try await h.make("P", in: alpha)

        let trashed = try await h.service.deletePrompt(prompt.id)
        #expect(trashed.originalProfileName == "Work")

        let restored = try await h.service.restorePrompt(prompt.id, to: .global)
        #expect(restored.scope == .global)
        #expect(try await h.titles() == ["P"])
        #expect(try await h.titles(alpha) == [])
    }

    @Test func trashListIsNewestFirst() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        let a = try await h.make("A"), b = try await h.make("B")
        _ = try await h.service.deletePrompt(a.id)
        h.clock.advance(100)
        _ = try await h.service.deletePrompt(b.id)

        #expect(try await h.service.trashedPrompts().items.map(\.prompt.title) == ["B", "A"])
    }

    @Test func deletingTwiceOrRestoringAnUnknownPromptIsNotFound() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        let prompt = try await h.make("P")
        _ = try await h.service.deletePrompt(prompt.id)

        #expect(await capturedError { _ = try await h.service.deletePrompt(prompt.id) } == .notFound)
        #expect(await capturedError { _ = try await h.service.restorePrompt(PromptID(rawValue: "nope"), to: nil) } == .notFound)
        #expect(await capturedError { _ = try await h.service.restorePrompt(prompt.id, to: .profile(ProfileID(rawValue: "ghost"))) } == .notFound)
    }

    @Test func trashSurvivesARestart() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        let prompt = try await h.make("P")
        _ = try await h.service.deletePrompt(prompt.id)

        #expect(try await h.restarted().trashedPrompts().items.map(\.prompt.title) == ["P"])
    }

    // MARK: Removed profiles

    @Test func promptsOfARemovedProfileAppearInTheTrashListAndComeBackWithTheProfile() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        try await h.make("Keep", in: alpha)
        let when = h.clock.now().addingTimeInterval(500)

        h.directory.remove("alpha", missingSince: when)

        #expect(await capturedError { _ = try await h.service.prompts(in: self.alpha) } == .notFound)
        let items = try await h.service.trashedPrompts().items
        #expect(items.map(\.prompt.title) == ["Keep"])
        #expect(items.first?.deletedAt == when)
        #expect(items.first?.originalProfileName == "Work")

        h.directory.add("alpha")
        #expect(try await h.titles(alpha) == ["Keep"])
        #expect(try await h.service.trashedPrompts().items.isEmpty)
    }

    @Test func anOrphanedPromptCanBeRescuedIntoAnotherScopeButNotRestoredToItsOwn() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        let prompt = try await h.make("Orphan", in: alpha)
        h.directory.remove("alpha", missingSince: h.clock.now())

        #expect(await capturedError { _ = try await h.service.restorePrompt(prompt.id, to: nil) } == .originalScopeUnavailable)
        let rescued = try await h.service.restorePrompt(prompt.id, to: .global)

        #expect(rescued.scope == .global)
        #expect(try await h.titles() == ["Orphan"])
        #expect(try await h.service.trashedPrompts().items.isEmpty)
    }

    @Test func aTrashedPromptWhoseProfileIsGoneNeedsAnotherScope() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        let prompt = try await h.make("P", in: alpha)
        _ = try await h.service.deletePrompt(prompt.id)
        h.directory.remove("alpha", missingSince: h.clock.now())

        #expect(await capturedError { _ = try await h.service.restorePrompt(prompt.id, to: nil) } == .originalScopeUnavailable)
        #expect(try await h.service.restorePrompt(prompt.id, to: self.beta).scope == beta)
    }

    @Test func orphanedPromptsCannotBeEditedOrDeletedThroughTheNormalFlow() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        let prompt = try await h.make("P", in: alpha)
        h.directory.remove("alpha", missingSince: h.clock.now())

        #expect(await capturedError { _ = try await h.service.updatePrompt(prompt.id, with: PromptDraft(title: "X", body: "b"), expecting: prompt.revision) } == .notFound)
        #expect(await capturedError { _ = try await h.service.deletePrompt(prompt.id) } == .notFound)
    }

    // MARK: Purge

    @Test func purgeIsPermanentAndTakesASafetySnapshotFirst() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        let keep = try await h.make("Keep")
        let gone = try await h.make("Gone")
        _ = try await h.service.deletePrompt(gone.id)

        try await h.service.purgePrompts([gone.id])

        #expect(try await h.service.trashedPrompts().items.isEmpty)
        #expect(try await h.titles() == ["Keep"])
        let snapshots = h.storage.backup.snapshots()
        #expect(snapshots.map(\.reason) == ["pre-purge"])
        // The snapshot still holds the purged prompt.
        let saved = try String(contentsOf: snapshots[0].url.appendingPathComponent("prompts.json"), encoding: .utf8)
        #expect(saved.contains("Gone"))
        _ = keep
    }

    @Test func purgeIsAllOrNothingAndTakesNoSnapshotOnABadRequest() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        let live = try await h.make("Live")
        let trashed = try await h.make("Trashed")
        _ = try await h.service.deletePrompt(trashed.id)

        #expect(await capturedError { try await h.service.purgePrompts([trashed.id, live.id]) } == .notFound)
        #expect(await capturedError { try await h.service.purgePrompts([PromptID(rawValue: "nope")]) } == .notFound)

        #expect(try await h.service.trashedPrompts().items.count == 1)
        #expect(try await h.titles() == ["Live"])
        #expect(h.storage.backup.snapshots().isEmpty)
        try await h.service.purgePrompts([]) // no-op
    }

    @Test func orphanedPromptsCanBePurged() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        let prompt = try await h.make("Orphan", in: alpha)
        h.directory.remove("alpha", missingSince: h.clock.now())

        try await h.service.purgePrompts([prompt.id])

        #expect(try await h.service.trashedPrompts().items.isEmpty)
    }

    @Test func failedSafetySnapshotAbortsThePurge() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        let prompt = try await h.make("P")
        _ = try await h.service.deletePrompt(prompt.id)
        let backups = h.dir.studioPaths.backupsDirectory
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: backups.path)

        let error = await capturedError { try await h.service.purgePrompts([prompt.id]) }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: backups.path)

        guard case .backupFailed = error else {
            Issue.record("expected backupFailed, got \(String(describing: error))")
            return
        }
        #expect(try await h.service.trashedPrompts().items.count == 1)
    }

    // MARK: Store behaviour

    @Test func aReadOnlySecondInstanceReadsButCannotWrite() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        try await h.make("P")
        let second = PromptManagementService(storage: try StudioStorage(paths: h.dir.studioPaths, clock: h.clock), profiles: h.directory, clock: h.clock)

        let snapshot = try await second.prompts(in: .global)
        #expect(snapshot.prompts.map(\.title) == ["P"])
        #expect(snapshot.warnings.map(\.kind).contains(.storeReadOnly))
        let error = await capturedError { _ = try await second.createPrompt(PromptDraft(title: "X", body: "b"), in: .global) }
        guard case .storageUnavailable = error else {
            Issue.record("expected storageUnavailable, got \(String(describing: error))")
            return
        }
    }

    @Test func aCorruptPromptStoreIsQuarantinedAndReportedNotSilentlyLost() async throws {
        let h = try Harness(); defer { h.dir.remove() }
        try await h.make("P")
        try Data("{broken".utf8).write(to: h.dir.studioPaths.promptsFile)

        let snapshot = try await h.service.prompts(in: .global)

        #expect(snapshot.prompts.isEmpty)
        #expect(snapshot.warnings.map(\.kind).contains(.recoveredFromInterruptedOperation))
        #expect(fileNames(in: h.dir.studioPaths.quarantineDirectory).count == 1)
    }

    @Test func concurrentCreatesAreSerialisedWithoutLoss() async throws {
        let h = try Harness(); defer { h.dir.remove() }

        await withTaskGroup(of: Void.self) { group in
            for index in 0..<25 {
                group.addTask { _ = try? await h.service.createPrompt(PromptDraft(title: "P\(index)", body: "b"), in: .global) }
            }
        }

        let titles = try await h.titles()
        #expect(titles.count == 25)
        #expect(Set(titles).count == 25)
    }

    @Test func studioNeverWritesOutsideItsOwnStoreWhenManagingPrompts() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let fixture = ClaudeProfilesFixture(dir)
        try fixture.addDefaultInstance()
        try fixture.addProfile(slug: "alpha", displayName: "Alpha", activity: ["2026-03-01 09:30"])
        func listing() -> [String: Date] {
            var result: [String: Date] = [:]
            for root in [fixture.paths.launchersDirectory, fixture.paths.instancesDirectory, fixture.paths.defaultInstanceDirectory] {
                guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
                for case let url as URL in enumerator {
                    result[url.path] = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                }
            }
            return result
        }
        let before = listing()
        let storage = try StudioStorage(paths: dir.studioPaths)
        let profiles = ProfileManagementService(storage: storage, discovery: fixture.discovery(), detector: FakeDetector())
        let service = PromptManagementService(storage: storage, profiles: profiles)

        let global = try await service.createPrompt(PromptDraft(title: "G", body: "b"), in: .global)
        let scoped = try await service.createPrompt(PromptDraft(title: "A", body: "b"), in: .profile(ProfileID(rawValue: "alpha")))
        _ = try await service.movePrompt(global.id, to: .profile(ProfileID(rawValue: "alpha")), expecting: global.revision)
        _ = try await service.deletePrompt(scoped.id)
        try await service.purgePrompts([scoped.id])

        #expect(listing() == before)
        #expect(FileManager.default.fileExists(atPath: dir.studioPaths.promptsFile.path))
    }
}
