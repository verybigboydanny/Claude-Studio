import Foundation

/// The lifecycle of anything the UI loads from a store. Source: Docs/Contracts/04 section 2.
///
/// Every screen handles all four states plus "empty" (a `.loaded` value with nothing in it).
enum LoadState<Value> {
    case idle
    case loading
    case loaded(Value)
    case failed(StudioError)

    /// The loaded value, if any.
    var value: Value? {
        if case .loaded(let value) = self { return value }
        return nil
    }

    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }

    var error: StudioError? {
        if case .failed(let error) = self { return error }
        return nil
    }
}

extension LoadState: Sendable where Value: Sendable {}
