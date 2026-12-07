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
@Suite("PromptDraftSession (autosave)")
struct PromptDraftSessionTests {
    private let g1 = PromptID(rawValue: "g1")

    private func make(
        debounce: Duration = .milliseconds(15), warnings: [StoreWarning] = []
    ) async -> (PromptDraftSession, PromptsModel, MockPromptStore) {
        let store = MockPromptStore(warnings: warnings)
        let model = PromptsModel(store: store)
        await model.load(.global)
        let prompt = model.prompt(g1, in: .global)!
        return (PromptDraftSession(prompt: prompt, model: model, debounce: debounce), model, store)
    }

    private func stored(_ store: MockPromptStore) -> Prompt? {
        store.currentPrompts.first { $0.id == g1 }
    }

    // MARK: Basics

    @Test func startsCleanAndMirrorsThePrompt() async {
        let (session, _, _) = await make()
        #expect(session.title == "Meeting summary")
        #expect(session.categoryText == "Writing")
        #expect(session.status == .saved)
        #expect(!session.isDirty)
    }

    @Test func anEditSavesAfterTheDebounceAndAdoptsTheNewRevision() async {
        let (session, _, store) = await make()
        let before = session.base.revision
        session.body = "Rewritten body."
        session.noteEdit()
        #expect(session.status == .unsaved)

        #expect(await eventually { session.status == .saved && session.base.revision != before })
        #expect(stored(store)?.body == "Rewritten body.")
        #expect(!session.isDirty)
    }

    @Test func rapidEditsCollapseIntoOneSave() async {
        let (session, _, store) = await make(debounce: .milliseconds(60))
        for text in ["a", "ab", "abc", "abcd"] {
            session.body = text
            session.noteEdit()
        }
        #expect(await eventually { session.status == .saved })
        #expect(store.callCount(.update) == 1)
        #expect(stored(store)?.body == "abcd")
    }

    @Test func typingThenRevertingSendsNothing() async {
        let (session, _, store) = await make()
        let original = session.body
        session.body = original + "x"
        session.noteEdit()
        session.body = original
        session.noteEdit()
        #expect(session.status == .saved)
        try? await Task.sleep(for: .milliseconds(60))
        #expect(store.callCount(.update) == 0)
    }

    @Test func flushSavesImmediatelyEvenWithALongDebounce() async {
        let (session, _, store) = await make(debounce: .seconds(30))
        session.body = "Flush me."
        session.noteEdit()
        #expect(session.status == .unsaved)
        await session.flush()
        #expect(session.status == .saved)
        #expect(stored(store)?.body == "Flush me.")
    }

    @Test func aSecondEditDuringASaveIsSavedToo() async {
        let (session, _, store) = await make(debounce: .milliseconds(10))
        store.setLatency(.milliseconds(90))
        session.body = "one"
        session.noteEdit()
        #expect(await eventually { session.status == .saving })
        session.body = "two"
        session.noteEdit()

        #expect(await eventually(timeout: .seconds(4)) { stored(store)?.body == "two" && session.status == .saved })
    }

    // MARK: The title rule

    @Test func anEmptyTitleIsNeverSubmittedAndTheTextIsKept() async {
        let (session, _, store) = await make()
        session.title = "   "
        session.body = "Important body text."
        session.noteEdit()
        #expect(session.status == .titleRequired)
        try? await Task.sleep(for: .milliseconds(60))
        #expect(store.callCount(.update) == 0)
        #expect(session.body == "Important body text.")

        session.title = "A real title"
        session.noteEdit()
        #expect(await eventually { session.status == .saved })
        #expect(stored(store)?.title == "A real title")
        #expect(stored(store)?.body == "Important body text.")
    }

    // MARK: Pasted text

    @Test func pastedLineBreaksAndTabsInSingleLineFieldsBecomeSpaces() async {
        let (session, _, _) = await make(debounce: .seconds(30))
        session.title = "A\nB\tC"
        session.categoryText = "Plan\r\nning"
        session.noteEdit()
        #expect(session.title == "A B C")
        #expect(session.categoryText == "Plan ning")
    }

    @Test func theBodyKeepsItsLineBreaksAndTabs() async {
        let (session, _, store) = await make()
        session.body = "line one\n\tindented\nline three"
        session.noteEdit()
        #expect(await eventually { session.status == .saved })
        #expect(stored(store)?.body == "line one\n\tindented\nline three")
    }

    // MARK: Categories

    @Test func whitespaceAroundACategoryIsNotAnEdit() async {
        let (session, _, store) = await make()
        session.categoryText = "  Writing  "
        session.noteEdit()
        #expect(session.status == .saved)
        try? await Task.sleep(for: .milliseconds(60))
        #expect(store.callCount(.update) == 0)
    }

    @Test func clearingTheCategoryMakesThePromptUncategorised() async {
        let (session, _, store) = await make()
        session.categoryText = ""
        session.noteEdit()
        #expect(await eventually { session.status == .saved })
        #expect(stored(store)?.category == nil)
    }

