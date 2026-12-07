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
@Suite("PromptsModel")
struct PromptsModelTests {
    private let global = PromptScope.global
    private let designScope = PromptScope.profile(PromptFixtures.design)
    private let g1 = PromptID(rawValue: "g1")
    private let g2 = PromptID(rawValue: "g2")
    private let g3 = PromptID(rawValue: "g3")
    private let g4 = PromptID(rawValue: "g4")
    private let g5 = PromptID(rawValue: "g5")

    private func makeLoaded(warnings: [StoreWarning] = []) async -> (PromptsModel, MockPromptStore) {
        let store = MockPromptStore(warnings: warnings)
        let model = PromptsModel(store: store)
        await model.load(.global)
        return (model, store)
    }

    private func ids(_ model: PromptsModel, _ scope: PromptScope = .global) -> [PromptID] {
        model.prompts(in: scope).map(\.id)
    }

    // MARK: Loading

    @Test func loadPublishesOrderedPromptsAndDerivedCategories() async {
        let (model, _) = await makeLoaded()
        #expect(ids(model) == [g1, g2, g3, g4, g5])
        #expect(model.categories(in: .global) == ["Engineering", "Writing"])
        #expect(model.state(for: designScope).value == nil, "an unrequested scope stays idle")
    }

    @Test func aScopeWhoseProfileIsGoneFailsWithNotFound() async {
        let store = MockPromptStore(knownProfiles: [])
        let model = PromptsModel(store: store)
        await model.load(designScope)
        #expect(model.state(for: designScope).error == .notFound)
    }

    @Test func loadIfNeededFetchesOnlyOnce() async {
        let store = MockPromptStore()
        let model = PromptsModel(store: store)
        await model.loadIfNeeded(.global)
        await model.loadIfNeeded(.global)
        #expect(store.callCount(.prompts) == 1)
    }

    @Test func aFailedBackgroundRefreshKeepsDataQuietlyButAUserRefreshReportsIt() async {
        let (model, store) = await makeLoaded()
        store.fail(.prompts, with: .storageUnavailable(underlying: "x"))
        await model.refresh(.global)
        #expect(model.prompts(in: .global).count == 5)
        #expect(model.presentedError == nil)
        await model.refresh(.global, userInitiated: true)
        #expect(model.presentedError != nil)
    }

    @Test func anExternalChangeRefreshesTheAffectedScope() async {
        let (model, store) = await makeLoaded()
        model.start()
        _ = try? await store.createPrompt(PromptDraft(title: "Added elsewhere", body: ""), in: .global)
        store.emit(.promptsChanged(.global))
        #expect(await eventually { model.prompts(in: .global).count == 6 })
        model.stop()
    }

    // MARK: Create

    @Test func createMakesAValidUntitledPromptAndReturnsIt() async {
        let (model, _) = await makeLoaded()
        let created = await model.create(in: .global)
        #expect(created?.title == PromptInput.defaultTitle)
        #expect(model.prompts(in: .global).last?.id == created?.id)
    }

    @Test func createIsRefusedWhenTheStoreIsReadOnly() async {
        let (model, store) = await makeLoaded(warnings: [StoreWarning(kind: .storeReadOnly, detail: "")])
        #expect(model.isEditingDisabled)
        #expect(await model.create(in: .global) == nil)
        #expect(store.callCount(.create) == 0)
    }

    // MARK: Edit and save

    @Test func savingStoresTheEditAndReturnsTheNewRevision() async {
        let (model, _) = await makeLoaded()
        let original = model.prompt(g1, in: .global)!
        let draft = PromptDraft(title: "Meeting recap", summary: "Short.", category: "Writing", body: "New body")
        guard case .saved(let saved) = await model.save(original, with: draft) else { Issue.record("not saved"); return }
        #expect(saved.title == "Meeting recap")
        #expect(saved.revision != original.revision)
        #expect(model.prompt(g1, in: .global) == saved)
    }

