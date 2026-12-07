import Foundation

/// What the prompt list shows for a given scope content, search text and view mode. Pure, so the
/// searching and grouping rules are tested without any UI. Source: Docs/Contracts/02 section 4.
struct PromptListLayout: Equatable {
    /// One section in "Grouped by Category".
    struct Section: Identifiable, Equatable {
        /// `nil` is "Uncategorised".
        let category: String?
        let prompts: [Prompt]

        var id: String { category.map { "category:" + $0 } ?? "uncategorised" }
    }

    /// The matching prompts in the user's own order.
    let prompts: [Prompt]
    /// Grouped sections (empty in `.customOrder`). Empty sections are omitted.
    let sections: [Section]
    let mode: PromptViewMode
    /// True when a search is narrowing the list.
    let isFiltering: Bool

    var isEmpty: Bool { prompts.isEmpty }

    /// Reordering needs the whole list in view, so it is off while a search narrows it.
    var canReorder: Bool { !isFiltering }

    static func make(
        prompts: [Prompt], categories: [String], search: String, mode: PromptViewMode
    ) -> PromptListLayout {
        let terms = search.split(whereSeparator: \.isWhitespace).map(String.init)
        let matching = terms.isEmpty ? prompts : prompts.filter { prompt in
            terms.allSatisfy { Self.matches(prompt, term: $0) }
        }

        guard mode == .groupedByCategory else {
            return PromptListLayout(prompts: matching, sections: [], mode: mode, isFiltering: !terms.isEmpty)
        }

        // Category order follows the backend's (already sorted) list; anything not in it follows, then
        // Uncategorised last.
        var order = categories
        for prompt in matching {
            if let category = prompt.category, !order.contains(where: { Self.same($0, category) }) {
                order.append(category)
            }
        }

        var sections: [Section] = []
        for category in order {
            let members = matching.filter { $0.category.map { Self.same($0, category) } ?? false }
            if !members.isEmpty { sections.append(Section(category: category, prompts: members)) }
        }
        let uncategorised = matching.filter { $0.category == nil }
        if !uncategorised.isEmpty { sections.append(Section(category: nil, prompts: uncategorised)) }

        return PromptListLayout(prompts: matching, sections: sections, mode: mode, isFiltering: !terms.isEmpty)
    }

    // MARK: Matching

    /// Case- and diacritic-insensitive match in the title, description, category or text.
    private static func matches(_ prompt: Prompt, term: String) -> Bool {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let fields = [prompt.title, prompt.summary, prompt.category ?? "", prompt.body]
        return fields.contains { $0.range(of: term, options: options) != nil }
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
}
