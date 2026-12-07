import Foundation
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#elseif canImport(ClaudeStudio)
@testable import ClaudeStudio
#endif

@Suite("SkillNameValidator")
struct SkillNameValidatorTests {
    @Test func acceptsValidNames() {
        #expect(SkillNameValidator.validateName("code-review-helper") == nil)
        #expect(SkillNameValidator.validateName("a1") == nil)
    }

    @Test func rejectsEmptyAndTooLongNames() {
        #expect(SkillNameValidator.validateName("   ") != nil)
        let tooLong = String(repeating: "a", count: StudioLimits.skillNameMax + 1)
        #expect(SkillNameValidator.validateName(tooLong) != nil)
    }

    @Test func rejectsInvalidCharacters() {
        #expect(SkillNameValidator.validateName("MySkill") != nil)
        #expect(SkillNameValidator.validateName("my_skill") != nil)
        #expect(SkillNameValidator.validateName("my skill") != nil)
    }

    @Test func rejectsReservedWords() {
        #expect(SkillNameValidator.validateName("claude-helper") != nil)
        #expect(SkillNameValidator.validateName("my-anthropic-tool") != nil)
    }

    @Test func requiresNonEmptyDescriptionWithinLimit() {
        #expect(SkillNameValidator.validateDescription("   ") != nil)
        #expect(SkillNameValidator.validateDescription("Helps review Swift code.") == nil)
        let tooLong = String(repeating: "x", count: StudioLimits.skillDescriptionMax + 1)
        #expect(SkillNameValidator.validateDescription(tooLong) != nil)
    }
}

@MainActor
@Suite("WindowState (M4 routes)")
struct WindowStateM4Tests {
    @Test func nonProfileRoutesSurviveReconciliation() {
        let skills = WindowState(route: .skills)
        skills.reconcile(with: .loaded(ProfileFixtures.profiles))
        #expect(skills.route == .skills)
        #expect(skills.activePromptScope == nil)

        let deleted = WindowState(route: .recentlyDeleted)
        deleted.reconcile(with: .loaded([]))
        #expect(deleted.route == .recentlyDeleted)
        #expect(deleted.activePromptScope == nil)
    }

    @Test func activePromptScopeTracksProfileTab() {
        let design = ProfileID(rawValue: "design")
        let window = WindowState(route: .profile(design))
        #expect(window.activePromptScope == nil)
        window.profileTab = .prompts
        #expect(window.activePromptScope == .profile(design))
    }
}
