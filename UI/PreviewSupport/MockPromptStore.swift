#if DEBUG
import Foundation
import Synchronization

/// TEMPORARY, for previews and tests only. It is never wired into the shipping app: the real store
/// comes from the backend's `StudioServices` in the composition root. Lives outside `Core/` and
/// `Backend/` by design (Docs/Contracts/04 section 6).
///
/// It follows the same rules as the real store so the UI is exercised against realistic answers:
/// required single-line titles, stale-revision conflicts, exact-set ordering, case-insensitive
/// categories with a canonical spelling, recoverable trash that restores to the original position,
/// and the skill-name rules. Failures, latency and external changes can be injected.
final class MockPromptStore: PromptStore, Sendable {
    enum Operation: Hashable, Sendable {
        case prompts, trash, create, update, move, setOrder, renameCategory
        case delete, restore, purge, exportPrompts, importPrompts, exportSkill
    }

    private struct TrashRecord: Sendable {
        var prompt: Prompt
        var deletedAt: Date
        var originalIndex: Int
    }

    private struct State: Sendable {
        var prompts: [Prompt]
        var trash: [TrashRecord] = []
        var knownProfiles: Set<ProfileID>
        var warnings: [StoreWarning]
        var forced: [Operation: StudioError] = [:]
        var calls: [Operation: Int] = [:]
        var latency: Duration = .zero
        var counter = 100
        var lastOrder: [PromptScope: [PromptID]] = [:]
        var importReport = ImportReport(added: [], skipped: [], failed: [])
        var exportedIDs: [[PromptID]] = []
        var continuations: [AsyncStream<StoreChange>.Continuation] = []
    }

    private let state: Mutex<State>

    init(
        prompts: [Prompt] = PromptFixtures.prompts,
        knownProfiles: Set<ProfileID> = [PromptFixtures.design, PromptFixtures.research],
        warnings: [StoreWarning] = []
    ) {
        state = Mutex(State(prompts: prompts, knownProfiles: knownProfiles, warnings: warnings))
    }

    // MARK: PromptStore: reading

    func prompts(in scope: PromptScope) async throws -> PromptSnapshot {
        try await begin(.prompts)
        return try state.withLock { s in
            try Self.requireScope(scope, in: s)
            let items = s.prompts.filter { $0.scope == scope }
            let trashedCategories = s.trash.map(\.prompt).filter { $0.scope == scope }.compactMap(\.category)
            return PromptSnapshot(
                prompts: items, categories: Self.categories(of: items.compactMap(\.category) + trashedCategories),
                warnings: s.warnings)
        }
    }

    func trashedPrompts() async throws -> TrashSnapshot {
        try await begin(.trash)
        return state.withLock { s in
            let items = s.trash.sorted { $0.deletedAt > $1.deletedAt }.map {
                TrashedPrompt(prompt: $0.prompt, deletedAt: $0.deletedAt, originalProfileName: nil)
            }
            return TrashSnapshot(items: items, warnings: s.warnings)
        }
    }

    // MARK: PromptStore: writing

    func createPrompt(_ draft: PromptDraft, in scope: PromptScope) async throws -> Prompt {
        try await begin(.create)
        return try state.withLock { s in
            try Self.requireScope(scope, in: s)
            let clean = try Self.normalize(draft, existing: s.prompts.filter { $0.scope == scope }.compactMap(\.category))
            s.counter += 1
            let now = Self.date(s.counter)
            let prompt = Prompt(
                id: PromptID(rawValue: "m\(s.counter)"), scope: scope, title: clean.title, summary: clean.summary,
                category: clean.category, body: clean.body, createdAt: now, modifiedAt: now,
                revision: Revision(rawValue: "r\(s.counter)"))
            s.prompts.append(prompt)
            return prompt
        }
    }

