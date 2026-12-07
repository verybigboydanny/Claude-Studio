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
@Suite("ProfileActions and menu-bar context")
struct ProfileActionsTests {
    private let defaultID = ProfileID(rawValue: "default")
    private let design = ProfileID(rawValue: "design")
    private let research = ProfileID(rawValue: "research")
    private let writing = ProfileID(rawValue: "writing")

    private struct Harness {
        let store: MockProfileStore
        let profiles: ProfilesModel
        let window: WindowState
        let actions: ProfileActions
        let context: ProfileCommandContext
    }

    private func makeHarness(
        selecting selection: ProfileID? = nil, warnings: [StoreWarning] = []
    ) async -> Harness {
        let store = MockProfileStore(warnings: warnings)
        let profiles = ProfilesModel(store: store)
        await profiles.load()
        let window = WindowState(route: selection.map { .profile($0) })
        return Harness(
            store: store, profiles: profiles, window: window,
            actions: ProfileActions(profiles: profiles, window: window),
            context: ProfileCommandContext(profiles: profiles, window: window))
    }

    // MARK: Actions

    @Test func startingRenameSelectsTheProfileAndOpensTheEditor() async {
        let h = await makeHarness()
        h.actions.startRename(research)
        #expect(h.window.renamingID == research)
        #expect(h.window.route == .profile(research))
    }

    @Test func committingARenameClosesTheEditorAndAppliesTheName() async {
        let h = await makeHarness()
        h.actions.startRename(research)
        h.actions.commitRename(research, to: "Deep Work")
        #expect(h.window.renamingID == nil)
        #expect(await eventually { h.profiles.profile(for: research)?.displayName == "Deep Work" })
    }

    @Test func cancellingARenameChangesNothing() async {
        let h = await makeHarness()
        h.actions.startRename(research)
        h.actions.cancelRename()
        #expect(h.window.renamingID == nil)
        #expect(h.store.calls.rename == 0)
    }

    @Test func revertIsOnlyAvailableForAliasedProfiles() async {
        let h = await makeHarness()
        #expect(h.actions.canRevertName(design))        // "Design Studio" is an alias
        #expect(!h.actions.canRevertName(research))     // shows its native name
        h.actions.revertName(research)
        #expect(h.store.calls.rename == 0)

        h.actions.revertName(design)
        #expect(await eventually { h.profiles.profile(for: design)?.displayName == "Claude Design" })
    }

    @Test func moveAvailabilityStopsAtTheEnds() async {
        let h = await makeHarness()
        #expect(!h.actions.canMoveUp(defaultID))
        #expect(h.actions.canMoveDown(defaultID))
        #expect(h.actions.canMoveUp(writing))
        #expect(!h.actions.canMoveDown(writing))
    }

    @Test func movingDownReordersThroughTheStore() async {
        let h = await makeHarness()
        h.actions.moveDown(design)
        #expect(await eventually { h.store.lastSubmittedOrder == [defaultID, research, design, writing] })
    }

    @Test func revealNeedsALocationAndCopyNeedsAProfile() async {
        let h = await makeHarness()
        #expect(!h.actions.canReveal(defaultID))        // the default instance has no folder fact
        #expect(h.actions.canReveal(design))
        #expect(h.actions.canCopyName(design))
        #expect(!h.actions.canCopyName(ProfileID(rawValue: "missing")))
    }

    @Test func aReadOnlyStoreDisablesEveryEdit() async {
        let h = await makeHarness(warnings: [StoreWarning(kind: .storeReadOnly, detail: "")])
        #expect(!h.actions.canRename(design))
        #expect(!h.actions.canRevertName(design))
        #expect(!h.actions.canMoveUp(design))
        #expect(!h.actions.canMoveDown(design))
        h.actions.startRename(design)
        #expect(h.window.renamingID == nil)
        // Looking is still allowed.
        #expect(h.actions.canReveal(design))
        #expect(h.actions.canCopyName(design))
    }

    // MARK: Menu-bar context

    @Test func withNothingSelectedEveryMenuItemIsDisabled() async {
        let h = await makeHarness(selecting: nil)
        #expect(!h.context.canRename)
        #expect(!h.context.canRevertName)
        #expect(!h.context.canMoveUp)
        #expect(!h.context.canMoveDown)
        #expect(!h.context.canReveal)
        #expect(!h.context.canCopyName)
        h.context.rename()   // must be a harmless no-op
        #expect(h.window.renamingID == nil)
    }

    @Test func menuItemsFollowTheSelectedProfile() async {
        let h = await makeHarness(selecting: design)
        #expect(h.context.canRename)
        #expect(h.context.canRevertName)
        #expect(h.context.canMoveUp)
        #expect(h.context.canMoveDown)

        h.window.route = .profile(defaultID)
        #expect(!h.context.canMoveUp, "the first profile cannot move up")
        #expect(!h.context.canRevertName, "the default instance is not aliased")
    }

    @Test func menuCommandsActOnTheSelectedProfile() async {
        let h = await makeHarness(selecting: research)
        h.context.rename()
        #expect(h.window.renamingID == research)

        h.context.moveDown()
        #expect(await eventually { h.store.lastSubmittedOrder == [defaultID, design, writing, research] })
    }

    @Test func menuRefreshReloadsFromTheStore() async {
        let h = await makeHarness(selecting: design)
        let before = h.store.calls.profiles
        h.context.refresh()
        #expect(await eventually { h.store.calls.profiles > before })
    }
}
