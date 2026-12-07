import Foundation
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#elseif canImport(ClaudeStudio)
@testable import ClaudeStudio
#endif

@MainActor
@Suite("ProfilesModel")
struct ProfilesModelTests {
    private let design = ProfileID(rawValue: "design")
    private let research = ProfileID(rawValue: "research")
    private let writing = ProfileID(rawValue: "writing")
    private let defaultID = ProfileID(rawValue: "default")

    private func makeLoaded(
        warnings: [StoreWarning] = []
    ) async -> (ProfilesModel, MockProfileStore) {
        let store = MockProfileStore(warnings: warnings)
        let model = ProfilesModel(store: store)
        await model.load()
        return (model, store)
    }

    private func waitUntil(timeout: Duration = .seconds(2), _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now > deadline { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    // MARK: Loading

    @Test func loadPublishesProfilesInOrder() async {
        let (model, store) = await makeLoaded()
        #expect(model.profiles.map(\.id) == [defaultID, design, research, writing])
        #expect(model.warnings.isEmpty)
        #expect(store.calls.profiles == 1)
    }

    @Test func loadFailureShowsTheFailedState() async {
        let store = MockProfileStore()
        store.failProfiles(with: .storageUnavailable(underlying: "gone"))
        let model = ProfilesModel(store: store)
        await model.load()
        #expect(model.state.error == .storageUnavailable(underlying: "gone"))
        #expect(model.profiles.isEmpty)
    }

    @Test func startLoadsOnceEvenWhenEveryWindowCallsIt() async {
        let store = MockProfileStore()
        let model = ProfilesModel(store: store)
        model.start()
        model.start()
        model.start()
        let loaded = await waitUntil { model.state.value != nil }
        #expect(loaded)
        #expect(store.calls.profiles == 1)
        model.stop()
    }

    @Test func anExternalChangeTriggersARefresh() async {
        let store = MockProfileStore()
        let model = ProfilesModel(store: store)
        model.start()
        _ = await waitUntil { model.state.value != nil }

        store.replaceProfiles(ProfileFixtures.profiles + [ProfileFixtures.managed("new", native: "Claude New")])
        store.emit(.profilesChanged)

        #expect(await waitUntil { model.profiles.count == 5 })
        model.stop()
    }

    @Test func aFailedBackgroundRefreshKeepsTheDataAndStaysQuiet() async {
        let (model, store) = await makeLoaded()
        store.failProfiles(with: .storageUnavailable(underlying: "x"))
        await model.refresh()
        #expect(model.profiles.count == 4)
        #expect(model.presentedError == nil)
    }

    @Test func aFailedUserRequestedRefreshKeepsTheDataAndTellsTheUser() async {
        let (model, store) = await makeLoaded()
        store.failProfiles(with: .storageUnavailable(underlying: "x"))
        await model.refresh(userInitiated: true)
        #expect(model.profiles.count == 4)
        #expect(model.presentedError != nil)
    }

    @Test func simultaneousRefreshesAreCoalesced() async {
        let (model, store) = await makeLoaded()
        store.setLatency(.milliseconds(60))
        async let first: Void = model.refresh()
        async let second: Void = model.refresh()
        async let third: Void = model.refresh()
        _ = await (first, second, third)
        // The first runs; the other two collapse into exactly one follow-up.
        #expect(store.calls.profiles == 1 + 2)
    }

    // MARK: Rename

    @Test func renameReplacesTheProfileInPlaceAndKeepsTheOrder() async {
        let (model, _) = await makeLoaded()
        let ok = await model.rename(research, to: "Deep Work")
        #expect(ok)
        #expect(model.profiles.map(\.id) == [defaultID, design, research, writing])
        let renamed = model.profile(for: research)
        #expect(renamed?.displayName == "Deep Work")
        #expect(renamed?.isAliased == true)
        #expect(renamed?.nativeName == "Claude Research")
    }

    @Test func renamingToNilRevertsToTheNativeName() async {
        let (model, _) = await makeLoaded()
        #expect(model.profile(for: design)?.displayName == "Design Studio")
        #expect(await model.rename(design, to: nil))
        #expect(model.profile(for: design)?.displayName == "Claude Design")
        #expect(model.profile(for: design)?.isAliased == false)
    }

    @Test func aNameAlreadyInUseIsRefusedAndPresentedWithoutChangingAnything() async {
        let (model, _) = await makeLoaded()
        let before = model.profiles
        let ok = await model.rename(research, to: "design studio")   // case-insensitive clash
        #expect(!ok)
        #expect(model.profiles == before)
        #expect(model.presentedError?.presentation.title == StudioErrorPresentation(.nameConflict).title)
    }

    @Test func anEmptyNameIsPresentedUsingTheBackendReason() async {
        let (model, _) = await makeLoaded()
        #expect(await model.rename(research, to: "   ") == false)
        #expect(model.presentedError?.presentation.title == StudioErrorPresentation(.invalidName(reason: .empty)).title)
    }

    @Test func renamingAVanishedProfileReloadsTheList() async {
        let (model, store) = await makeLoaded()
        store.failRename(with: .notFound)
        #expect(await model.rename(research, to: "Anything") == false)
        #expect(store.calls.profiles == 2, "load plus one reload after .notFound")
        #expect(model.presentedError != nil)
    }

    @Test func dismissingAnErrorClearsIt() async {
        let (model, _) = await makeLoaded()
        _ = await model.rename(research, to: "   ")
        #expect(model.presentedError != nil)
        model.dismissError()
        #expect(model.presentedError == nil)
    }

    // MARK: Reorder

    @Test func moveReordersOptimisticallyAndSubmitsTheFullOrder() async {
        let (model, store) = await makeLoaded()
        let ok = await model.move(fromOffsets: [3], toOffset: 1)   // writing before design
        #expect(ok)
        #expect(model.profiles.map(\.id) == [defaultID, writing, design, research])
        #expect(store.lastSubmittedOrder == [defaultID, writing, design, research])
    }

    @Test func aRefusedMoveRollsBackAndExplainsWhy() async {
        let (model, store) = await makeLoaded()
        store.failSetOrder(with: .storageUnavailable(underlying: "disk full"))
        let before = model.profiles.map(\.id)
        let ok = await model.move(fromOffsets: [3], toOffset: 0)
        #expect(!ok)
        #expect(model.profiles.map(\.id) == before)
        #expect(model.presentedError != nil)
    }

    @Test func anOrderMismatchRollsBackAndReloads() async {
        let (model, store) = await makeLoaded()
        store.failSetOrder(with: .orderMismatch)
        #expect(await model.move(fromOffsets: [3], toOffset: 0) == false)
        #expect(store.calls.profiles == 2, "load plus one reload after .orderMismatch")
    }

    @Test func aMoveThatChangesNothingNeverCallsTheStore() async {
        let (model, store) = await makeLoaded()
        #expect(await model.move(fromOffsets: [1], toOffset: 1) == false)
        #expect(store.calls.setOrder == 0)
    }

    @Test func moveUpAndMoveDownSwapNeighboursAndStopAtTheEnds() async {
        let (model, _) = await makeLoaded()
        #expect(await model.moveUp(defaultID) == false)
        #expect(model.canMoveUp(defaultID) == false)
        #expect(model.canMoveDown(defaultID))

        #expect(await model.moveDown(defaultID))
        #expect(model.profiles.map(\.id) == [design, defaultID, research, writing])

        #expect(model.canMoveDown(writing) == false)
        #expect(await model.moveDown(writing) == false)
    }

    // MARK: Safety

    @Test func aSecondMutationIsRejectedWhileOneIsInFlight() async {
        let (model, store) = await makeLoaded()
        store.setLatency(.milliseconds(150))

        async let first = model.move(fromOffsets: [3], toOffset: 0)
        #expect(await waitUntil { model.isMutating })

        let second = await model.rename(research, to: "Nope")
        #expect(second == false)
        #expect(await first)
        #expect(store.calls.rename == 0, "the rejected rename must never reach the store")
        #expect(model.isMutating == false)
    }

    @Test func readOnlyStoresDisableEditingWithoutCallingTheStore() async {
        let (model, store) = await makeLoaded(warnings: [StoreWarning(kind: .storeReadOnly, detail: "")])
        #expect(model.isEditingDisabled)
        #expect(model.canEdit == false)
        #expect(model.canMoveDown(defaultID) == false)

        #expect(await model.rename(research, to: "X") == false)
        #expect(await model.move(fromOffsets: [3], toOffset: 0) == false)
        #expect(store.calls.rename == 0 && store.calls.setOrder == 0)
    }

    // MARK: Error wrapping

    @Test func nonStudioErrorsAreWrappedNotSwallowed() {
        let wrapped = StudioError(wrapping: NSError(domain: "x", code: 1, userInfo: [NSLocalizedDescriptionKey: "boom"]))
        #expect(wrapped == .unknown(message: "boom"))
        #expect(StudioError(wrapping: StudioError.notFound) == .notFound)
    }
}