    func updatePrompt(_ id: PromptID, with draft: PromptDraft, expecting revision: Revision) async throws -> Prompt {
        try await begin(.update)
        return try state.withLock { s in
            guard let index = s.prompts.firstIndex(where: { $0.id == id }) else { throw StudioError.notFound }
            let current = s.prompts[index]
            guard current.revision == revision else { throw StudioError.conflict(currentPrompt: current) }
            let scopeCategories = s.prompts.filter { $0.scope == current.scope && $0.id != id }.compactMap(\.category)
            let clean = try Self.normalize(draft, existing: scopeCategories)
            if clean.title == current.title, clean.summary == current.summary,
               clean.category == current.category, clean.body == current.body {
                return current   // unchanged content keeps its revision
            }
            s.counter += 1
            var updated = current
            updated.title = clean.title
            updated.summary = clean.summary
            updated.category = clean.category
            updated.body = clean.body
            updated = Prompt(
                id: current.id, scope: current.scope, title: updated.title, summary: updated.summary,
                category: updated.category, body: updated.body, createdAt: current.createdAt,
                modifiedAt: Self.date(s.counter), revision: Revision(rawValue: "r\(s.counter)"))
            s.prompts[index] = updated
            return updated
        }
    }

    func movePrompt(_ id: PromptID, to scope: PromptScope, expecting revision: Revision) async throws -> Prompt {
        try await begin(.move)
        return try state.withLock { s in
            guard let index = s.prompts.firstIndex(where: { $0.id == id }) else { throw StudioError.notFound }
            let current = s.prompts[index]
            guard current.revision == revision else { throw StudioError.conflict(currentPrompt: current) }
            try Self.requireScope(scope, in: s)
            if current.scope == scope { return current }
            s.counter += 1
            let moved = Prompt(
                id: current.id, scope: scope, title: current.title, summary: current.summary,
                category: current.category, body: current.body, createdAt: current.createdAt,
                modifiedAt: Self.date(s.counter), revision: Revision(rawValue: "r\(s.counter)"))
            s.prompts.remove(at: index)
            s.prompts.append(moved)   // appended to the end of the target scope
            return moved
        }
    }

    func setPromptOrder(_ ids: [PromptID], in scope: PromptScope) async throws {
        try await begin(.setOrder)
        try state.withLock { s in
            try Self.requireScope(scope, in: s)
            let inScope = s.prompts.filter { $0.scope == scope }
            guard ids.count == inScope.count, Set(ids) == Set(inScope.map(\.id)) else {
                throw StudioError.orderMismatch
            }
            let byID = Dictionary(uniqueKeysWithValues: inScope.map { ($0.id, $0) })
            var queue = ids.compactMap { byID[$0] }.makeIterator()
            s.prompts = s.prompts.map { $0.scope == scope ? (queue.next() ?? $0) : $0 }
            s.lastOrder[scope] = ids
        }
    }

    func renameCategory(_ name: String, to newName: String?, in scope: PromptScope) async throws -> Int {
        try await begin(.renameCategory)
        return try state.withLock { s in
            try Self.requireScope(scope, in: s)
            let target = newName.flatMap { PromptInput.category(from: $0) }
            let canonical = target.flatMap { wanted in
                s.prompts.filter { $0.scope == scope }.compactMap(\.category)
                    .first { $0.caseInsensitiveCompare(wanted) == .orderedSame }
            } ?? target
            var changed = 0
            func rewrite(_ prompt: Prompt) -> Prompt {
                guard let category = prompt.category, prompt.scope == scope,
                      category.caseInsensitiveCompare(name) == .orderedSame else { return prompt }
                changed += 1
                return Prompt(
                    id: prompt.id, scope: prompt.scope, title: prompt.title, summary: prompt.summary,
                    category: canonical, body: prompt.body, createdAt: prompt.createdAt,
                    modifiedAt: prompt.modifiedAt, revision: Revision(rawValue: prompt.revision.rawValue + "c"))
            }
            s.prompts = s.prompts.map(rewrite)
            for index in s.trash.indices { s.trash[index].prompt = rewrite(s.trash[index].prompt) }
            return changed
        }
    }

    // MARK: PromptStore: trash

    func deletePrompt(_ id: PromptID) async throws -> TrashedPrompt {
        try await begin(.delete)
        return try state.withLock { s in
            guard let index = s.prompts.firstIndex(where: { $0.id == id }) else { throw StudioError.notFound }
            let prompt = s.prompts.remove(at: index)
            s.counter += 1
            let scopeIndex = s.prompts[..<min(index, s.prompts.count)].filter { $0.scope == prompt.scope }.count
            let deletedAt = Self.date(s.counter)
            s.trash.append(TrashRecord(prompt: prompt, deletedAt: deletedAt, originalIndex: scopeIndex))
            return TrashedPrompt(prompt: prompt, deletedAt: deletedAt, originalProfileName: nil)
        }
    }

