import Foundation
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#endif

@Suite("PromptTextRules")
struct PromptTextRulesTests {
    private func rejection(_ body: () throws -> Void) -> PromptRejection? {
        if case .invalidPrompt(let reason)? = capturedError(body) { return reason }
        return nil
    }

    @Test func titleIsTrimmedAndSingleLine() throws {
        #expect(try PromptTextRules.singleLine("  Hello \n", field: .title, max: 200) == "Hello")
        #expect(rejection { _ = try PromptTextRules.singleLine("a\nb", field: .title, max: 200) } == .forbiddenCharacters(field: .title))
        #expect(rejection { _ = try PromptTextRules.singleLine("a\tb", field: .title, max: 200) } == .forbiddenCharacters(field: .title))
        #expect(rejection { _ = try PromptTextRules.singleLine("a\u{0}b", field: .title, max: 200) } == .forbiddenCharacters(field: .title))
    }

    @Test func emptyTitleIsRejectedButEmptyCategoryIsNot() throws {
        #expect(rejection { _ = try PromptTextRules.singleLine("  ", field: .title, max: 200) } == .emptyTitle)
        #expect(try PromptTextRules.singleLine("  ", field: .category, max: 64) == "")
    }

    @Test func lengthLimitsCountCharactersAfterTrimming() throws {
        let exact = String(repeating: "é", count: StudioLimits.promptTitleMax)
        #expect(try PromptTextRules.singleLine(" " + exact + " ", field: .title, max: StudioLimits.promptTitleMax) == exact)
        #expect(rejection { _ = try PromptTextRules.singleLine(exact + "x", field: .title, max: StudioLimits.promptTitleMax) }
                == .tooLong(field: .title, max: 200))
    }

    @Test func bodyKeepsTabsAndNewlinesAndIsNotTrimmed() throws {
        let text = "  \tindented\n\tline two\n\n"
        #expect(try PromptTextRules.multiLine(text, field: .body, max: 1_000, trim: false) == text)
    }

    @Test func lineEndingsAreNormalised() throws {
        #expect(try PromptTextRules.multiLine("a\r\nb\rc\nd", field: .body, max: 100, trim: false) == "a\nb\nc\nd")
    }

    @Test func nulOtherC0ControlsAndDeleteAreRejected() {
        for scalar in ["\u{0}", "\u{1}", "\u{8}", "\u{B}", "\u{C}", "\u{1B}", "\u{1F}", "\u{7F}"] {
            #expect(rejection { _ = try PromptTextRules.multiLine("x\(scalar)y", field: .body, max: 100, trim: false) }
                    == .forbiddenCharacters(field: .body), "\(scalar.unicodeScalars.first!.value)")
        }
    }

    @Test func summaryIsTrimmedAndBodyLimitIsMeasuredAfterNormalisation() throws {
        #expect(try PromptTextRules.multiLine("\n  note \n", field: .summary, max: 100, trim: true) == "note")
        // 50,000 CRLF pairs are 50,000 characters after normalisation (CRLF is one Character either way).
        let crlf = String(repeating: "\r\n", count: 50_000)
        #expect(try PromptTextRules.multiLine(crlf, field: .body, max: StudioLimits.promptBodyMax, trim: false).count == 50_000)
        let over = String(repeating: "x", count: StudioLimits.promptBodyMax + 1)
        #expect(rejection { _ = try PromptTextRules.multiLine(over, field: .body, max: StudioLimits.promptBodyMax, trim: false) }
                == .tooLong(field: .body, max: 100_000))
    }

    @Test func draftNormalisationAppliesEveryRule() throws {
        let draft = PromptDraft(title: "  Title ", summary: " s \r\n t ", category: "  Writing ", body: "  b\r\n")

        let result = try PromptTextRules.normalized(draft)

        #expect(result == PromptDraft(title: "Title", summary: "s \n t", category: "Writing", body: "  b\n"))
        #expect(try PromptTextRules.normalized(PromptDraft(title: "T", category: "  ", body: "")).category == nil)
        #expect(rejection { _ = try PromptTextRules.normalized(PromptDraft(title: "", body: "x")) } == .emptyTitle)
        #expect(rejection { _ = try PromptTextRules.normalized(PromptDraft(title: "T", category: "a\nb", body: "x")) }
                == .forbiddenCharacters(field: .category))
    }
}
