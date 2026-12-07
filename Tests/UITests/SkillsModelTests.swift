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
@Suite("SkillsModel")
struct SkillsModelTests {
    @Test func loadsAndFiltersSkillsPerProfile() async {
        let store = MockSkillStore()
        let model = SkillsModel(store: store)

        await model.load()
        #expect(model.skills.count == 2)
        #expect(model.skills(for: PromptFixtures.design).count == 2)
        #expect(model.skills(for: PromptFixtures.research).count == 1)
    }

    @Test func createsTogglesProfileAndDeletesSkill() async {
        let store = MockSkillStore(skills: [])
        let model = SkillsModel(store: store)
        await model.load()

        let created = await model.create(draft: SkillDraft(
            name: "swift-checks",
            description: "Run Swift concurrency checks.",
            body: "Check Sendable conformances.",
            profileIDs: [PromptFixtures.design]))
        #expect(created != nil)
        #expect(model.skills(for: PromptFixtures.design).count == 1)
        #expect(model.skills(for: PromptFixtures.research).isEmpty)

        if let created {
            let toggled = await model.toggleProfile(PromptFixtures.research, for: created)
            #expect(toggled?.profileIDs == [PromptFixtures.design, PromptFixtures.research])
            #expect(model.skills(for: PromptFixtures.research).count == 1)

            let deleted = await model.delete(created)
            #expect(deleted)
            #expect(model.skills.isEmpty)
        }
    }

    @Test func openAndQuitProfileActionsUpdateRunningState() async {
        let store = MockProfileStore()
        let profiles = ProfilesModel(store: store)
        await profiles.load()

        let design = ProfileID(rawValue: "design")
        await profiles.open(design)
        #expect(profiles.profile(for: design)?.details.isRunning == true)
        #expect(profiles.profile(for: design)?.details.resources != nil)

        await profiles.quit(design)
        #expect(profiles.profile(for: design)?.details.isRunning == false)

        await profiles.openAll()
        #expect(profiles.profiles.allSatisfy { $0.details.isRunning == true })

        await profiles.quitAll()
        #expect(profiles.profiles.allSatisfy { $0.details.isRunning == false })

        await profiles.openSelected([design])
        #expect(profiles.profile(for: design)?.details.isRunning == true)
        #expect(profiles.resourceHistory[design]?.isEmpty == false)

        await profiles.quitSelected([design])
        #expect(profiles.profile(for: design)?.details.isRunning == false)

        let created = await profiles.createProfile(name: "Studio Test", iconName: "sparkles")
        #expect(created?.details.iconName == "sparkles")
        if let created {
            let iconSet = await profiles.setIcon("terminal", for: created.id)
            #expect(iconSet)
            #expect(profiles.profile(for: created.id)?.details.iconName == "terminal")
        }
    }
}