    func restorePrompt(_ id: PromptID, to scope: PromptScope?) async throws -> Prompt {
        try await begin(.restore)
        return try state.withLock { s in
            guard let recordIndex = s.trash.firstIndex(where: { $0.prompt.id == id }) else { throw StudioError.notFound }
            let record = s.trash[recordIndex]
            let target = scope ?? record.prompt.scope
            if case .profile(let profileID) = target, !s.knownProfiles.contains(profileID) {
                throw scope == nil ? StudioError.originalScopeUnavailable : StudioError.notFound
            }
            var restored = record.prompt
            if target != restored.scope {
                restored = Prompt(
                    id: restored.id, scope: target, title: restored.title, summary: restored.summary,
                    category: restored.category, body: restored.body, createdAt: restored.createdAt,
                    modifiedAt: restored.modifiedAt, revision: restored.revision)
            }
            // Original position, clamped to the end of the scope.
            let scopeIndices = s.prompts.indices.filter { s.prompts[$0].scope == target }
            if record.originalIndex < scopeIndices.count {
                s.prompts.insert(restored, at: scopeIndices[record.originalIndex])
            } else {
                s.prompts.append(restored)
            }
            s.trash.remove(at: recordIndex)
            return restored
        }
    }

    func purgePrompts(_ ids: [PromptID]) async throws {
        try await begin(.purge)
        try state.withLock { s in
            let trashed = Set(s.trash.map(\.prompt.id))
            guard ids.allSatisfy({ trashed.contains($0) }) else { throw StudioError.notFound }   // all-or-nothing
            let removed = Set(ids)
            s.trash.removeAll { removed.contains($0.prompt.id) }
        }
    }

    // MARK: PromptStore: import and export

    func exportPrompts(_ ids: [PromptID], to destination: URL) async throws {
        try await begin(.exportPrompts)
        try state.withLock { s in
            let known = Set(s.prompts.map(\.id))
            guard ids.allSatisfy({ known.contains($0) }) else { throw StudioError.notFound }
            s.exportedIDs.append(ids)
        }
    }

    func importPrompts(from source: URL, into scope: PromptScope) async throws -> ImportReport {
        try await begin(.importPrompts)
        return try state.withLock { s in
            try Self.requireScope(scope, in: s)
            let report = s.importReport
            s.prompts.append(contentsOf: report.added.map {
                Prompt(
                    id: $0.id, scope: scope, title: $0.title, summary: $0.summary, category: $0.category,
                    body: $0.body, createdAt: $0.createdAt, modifiedAt: $0.modifiedAt, revision: $0.revision)
            })
            return report
        }
    }

    func exportSkillBundle(_ ids: [PromptID], skill: SkillSpec, to destination: URL) async throws -> SkillExportReport {
        try await begin(.exportSkill)
        try Self.validate(skill)
        return try state.withLock { s in
            let known = Set(s.prompts.map(\.id))
            guard !ids.isEmpty, ids.allSatisfy({ known.contains($0) }) else { throw StudioError.notFound }
            return SkillExportReport(
                destination: destination.appendingPathComponent("\(skill.name).zip"),
                skillFolderName: skill.name, promptCount: ids.count, byteCount: 2_048)
        }
    }

    func changes() -> AsyncStream<StoreChange> {
        let (stream, continuation) = AsyncStream.makeStream(of: StoreChange.self)
        state.withLock { $0.continuations.append(continuation) }
        return stream
    }

    // MARK: Test and preview controls

    func callCount(_ operation: Operation) -> Int { state.withLock { $0.calls[operation, default: 0] } }
    var currentPrompts: [Prompt] { state.withLock { $0.prompts } }
    var trashedIDs: [PromptID] { state.withLock { $0.trash.map(\.prompt.id) } }
    var exportedIDs: [[PromptID]] { state.withLock { $0.exportedIDs } }
    func lastSubmittedOrder(in scope: PromptScope) -> [PromptID]? { state.withLock { $0.lastOrder[scope] } }

    func setLatency(_ latency: Duration) { state.withLock { $0.latency = latency } }
    func setWarnings(_ warnings: [StoreWarning]) { state.withLock { $0.warnings = warnings } }
    func setImportReport(_ report: ImportReport) { state.withLock { $0.importReport = report } }
    func fail(_ operation: Operation, with error: StudioError?) { state.withLock { $0.forced[operation] = error } }

