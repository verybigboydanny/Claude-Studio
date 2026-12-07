import Foundation

/// How the UI prepares text before submitting it, so a paste never causes an avoidable
/// `.invalidPrompt` error. Source: Docs/Contracts/02 section 2 (text rules) and section 10.
///
/// The backend stays the authority on validity (it trims, normalises line endings, and rejects what
/// it must). These helpers only remove what is certain to be rejected from single-line fields.
enum PromptInput {
    /// The title given to a freshly created prompt, so the entry is valid the moment it exists.
    static var defaultTitle: String { String(localized: "Untitled Prompt") }

    /// For the title and category, which are single line: turns line breaks and tabs into spaces
    /// and drops other control characters. Does not trim (the user may still be typing a space).
    static func singleLine(_ text: String) -> String {
        let unified = text.replacingOccurrences(of: "\r\n", with: "\n")
        var scalars = String.UnicodeScalarView()
        for scalar in unified.unicodeScalars {
            switch scalar {
            case "\t", "\n", "\r", "\u{0085}", "\u{2028}", "\u{2029}":
                scalars.append(" ")
            default:
                if scalar.properties.generalCategory == .control { continue }
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    /// A category as it should be submitted: single line, trimmed, and `nil` when empty.
    static func category(from text: String) -> String? {
        let cleaned = singleLine(text).trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    /// True when the title is empty after trimming (nothing will be submitted; the editor says so).
    static func isTitleMissing(_ title: String) -> Bool {
        singleLine(title).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
