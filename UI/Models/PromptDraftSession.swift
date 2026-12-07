import Foundation
import Observation

/// The editor's working copy of ONE prompt, and its autosave. Source: Docs/UI/app-shell-architecture.md
/// section 3 and Docs/Contracts/02 sections 8 and 10.
///
/// Lives in the editor (one per open prompt), never in a shared model, so a reload, another window or
/// a store refresh can never overwrite what the user is typing. The rules it enforces:
/// - Typed text is never discarded: failures, conflicts and a missing title all keep it.
/// - An empty title is never submitted (the store would reject it); the editor says "Title required".
/// - Single-line fields collapse pasted line breaks and tabs so a paste cannot cause an avoidable error.
/// - A stale revision is a conflict the user resolves; it is never silently overwritten.
/// - Saving is debounced, and a save waits its turn while another store change is in flight.
@MainActor
@Observable
final class PromptDraftSession {
    // The fields the editor binds to. After any change, the view calls `noteEdit()`.
    var title: String
    var summary: String
    var categoryText: String
    var body: String

    /// The last version known to be in the store (the base for the next save and for conflict checks).
    private(set) var base: Prompt
    private(set) var status: SaveStatus = .saved
    /// Why the last save failed, while `status == .failed`.
    private(set) var failure: StudioErrorPresentation?
    /// The stored version that someone else saved first, while a conflict is unresolved.
    private(set) var conflict: Prompt?

    @ObservationIgnored private let model: PromptsModel
    @ObservationIgnored private let debounce: Duration
    @ObservationIgnored private var scheduled: Task<Void, Never>?
    @ObservationIgnored private var isSaving = false
    @ObservationIgnored private var saveAgain = false

    init(prompt: Prompt, model: PromptsModel, debounce: Duration = .seconds(1)) {
        self.model = model
        self.debounce = debounce
        self.base = prompt
        self.title = prompt.title
        self.summary = prompt.summary
        self.categoryText = prompt.category ?? ""
        self.body = prompt.body
    }

    // MARK: - Derived

    var promptID: PromptID { base.id }

    var isTitleMissing: Bool { PromptInput.isTitleMissing(title) }

    /// What would be submitted right now.
    var submittedDraft: PromptDraft {
        PromptDraft(
            title: Self.trimmed(PromptInput.singleLine(title)),
            summary: Self.trimmed(summary),
            category: PromptInput.category(from: categoryText),
            body: body)
    }

    /// True when the working copy differs from what is stored.
    var isDirty: Bool {
        submittedDraft != PromptDraft(
            title: base.title, summary: base.summary, category: base.category, body: base.body)
    }

    /// The working copy as plain text, for "Copy mine" when resolving a conflict.
    var textForClipboard: String {
        [title, summary, body].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    // MARK: - Editing

    /// Call after any field changes. Cleans single-line fields, then schedules a save.
    func noteEdit() {
        let cleanTitle = PromptInput.singleLine(title)
        if cleanTitle != title { title = cleanTitle }
        let cleanCategory = PromptInput.singleLine(categoryText)
        if cleanCategory != categoryText { categoryText = cleanCategory }

        scheduled?.cancel()
        guard conflict == nil else { return }          // resolve first; the text stays safe
        guard isDirty else {
            status = .saved
            failure = nil
            return
        }
        guard !isTitleMissing else {
            status = .titleRequired
            return
        }
        status = .unsaved
        schedule(after: debounce)
    }

    /// Saves now (selection change, window close, app deactivation). Waits for a save already in
    /// flight, then saves whatever is left.
    func flush() async {
        scheduled?.cancel()
        var waited = 0
        while isSaving && waited < 400 {
            try? await Task.sleep(for: .milliseconds(5))
            waited += 1
        }
        await save()
    }

    /// Tries again after a failure (for example a "Try Again" button).
    func retry() async {
        guard conflict == nil else { return }
        scheduled?.cancel()
        await save()
    }

    // MARK: - Conflict resolution

    /// Resubmits the user's version on top of the one someone else saved.
    func keepMine() async {
        guard let current = conflict else { return }
        base = current
        conflict = nil
        failure = nil
        status = isDirty ? .unsaved : .saved
        scheduled?.cancel()
        await save()
    }

    /// Discards the user's version in favour of the stored one.
    func takeTheirs() {
        guard let current = conflict else { return }
        scheduled?.cancel()
        apply(current)
        conflict = nil
        failure = nil
        status = .saved
    }

    /// Takes a newer stored version (saved from another window, say) ONLY if the user has typed
    /// nothing. Typed text is never replaced; a later save then surfaces the conflict instead.
    func adoptExternal(_ prompt: Prompt) {
        guard prompt.id == base.id, prompt.revision != base.revision else { return }
        guard !isDirty, !isSaving, conflict == nil else { return }
        apply(prompt)
        status = .saved
    }

    // MARK: - Saving

    func save() async {
        // Never cancel `scheduled` here: when the debounce timer calls save(), that task IS the caller,
        // and cancelling it would make the store call throw CancellationError. Callers that are not the
        // timer cancel it themselves first.
        guard conflict == nil, isDirty, !isTitleMissing else { return }
        if isSaving {
            saveAgain = true
            return
        }

        isSaving = true
        status = .saving
        let outcome = await model.save(base, with: submittedDraft)
        isSaving = false

        switch outcome {
        case .saved(let updated):
            base = updated
            failure = nil
            status = isDirty ? .unsaved : .saved
        case .conflict(let current):
            conflict = current
            failure = StudioErrorPresentation(.conflict(currentPrompt: current))
            status = .failed
        case .failed(let presentation):
            failure = presentation
            status = .failed
        case .readOnly:
            failure = .readOnly
            status = .failed
        case .busy:
            status = .unsaved
            schedule(after: .milliseconds(250))
            return
        }

        let wantsAnother = saveAgain
        saveAgain = false
        if (wantsAnother || status == .unsaved), conflict == nil, status != .failed {
            if isDirty, !isTitleMissing {
                schedule(after: debounce)
            } else if !isDirty {
                status = .saved
            }
        }
    }

    // MARK: - Internals

    private func schedule(after delay: Duration) {
        scheduled?.cancel()
        scheduled = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.scheduled = nil          // this task is now running the save; nothing may cancel it
            await self.save()
        }
    }

    private func apply(_ prompt: Prompt) {
        base = prompt
        title = prompt.title
        summary = prompt.summary
        categoryText = prompt.category ?? ""
        body = prompt.body
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
