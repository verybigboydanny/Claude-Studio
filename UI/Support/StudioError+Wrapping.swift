import Foundation

extension StudioError {
    /// Wraps any error thrown by a store into a `StudioError`, so the UI handles one closed type.
    ///
    /// Stores are contracted to throw `StudioError` only; anything else is a backend bug and is shown as
    /// `.unknown` rather than crashing or being swallowed. Cancellation is not an error and must be
    /// handled by the caller before wrapping.
    init(wrapping error: Error) {
        if let studioError = error as? StudioError {
            self = studioError
        } else {
            self = .unknown(message: error.localizedDescription)
        }
    }
}