    /// Replaces a prompt as if another process saved it (bumps nothing; the caller supplies the revision).
    func replaceExternally(_ prompt: Prompt) {
        state.withLock { s in
            if let index = s.prompts.firstIndex(where: { $0.id == prompt.id }) { s.prompts[index] = prompt }
        }
    }

    /// Simulates a change made outside this process.
    func emit(_ change: StoreChange) {
        let continuations = state.withLock { $0.continuations }
        for continuation in continuations { continuation.yield(change) }
    }

    // MARK: Rules shared with the real store

    private func begin(_ operation: Operation) async throws {
        let (latency, forced) = state.withLock { s -> (Duration, StudioError?) in
            s.calls[operation, default: 0] += 1
            return (s.latency, s.forced[operation])
        }
        if latency > .zero { try await Task.sleep(for: latency) }
        if let forced { throw forced }
    }

    private static func date(_ counter: Int) -> Date {
        ProfileFixtures.referenceDate.addingTimeInterval(TimeInterval(counter))
    }

    private static func requireScope(_ scope: PromptScope, in state: State) throws {
        if case .profile(let id) = scope, !state.knownProfiles.contains(id) { throw StudioError.notFound }
    }

    private static func categories(of names: [String]) -> [String] {
        var seen: [String] = []
        for name in names where !seen.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            seen.append(name)
        }
        return seen.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private static func hasControl(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }

    private static func lineEndings(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    private static func normalize(_ draft: PromptDraft, existing categories: [String]) throws -> PromptDraft {
        if hasControl(draft.title) { throw StudioError.invalidPrompt(reason: .forbiddenCharacters(field: .title)) }
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty { throw StudioError.invalidPrompt(reason: .emptyTitle) }
        if title.count > StudioLimits.promptTitleMax {
            throw StudioError.invalidPrompt(reason: .tooLong(field: .title, max: StudioLimits.promptTitleMax))
        }
        let summary = lineEndings(draft.summary).trimmingCharacters(in: .whitespacesAndNewlines)
        if summary.count > StudioLimits.promptSummaryMax {
            throw StudioError.invalidPrompt(reason: .tooLong(field: .summary, max: StudioLimits.promptSummaryMax))
        }
        var category: String?
        if let raw = draft.category {
            if hasControl(raw) { throw StudioError.invalidPrompt(reason: .forbiddenCharacters(field: .category)) }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count > StudioLimits.promptCategoryMax {
                throw StudioError.invalidPrompt(reason: .tooLong(field: .category, max: StudioLimits.promptCategoryMax))
            }
            if !trimmed.isEmpty {
                category = categories.first { $0.caseInsensitiveCompare(trimmed) == .orderedSame } ?? trimmed
            }
        }
        let body = lineEndings(draft.body)
        if body.count > StudioLimits.promptBodyMax {
            throw StudioError.invalidPrompt(reason: .tooLong(field: .body, max: StudioLimits.promptBodyMax))
        }
        return PromptDraft(title: title, summary: summary, category: category, body: body)
    }

    /// The skill rules the backend documents: `[a-z0-9-]`, 1 to 64, no leading, trailing or double hyphen,
    /// no "claude" or "anthropic"; a description of 1 to 1,024 characters without angle brackets.
    private static func validate(_ skill: SkillSpec) throws {
        let name = skill.name
        if name.isEmpty { throw StudioError.invalidName(reason: .empty) }
        if name.count > StudioLimits.skillNameMax {
            throw StudioError.invalidName(reason: .tooLong(max: StudioLimits.skillNameMax))
        }
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-")
        let lowered = name.lowercased()
        if name.contains(where: { !allowed.contains($0) }) || name.hasPrefix("-") || name.hasSuffix("-")
            || name.contains("--") || lowered.contains("claude") || lowered.contains("anthropic") {
            throw StudioError.invalidName(reason: .forbiddenCharacters)
        }
        if skill.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw StudioError.invalidName(reason: .empty)
        }
        if skill.description.count > StudioLimits.skillDescriptionMax {
            throw StudioError.invalidName(reason: .tooLong(max: StudioLimits.skillDescriptionMax))
        }
        if skill.description.contains("<") || skill.description.contains(">") {
            throw StudioError.invalidName(reason: .forbiddenCharacters)
        }
    }
}
#endif
