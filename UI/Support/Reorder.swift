import Foundation

/// Pure reordering helper, so the logic is testable without SwiftUI.
///
/// Follows the contract of SwiftUI's `onMove`: `toOffset` is an index in the ORIGINAL array
/// (the position the items are dropped before), not in the array after removal.
enum Reorder {
    static func move<Element>(_ items: [Element], fromOffsets offsets: IndexSet, toOffset destination: Int) -> [Element] {
        let valid = offsets.filter { items.indices.contains($0) }
        guard !valid.isEmpty else { return items }
        let clampedDestination = min(max(destination, 0), items.count)

        let moving = valid.sorted().map { items[$0] }
        let removedBeforeDestination = valid.filter { $0 < clampedDestination }.count
        var remaining = items
        for index in valid.sorted(by: >) { remaining.remove(at: index) }

        remaining.insert(contentsOf: moving, at: clampedDestination - removedBeforeDestination)
        return remaining
    }

    /// Reorders only the members of one group (a category), leaving every other item exactly where it
    /// is, and returns the full list. `fromOffsets` and `toOffset` are indices within the group as
    /// displayed, which follows the flat order. Used by "Grouped by Category", where the backend
    /// still needs the whole flat order submitted.
    static func moveWithinGroup<Element>(
        _ all: [Element], where inGroup: (Element) -> Bool,
        fromOffsets offsets: IndexSet, toOffset destination: Int
    ) -> [Element] {
        let slots = all.indices.filter { inGroup(all[$0]) }
        let members = slots.map { all[$0] }
        let reordered = move(members, fromOffsets: offsets, toOffset: destination)
        var result = all
        for (slot, element) in zip(slots, reordered) { result[slot] = element }
        return result
    }

    /// The destination offset that moves the item at `index` one place up, or `nil` at the top.
    static func offsetForMovingUp(from index: Int) -> Int? {
        index > 0 ? index - 1 : nil
    }

    /// The destination offset that moves the item at `index` one place down, or `nil` at the bottom.
    /// (`onMove` semantics: dropping before the element after the next one.)
    static func offsetForMovingDown(from index: Int, count: Int) -> Int? {
        index < count - 1 ? index + 2 : nil
    }
}