    @Test func anEmptyTitleIsReportedToTheEditorNotShownAsAnAlert() async {
        let (model, _) = await makeLoaded()
        let original = model.prompt(g1, in: .global)!
        let outcome = await model.save(original, with: PromptDraft(title: "   ", body: "x"))
        guard case .failed(let presentation) = outcome else { Issue.record("expected failed"); return }
        #expect(presentation.title == StudioErrorPresentation(.invalidPrompt(reason: .emptyTitle)).title)
        #expect(model.presentedError == nil, "the editor owns autosave failures")
    }

    @Test func aStaleRevisionYieldsAConflictCarryingTheStoredVersion() async {
        let (model, store) = await makeLoaded()
        let stale = model.prompt(g1, in: .global)!
        store.replaceExternally(PromptFixtures.prompt("g1", "Edited elsewhere", category: "Writing", revision: 9))
        let outcome = await model.save(stale, with: PromptDraft(title: "Mine", body: "x"))
        guard case .conflict(let current) = outcome else { Issue.record("expected conflict"); return }
        #expect(current.title == "Edited elsewhere")
        #expect(model.prompt(g1, in: .global)?.title == "Edited elsewhere", "the list now shows the stored truth")
    }

    @Test func changingACategoryRefreshesTheCategoryList() async {
        let (model, _) = await makeLoaded()
        let prompt = model.prompt(g5, in: .global)!
        _ = await model.save(prompt, with: PromptDraft(title: prompt.title, category: "Planning", body: prompt.body))
        #expect(model.categories(in: .global).contains("Planning"))
    }

    @Test func savingWhileAnotherChangeIsInFlightReportsBusy() async {
        let (model, store) = await makeLoaded()
        store.setLatency(.milliseconds(150))
        async let first = model.create(in: .global)
        #expect(await eventually { model.isMutating })
        let outcome = await model.save(model.prompt(g1, in: .global)!, with: PromptDraft(title: "X", body: ""))
        #expect(outcome == .busy)
        _ = await first
        #expect(store.callCount(.update) == 0)
    }

    @Test func savingToAReadOnlyStoreReportsReadOnly() async {
        let (model, store) = await makeLoaded(warnings: [StoreWarning(kind: .storeReadOnly, detail: "")])
        let outcome = await model.save(model.prompt(g1, in: .global)!, with: PromptDraft(title: "X", body: ""))
        #expect(outcome == .readOnly)
        #expect(store.callCount(.update) == 0)
    }

    // MARK: Move between scopes

    @Test func movingKeepsTheIdAndAppendsToTheTargetScope() async {
        let (model, _) = await makeLoaded()
        await model.load(designScope)
        let prompt = model.prompt(g5, in: .global)!
        let moved = await model.move(prompt, to: designScope)
        #expect(moved?.id == g5)
        #expect(moved?.scope == designScope)
        #expect(!ids(model).contains(g5))
        #expect(ids(model, designScope).last == g5)
    }

    @Test func movingToAVanishedProfileFailsAndExplains() async {
        let (model, _) = await makeLoaded()
        let missing = PromptScope.profile(ProfileID(rawValue: "gone"))
        #expect(await model.move(model.prompt(g5, in: .global)!, to: missing) == nil)
        #expect(model.presentedError != nil)
        #expect(ids(model).contains(g5), "nothing is lost when a move fails")
    }

    @Test func movingToTheSameScopeDoesNothing() async {
        let (model, store) = await makeLoaded()
        let prompt = model.prompt(g1, in: .global)!
        #expect(await model.move(prompt, to: .global) == prompt)
        #expect(store.callCount(.move) == 0)
    }

    // MARK: Delete, undo, trash

    @Test func deletingTrashesThePromptAndOffersUndo() async {
        let (model, store) = await makeLoaded()
        await model.loadTrash()
        #expect(await model.delete(model.prompt(g2, in: .global)!))
        #expect(ids(model) == [g1, g3, g4, g5])
        #expect(model.undoOffer?.promptID == g2)
        #expect(model.trashedPrompts.map(\.id) == [g2])
        #expect(store.trashedIDs == [g2])
    }

    @Test func undoPutsThePromptBackWhereItWas() async {
        let (model, _) = await makeLoaded()
        _ = await model.delete(model.prompt(g2, in: .global)!)
        let restored = await model.undoDelete()
        #expect(restored?.id == g2)
        #expect(ids(model) == [g1, g2, g3, g4, g5])
        #expect(model.undoOffer == nil)
    }