    // MARK: Failures keep the text

    @Test func aRefusedSaveShowsWhyKeepsTheTextAndRecoversOnTheNextEdit() async {
        let (session, _, store) = await make()
        let refusal = StudioError.invalidPrompt(reason: .tooLong(field: .body, max: 5))
        store.fail(.update, with: refusal)
        session.body = "this is far too long"
        session.noteEdit()

        #expect(await eventually { session.status == .failed })
        #expect(session.failure == StudioErrorPresentation(refusal))
        #expect(session.body == "this is far too long")

        store.fail(.update, with: nil)
        session.body = "ok"
        session.noteEdit()
        #expect(await eventually { session.status == .saved })
        #expect(session.failure == nil)
    }

    @Test func aReadOnlyStoreExplainsItselfAndSendsNothing() async {
        let (session, _, store) = await make(warnings: [StoreWarning(kind: .storeReadOnly, detail: "")])
        session.body = "Cannot save this."
        session.noteEdit()
        #expect(await eventually { session.status == .failed })
        #expect(session.failure == .readOnly)
        #expect(store.callCount(.update) == 0)
        #expect(session.body == "Cannot save this.")
    }

    @Test func aSaveWaitsItsTurnWhileAnotherChangeIsInFlight() async {
        let (session, model, store) = await make(debounce: .milliseconds(10))
        store.setLatency(.milliseconds(120))
        async let reordered = model.reorder(in: .global, fromOffsets: [3], toOffset: 0)
        #expect(await eventually { model.isMutating })

        session.body = "Saved after the reorder."
        session.noteEdit()
        #expect(await reordered)
        #expect(await eventually(timeout: .seconds(4)) { session.status == .saved })
        #expect(stored(store)?.body == "Saved after the reorder.")
    }

    // MARK: Conflicts

    private func makeConflict() async -> (PromptDraftSession, MockPromptStore) {
        let (session, _, store) = await make()
        // Someone else saves a different version first (revision r9).
        store.replaceExternally(PromptFixtures.prompt(
            "g1", "Their title", summary: "Theirs", category: "Writing", body: "Their body.", revision: 9))
        session.body = "My body."
        session.noteEdit()
        #expect(await eventually { session.conflict != nil })
        return (session, store)
    }

    @Test func aStaleSaveBecomesAConflictAndNothingIsOverwritten() async {
        let (session, store) = await makeConflict()
        #expect(session.status == .failed)
        #expect(session.conflict?.title == "Their title")
        #expect(session.body == "My body.", "the user's text must survive")
        #expect(stored(store)?.body == "Their body.", "the other version must survive too")
    }

    @Test func noFurtherSavesAreAttemptedWhileAConflictIsUnresolved() async {
        let (session, store) = await makeConflict()
        let calls = store.callCount(.update)
        session.body = "More typing."
        session.noteEdit()
        try? await Task.sleep(for: .milliseconds(80))
        #expect(store.callCount(.update) == calls)
        #expect(session.body == "More typing.")
    }

    @Test func keepMineSavesTheUsersVersionOnTopOfTheirs() async {
        let (session, store) = await makeConflict()
        await session.keepMine()
        #expect(session.conflict == nil)
        #expect(session.status == .saved)
        #expect(stored(store)?.body == "My body.")
    }

    @Test func takeTheirsReplacesTheWorkingCopy() async {
        let (session, _) = await makeConflict()
        session.takeTheirs()
        #expect(session.conflict == nil)
        #expect(session.status == .saved)
        #expect(session.title == "Their title")
        #expect(session.body == "Their body.")
        #expect(!session.isDirty)
    }

    @Test func copyMineExposesTheWorkingCopyAsText() async {
        let (session, _) = await makeConflict()
        #expect(session.textForClipboard.contains("My body."))
    }

    // MARK: External updates

    @Test func aCleanSessionAdoptsANewerStoredVersion() async {
        let (session, _, _) = await make()
        session.adoptExternal(PromptFixtures.prompt("g1", "Renamed elsewhere", body: "New body", revision: 5))
        #expect(session.title == "Renamed elsewhere")
        #expect(session.body == "New body")
        #expect(!session.isDirty)
    }

    @Test func aDirtySessionNeverLosesTypedTextToAnExternalUpdate() async {
        let (session, _, _) = await make(debounce: .seconds(30))
        session.body = "Half-typed thought"
        session.noteEdit()
        session.adoptExternal(PromptFixtures.prompt("g1", "Renamed elsewhere", body: "New body", revision: 5))
        #expect(session.body == "Half-typed thought")
        #expect(session.title == "Meeting summary")
    }

    @Test func updatesForAnotherPromptAreIgnored() async {
        let (session, _, _) = await make()
        session.adoptExternal(PromptFixtures.prompt("g2", "Someone else", revision: 5))
        #expect(session.title == "Meeting summary")
    }
}
