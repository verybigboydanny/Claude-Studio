import Foundation
import CryptoKit

// Studio-owned prompt storage (prompts.json). Never written into Claude or profile folders.

struct StoredPrompt: Codable, Sendable, Equatable {
    var id: String
    /// "global" or "profile:<ProfileID.rawValue>".
    var scopeKey: String
    var title: String
    var summary: String
    var category: String?
    var body: String
    var createdAt: Date
    var modifiedAt: Date
}

struct TrashEntry: Codable, Sendable, Equatable {
    var prompt: StoredPrompt
    var deletedAt: Date
    /// Position in the scope's order when it was deleted.
    var originalIndex: Int
    /// The profile's display name when the prompt was deleted.
    var originalProfileName: String?
}

struct PromptsPayload: Codable, Sendable, Equatable {
    /// Live (non-trashed) prompts of every scope.
    var prompts: [StoredPrompt] = []
    /// Per scope key: ids of that scope's live prompts, in the user's order.
    var order: [String: [String]] = [:]
    var trash: [TrashEntry] = []
}

enum PromptScopeKey {
    static let global = "global"
    private static let profilePrefix = "profile:"

    static func key(for scope: PromptScope) -> String {
        switch scope {
        case .global: return global
        case .profile(let id): return profilePrefix + id.rawValue
        }
    }

    static func scope(for key: String) -> PromptScope {
        if key.hasPrefix(profilePrefix) {
            return .profile(ProfileID(rawValue: String(key.dropFirst(profilePrefix.count))))
        }
        return .global
    }

    static func profileID(of key: String) -> ProfileID? {
        key.hasPrefix(profilePrefix) ? ProfileID(rawValue: String(key.dropFirst(profilePrefix.count))) : nil
    }
}

enum PromptRevision {
    /// SHA-256 over a length-prefixed canonical encoding of the content and the scope.
    static func compute(for prompt: StoredPrompt) -> Revision {
        var hasher = SHA256()
        for field in [prompt.scopeKey, prompt.title, prompt.summary, prompt.category ?? "\u{0}none", prompt.body] {
            let bytes = Array(field.utf8)
            hasher.update(data: Data("\(bytes.count):".utf8))
            hasher.update(data: Data(bytes))
        }
        return Revision(rawValue: hasher.finalize().map { String(format: "%02x", $0) }.joined())
    }
}

extension StoredPrompt {
    var asPrompt: Prompt {
        Prompt(id: PromptID(rawValue: id), scope: PromptScopeKey.scope(for: scopeKey),
               title: title, summary: summary, category: category, body: body,
               createdAt: createdAt, modifiedAt: modifiedAt, revision: PromptRevision.compute(for: self))
    }

    func hasSameContent(as draft: PromptDraft) -> Bool {
        title == draft.title && summary == draft.summary && category == draft.category && body == draft.body
    }
}

enum CategoryKey {
    static func key(_ category: String) -> String { ProfileNameValidator.comparisonKey(category) }

    /// The spelling already used in `categories` for the same category, or `candidate` itself.
    static func canonicalSpelling(of candidate: String, among categories: [String]) -> String {
        let wanted = key(candidate)
        return categories.first { key($0) == wanted } ?? candidate
    }

    /// Distinct categories, first-seen spelling, sorted with a localized comparison.
    static func derived(from categories: [String?]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for case let category? in categories where !category.isEmpty {
            if seen.insert(key(category)).inserted { result.append(category) }
        }
        return result.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