    @Test func aSecondDeleteReplacesTheUndoOffer() async {
        let (model, _) = await makeLoaded()
        _ = await model.delete(model.prompt(g1, in: .global)!)
        _ = await model.delete(model.prompt(g3, in: .global)!)
        #expect(model.undoOffer?.promptID == g3)
    }

    @Test func restoringIntoAnExplicitScopeRescuesAPromptFromARemovedProfile() async {
        let (model, store) = await makeLoaded()
        await model.loadTrash()
        _ = await model.delete(model.prompt(g1, in: .global)!)
        let restored = await model.restore(g1, to: designScope)
        #expect(restored?.scope == designScope)
        #expect(store.trashedIDs.isEmpty)
        #expect(model.trashedPrompts.isEmpty)
    }

    @Test func aMissingOriginalScopeAsksForAnotherOne() async {
        let (model, store) = await makeLoaded()
        _ = await model.delete(model.prompt(g1, in: .global)!)
        store.fail(.restore, with: .originalScopeUnavailable)
        #expect(await model.restore(g1, to: nil) == nil)
        #expect(model.presentedError?.presentation.recovery == .chooseScope)
    }

    @Test func purgingIsPermanentAndAllOrNothing() async {
        let (model, store) = await makeLoaded()
        await model.loadTrash()
        _ = await model.delete(model.prompt(g1, in: .global)!)
        #expect(await model.purge([g1, PromptID(rawValue: "never-trashed")]) == false)
        #expect(store.trashedIDs == [g1], "one bad id means nothing was purged")
        #expect(await model.purge([g1]))
        #expect(store.trashedIDs.isEmpty)
        #expect(model.trashedPrompts.isEmpty)
    }

    // MARK: Reorder

    @Test func reorderingIsOptimisticAndSubmitsTheFullScopeOrder() async {
        let (model, store) = await makeLoaded()
        #expect(await model.reorder(in: .global, fromOffsets: [4], toOffset: 0))
        #expect(ids(model) == [g5, g1, g2, g3, g4])
        #expect(store.lastSubmittedOrder(in: .global) == [g5, g1, g2, g3, g4])
    }

    @Test func aRefusedReorderRollsBack() async {
        let (model, store) = await makeLoaded()
        store.fail(.setOrder, with: .storageUnavailable(underlying: "disk"))
        let before = ids(model)
        #expect(await model.reorder(in: .global, fromOffsets: [4], toOffset: 0) == false)
        #expect(ids(model) == before)
        #expect(model.presentedError != nil)
    }

    @Test func reorderingInsideACategoryLeavesEveryOtherPromptInPlace() async {
        let (model, store) = await makeLoaded()
        // "Engineering" holds g3 and g4; move g4 before g3.
        #expect(await model.reorder(in: .global, category: "Engineering", fromOffsets: [1], toOffset: 0))
        #expect(ids(model) == [g1, g2, g4, g3, g5])
        #expect(store.lastSubmittedOrder(in: .global) == [g1, g2, g4, g3, g5])
    }

    @Test func reorderingTheUncategorisedGroupWorks() async {
        let (model, _) = await makeLoaded()
        let added = await model.create(in: .global)!   // second uncategorised prompt, after g5
        #expect(await model.reorder(in: .global, category: nil, fromOffsets: [1], toOffset: 0))
        #expect(ids(model) == [g1, g2, g3, g4, added.id, g5])
    }

    @Test func aReorderThatChangesNothingNeverCallsTheStore() async {
        let (model, store) = await makeLoaded()
        #expect(await model.reorder(in: .global, fromOffsets: [1], toOffset: 1) == false)
        #expect(store.callCount(.setOrder) == 0)
    }

    // MARK: Categories

    @Test func renamingACategoryReportsHowManyPromptsChanged() async {
        let (model, _) = await makeLoaded()
        #expect(await model.renameCategory("Writing", to: "Drafting", in: .global) == 2)
        #expect(model.categories(in: .global) == ["Drafting", "Engineering"])
        #expect(model.prompt(g1, in: .global)?.category == "Drafting")
    }

