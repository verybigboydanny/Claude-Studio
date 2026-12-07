import Foundation
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#elseif canImport(ClaudeStudio)
@testable import ClaudeStudio
#endif

@Suite("StudioErrorPresentation")
struct StudioErrorPresentationTests {
    static let samplePrompt = Prompt(
        id: PromptID(rawValue: "p-1"), scope: .global, title: "Sample", summary: "", category: nil,
        body: "Body", createdAt: Date(timeIntervalSince1970: 0), modifiedAt: Date(timeIntervalSince1970: 0),
        revision: Revision(rawValue: "r1"))

    /// One instance of every `StudioError` case (and every nested reason), so a new case added to
    /// the contract without presentation wording fails the exhaustive switch below at compile time.
    static var allErrors: [StudioError] {
        [
            .notFound,
            .invalidName(reason: .empty),
            .invalidName(reason: .tooLong(max: 64)),
            .invalidName(reason: .forbiddenCharacters),
            .invalidPrompt(reason: .emptyTitle),
            .invalidPrompt(reason: .tooLong(field: .body, max: 100_000)),
            .invalidPrompt(reason: .forbiddenCharacters(field: .title)),
            .invalidPrompt(reason: .forbiddenCharacters(field: .body)),
            .nameConflict,
            .orderMismatch,
            .conflict(currentPrompt: samplePrompt),
            .originalScopeUnavailable,
            .permissionDenied(location: URL(fileURLWithPath: "/tmp/example")),
            .permissionDenied(location: nil),
            .storageUnavailable(underlying: "The folder is missing."),
            .storageUnavailable(underlying: ""),
            .schemaTooNew(found: 3, supported: 2),
            .backupFailed(reason: "Disk full."),
            .backupFailed(reason: ""),
            .lockedByRunningApp,
            .unsupportedFormat(reason: "Not JSON."),
            .unsupportedFormat(reason: ""),
            .unknown(message: "Odd failure."),
        ]
    }

    /// Compile-time guard: fails to build if `StudioError` gains a case this list does not cover.
    private static func coversEveryCase(_ error: StudioError) {
        switch error {
        case .notFound, .invalidName, .invalidPrompt, .nameConflict, .orderMismatch, .conflict,
             .originalScopeUnavailable, .permissionDenied, .storageUnavailable, .schemaTooNew,
             .backupFailed, .lockedByRunningApp, .unsupportedFormat, .unknown:
            break
        }
    }

    @Test func everyErrorHasATitleAndAMessage() {
        for error in Self.allErrors {
            let presentation = StudioErrorPresentation(error)
            #expect(!presentation.title.isEmpty, "empty title for \(error)")
            #expect(!presentation.message.isEmpty, "empty message for \(error)")
        }
    }

    @Test func wordingNeverImpliesPromptsAreAppliedToClaude() {
        let banned = ["applied", "synced", "installed", "deployed"]
        for error in Self.allErrors {
            let presentation = StudioErrorPresentation(error)
            let text = (presentation.title + " " + presentation.message).lowercased()
            for word in banned {
                #expect(!text.contains(word), "\"\(word)\" appears in the wording for \(error)")
            }
        }
    }

    @Test func recoveryActionsMatchTheContract() {
        #expect(StudioErrorPresentation(.orderMismatch).recovery == .reload)
        #expect(StudioErrorPresentation(.notFound).recovery == .reload)
        #expect(StudioErrorPresentation(.conflict(currentPrompt: Self.samplePrompt)).recovery == .resolveConflict)
        #expect(StudioErrorPresentation(.originalScopeUnavailable).recovery == .chooseScope)
        #expect(StudioErrorPresentation(.lockedByRunningApp).recovery == .retry)
        #expect(StudioErrorPresentation(.storageUnavailable(underlying: "x")).recovery == .retry)
        #expect(StudioErrorPresentation(.nameConflict).recovery == .none)
        #expect(StudioErrorPresentation(.schemaTooNew(found: 2, supported: 1)).recovery == .none)
    }

    @Test func forbiddenCharactersWordingDependsOnWhichNameWasRejected() {
        let alias = StudioErrorPresentation(.invalidName(reason: .forbiddenCharacters), nameKind: .profileAlias)
        let skill = StudioErrorPresentation(.invalidName(reason: .forbiddenCharacters), nameKind: .skillName)
        #expect(alias.message != skill.message)
        #expect(skill.message.contains("hyphens"))
    }

    @Test func tooLongNamesShowTheLimit() {
        let presentation = StudioErrorPresentation(.invalidName(reason: .tooLong(max: StudioLimits.profileNameMax)))
        #expect(presentation.message.contains("\(StudioLimits.profileNameMax)"))
    }

    @Test func summaryIsCalledDescriptionInTheUI() {
        let presentation = StudioErrorPresentation(.invalidPrompt(reason: .tooLong(field: .summary, max: 1_000)))
        #expect(presentation.title.lowercased().contains("description"))
        #expect(!presentation.title.lowercased().contains("summary"))
    }

    @Test func bodyControlCharacterAdviceMentionsTabsAndLineBreaksAreFine() {
        let body = StudioErrorPresentation(.invalidPrompt(reason: .forbiddenCharacters(field: .body)))
        let title = StudioErrorPresentation(.invalidPrompt(reason: .forbiddenCharacters(field: .title)))
        #expect(body.message.contains("Tabs and line breaks are fine"))
        #expect(!title.message.contains("Tabs"))
    }

    @Test func permissionDeniedShowsThePathWhenKnown() {
        let withPath = StudioErrorPresentation(.permissionDenied(location: URL(fileURLWithPath: "/tmp/example")))
        let withoutPath = StudioErrorPresentation(.permissionDenied(location: nil))
        #expect(withPath.message.contains("/tmp/example"))
        #expect(!withoutPath.message.contains("/tmp"))
    }
}
