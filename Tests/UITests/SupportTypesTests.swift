import Foundation
import SwiftUI
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#elseif canImport(ClaudeStudio)
@testable import ClaudeStudio
#endif

@Suite("UI support types")
struct SupportTypesTests {
    // MARK: LoadState

    @Test func loadStateExposesItsPayload() {
        let loaded: LoadState<[Int]> = .loaded([1, 2])
        #expect(loaded.value == [1, 2])
        #expect(loaded.isLoading == false)
        #expect(loaded.error == nil)

        let loading: LoadState<[Int]> = .loading
        #expect(loading.isLoading)
        #expect(loading.value == nil)

        let failed: LoadState<[Int]> = .failed(.notFound)
        #expect(failed.error == .notFound)
        #expect(failed.value == nil)

        let idle: LoadState<[Int]> = .idle
        #expect(idle.value == nil && idle.error == nil && !idle.isLoading)
    }

    // MARK: Store warnings

    @Test func everyWarningKindHasWording() {
        let kinds: [StoreWarning.Kind] = [
            .orderReset, .itemSkipped, .orphanDataDirectory, .profileRecycled,
            .recoveredFromInterruptedOperation, .storeReadOnly, .other,
        ]
        for kind in kinds {
            let presentation = StoreWarningPresentation(StoreWarning(kind: kind, detail: "Detail."))
            #expect(!presentation.title.isEmpty, "empty title for \(kind)")
            #expect(!presentation.message.isEmpty, "empty message for \(kind)")
            #expect(!presentation.systemImage.isEmpty, "empty symbol for \(kind)")
        }
    }

    @Test func onlyReadOnlyWarningsDisableEditing() {
        let readOnly = StoreWarning(kind: .storeReadOnly, detail: "")
        let other = StoreWarning(kind: .orderReset, detail: "")
        #expect(StoreWarningPresentation.disablesEditing([readOnly]))
        #expect(StoreWarningPresentation.disablesEditing([other, readOnly]))
        #expect(!StoreWarningPresentation.disablesEditing([other]))
        #expect(!StoreWarningPresentation.disablesEditing([]))
    }

    // MARK: Save status

    @Test func everySaveStatusHasATextAndASymbol() {
        let all: [SaveStatus] = [.saved, .saving, .unsaved, .failed, .titleRequired]
        for status in all {
            #expect(!status.text.isEmpty)
            #expect(!status.systemImage.isEmpty)
        }
        #expect(Set(all.map(\.text)).count == all.count, "each status needs distinct text")
    }

    // MARK: Tokens

    @Test func spacingTokensIncreaseOnAFourPointGrid() {
        let steps = [Spacing.xxs, Spacing.xs, Spacing.s, Spacing.m, Spacing.l, Spacing.xl, Spacing.xxl]
        #expect(steps == steps.sorted())
        #expect(Set(steps).count == steps.count)
        for step in steps.dropFirst() {   // xxs (2 pt) is the one deliberate half-step
            #expect(step.truncatingRemainder(dividingBy: 4) == 0, "\(step) is off the 4 pt grid")
        }
    }

    @Test func reduceMotionRemovesAnimations() {
        #expect(Motion.resolved(Motion.standard, reduceMotion: true) == nil)
        #expect(Motion.resolved(Motion.standard, reduceMotion: false) != nil)
    }
}
