import Foundation
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#elseif canImport(ClaudeStudio)
@testable import ClaudeStudio
#endif

/// Polls a main-actor condition until it holds or the timeout passes. For tests that wait on
/// fire-and-forget `Task`s started by UI actions.
@MainActor
func eventually(timeout: Duration = .seconds(2), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        if ContinuousClock.now > deadline { return false }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}

@Suite("SidebarRoute")
struct SidebarRouteTests {
    @Test func roundTripsThroughItsStorageValue() {
        let route = SidebarRoute.profile(ProfileID(rawValue: "design"))
        #expect(SidebarRoute(storageValue: route.storageValue) == route)
    }

    @Test func idsContainingTheSeparatorSurvive() {
        let route = SidebarRoute.profile(ProfileID(rawValue: "a:b:c"))
        #expect(SidebarRoute(storageValue: route.storageValue) == route)
    }

    @Test func rejectsStoredValuesItDoesNotUnderstand() {
        #expect(SidebarRoute(storageValue: "") == nil)
        #expect(SidebarRoute(storageValue: "profile:") == nil)
        #expect(SidebarRoute(storageValue: "design") == nil)
        #expect(SidebarRoute(storageValue: "route:design") == nil)
    }
}

@MainActor
@Suite("WindowState")
struct WindowStateTests {
    private let design = ProfileID(rawValue: "design")
    private let gone = ProfileID(rawValue: "gone")

    @Test func aRestoredRouteSurvivesUntilDataArrives() {
        let window = WindowState(route: .profile(design))
        window.reconcile(with: .loading)
        window.reconcile(with: .idle)
        window.reconcile(with: .failed(.notFound))
        #expect(window.route == .profile(design))
    }

    @Test func aValidRouteIsKept() {
        let window = WindowState(route: .profile(design))
        window.reconcile(with: .loaded(ProfileFixtures.profiles))
        #expect(window.route == .profile(design))
    }

    @Test func aVanishedProfileFallsBackToTheFirst() {
        let window = WindowState(route: .profile(gone))
        window.reconcile(with: .loaded(ProfileFixtures.profiles))
        #expect(window.route == .profile(ProfileID(rawValue: "default")))
    }

    @Test func noRouteSelectsTheFirstProfile() {
        let window = WindowState()
        window.reconcile(with: .loaded(ProfileFixtures.profiles))
        #expect(window.route == .profile(ProfileID(rawValue: "default")))
    }

    @Test func anEmptyListClearsTheRoute() {
        let window = WindowState(route: .profile(design))
        window.reconcile(with: .loaded([]))
        #expect(window.route == nil)
    }

    @Test func renamingIsCancelledWhenItsProfileDisappears() {
        let window = WindowState(route: .profile(design))
        window.renamingID = gone
        window.reconcile(with: .loaded(ProfileFixtures.profiles))
        #expect(window.renamingID == nil)

        window.renamingID = design
        window.reconcile(with: .loaded(ProfileFixtures.profiles))
        #expect(window.renamingID == design)
    }

    @Test func selectedProfileIDFollowsTheRoute() {
        #expect(WindowState().selectedProfileID == nil)
        #expect(WindowState(route: .profile(design)).selectedProfileID == design)
    }
}
