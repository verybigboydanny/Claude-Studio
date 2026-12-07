import Foundation
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#elseif canImport(ClaudeStudio)
@testable import ClaudeStudio
#endif

@Suite("Reorder")
struct ReorderTests {
    private let abcd = ["a", "b", "c", "d"]

    @Test func movesOneItemDownBeforeTheDestination() {
        // onMove semantics: the destination is an index in the ORIGINAL array.
        #expect(Reorder.move(abcd, fromOffsets: [0], toOffset: 3) == ["b", "c", "a", "d"])
        #expect(Reorder.move(abcd, fromOffsets: [0], toOffset: 4) == ["b", "c", "d", "a"])
    }

    @Test func movesOneItemUp() {
        #expect(Reorder.move(abcd, fromOffsets: [3], toOffset: 0) == ["d", "a", "b", "c"])
        #expect(Reorder.move(abcd, fromOffsets: [2], toOffset: 1) == ["a", "c", "b", "d"])
    }

    @Test func movesSeveralItemsTogetherKeepingTheirOrder() {
        #expect(Reorder.move(abcd, fromOffsets: [0, 2], toOffset: 4) == ["b", "d", "a", "c"])
        #expect(Reorder.move(abcd, fromOffsets: [1, 3], toOffset: 0) == ["b", "d", "a", "c"])
    }

    @Test func droppingAnItemOnItsOwnPositionChangesNothing() {
        #expect(Reorder.move(abcd, fromOffsets: [1], toOffset: 1) == abcd)
        #expect(Reorder.move(abcd, fromOffsets: [1], toOffset: 2) == abcd)
    }

    @Test func ignoresInvalidOffsetsAndClampsTheDestination() {
        #expect(Reorder.move(abcd, fromOffsets: [9], toOffset: 0) == abcd)
        #expect(Reorder.move(abcd, fromOffsets: [], toOffset: 2) == abcd)
        #expect(Reorder.move(abcd, fromOffsets: [0], toOffset: 99) == ["b", "c", "d", "a"])
        #expect(Reorder.move(abcd, fromOffsets: [3], toOffset: -5) == ["d", "a", "b", "c"])
    }

    @Test func neverLosesOrDuplicatesItems() {
        for from in abcd.indices {
            for to in 0...abcd.count {
                let result = Reorder.move(abcd, fromOffsets: [from], toOffset: to)
                #expect(result.sorted() == abcd, "from \(from) to \(to) gave \(result)")
            }
        }
    }

    @Test func moveUpAndDownSwapNeighbours() {
        let items = ["a", "b", "c"]
        #expect(Reorder.offsetForMovingUp(from: 0) == nil)
        #expect(Reorder.offsetForMovingDown(from: 2, count: 3) == nil)

        let up = Reorder.offsetForMovingUp(from: 1)!
        #expect(Reorder.move(items, fromOffsets: [1], toOffset: up) == ["b", "a", "c"])

        let down = Reorder.offsetForMovingDown(from: 1, count: 3)!
        #expect(Reorder.move(items, fromOffsets: [1], toOffset: down) == ["a", "c", "b"])
    }
}