    @Test func removingACategoryMakesItsPromptsUncategorised() async {
        let (model, _) = await makeLoaded()
        #expect(await model.renameCategory("Engineering", to: nil, in: .global) == 2)
        #expect(model.prompt(g3, in: .global)?.category == nil)
        #expect(model.categories(in: .global) == ["Writing"])
    }

    // MARK: Import and export

    @Test func importAddsThePromptsAndReturnsTheReport() async {
        let (model, store) = await makeLoaded()
        let incoming = PromptFixtures.prompt("i1", "Imported prompt")
        store.setImportReport(ImportReport(
            added: [incoming], skipped: [ImportIssue(itemDescription: "Meeting summary", reason: "Already exists.")],
            failed: []))
        guard case .success(let report) = await model.importPrompts(from: URL(fileURLWithPath: "/tmp/in.json"), into: .global)
        else { Issue.record("import failed"); return }
        #expect(report.added.count == 1 && report.skipped.count == 1)
        #expect(ids(model).contains(PromptID(rawValue: "i1")))
    }

    @Test func importIsBlockedWhenTheStoreIsReadOnlyAndSaysWhy() async {
        let (model, store) = await makeLoaded(warnings: [StoreWarning(kind: .storeReadOnly, detail: "")])
        guard case .failure(let error) = await model.importPrompts(from: URL(fileURLWithPath: "/tmp/in.json"), into: .global)
        else { Issue.record("expected failure"); return }
        #expect(StudioErrorPresentation(error).message.contains("turned off"))
        #expect(store.callCount(.importPrompts) == 0)
    }

    @Test func exportStillWorksWhenEditingIsDisabled() async {
        let (model, store) = await makeLoaded(warnings: [StoreWarning(kind: .storeReadOnly, detail: "")])
        let result = await model.exportPrompts([g1, g2], to: URL(fileURLWithPath: "/tmp/out.json"))
        #expect((try? result.get()) != nil)
        #expect(store.exportedIDs == [[g1, g2]])
    }

    @Test func skillExportEnforcesTheSkillNameRulesAndReportsTheFolder() async {
        let (model, _) = await makeLoaded()
        let url = URL(fileURLWithPath: "/tmp")
        for bad in ["My Skill", "my-claude-skill", "-lead", "trail-", "dou--ble", "", "ANTHROPIC-tools"] {
            let result = await model.exportSkill([g1], skill: SkillSpec(name: bad, description: "Use when writing."), to: url)
            guard case .failure(let error) = result else { Issue.record("\"\(bad)\" should be refused"); continue }
            if bad.isEmpty { #expect(error == .invalidName(reason: .empty)) }
            else { #expect(error == .invalidName(reason: .forbiddenCharacters), "wrong reason for \"\(bad)\"") }
        }
        let good = await model.exportSkill([g1, g2], skill: SkillSpec(name: "writing-helpers", description: "Use when writing."), to: url)
        guard case .success(let report) = good else { Issue.record("valid skill refused"); return }
        #expect(report.skillFolderName == "writing-helpers")
        #expect(report.promptCount == 2)
    }

    // MARK: Safety

    @Test func aSecondMutationIsRejectedWhileOneIsInFlight() async {
        let (model, store) = await makeLoaded()
        store.setLatency(.milliseconds(150))
        async let first = model.create(in: .global)
        #expect(await eventually { model.isMutating })
        #expect(await model.delete(model.prompt(g1, in: .global)!) == false)
        #expect(await first != nil)
        #expect(store.callCount(.delete) == 0, "the rejected delete must never reach the store")
    }

    @Test func aReadOnlyWarningFromAnyLoadedScopeDisablesEditingEverywhere() async {
        let store = MockPromptStore(warnings: [StoreWarning(kind: .storeReadOnly, detail: "")])
        let model = PromptsModel(store: store)
        #expect(model.isEditingDisabled == false, "nothing loaded yet")
        await model.load(.global)
        #expect(model.isEditingDisabled)
        #expect(await model.reorder(in: .global, fromOffsets: [4], toOffset: 0) == false)
        #expect(store.callCount(.setOrder) == 0)
    }
}
