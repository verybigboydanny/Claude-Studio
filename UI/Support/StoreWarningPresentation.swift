import Foundation

/// Plain-language presentation of a `StoreWarning`: recoverable problems that still returned data.
///
/// Wording lives here, not in the backend (Docs/Contracts/03 section 5). `detail` is backend-supplied
/// facts and never contains secrets.
struct StoreWarningPresentation: Equatable {
    let title: String
    let message: String
    let systemImage: String

    init(_ warning: StoreWarning) {
        switch warning.kind {
        case .orderReset:
            title = String(localized: "Your custom order was reset")
            message = String(localized: "The saved order could not be read, so items are in the default order. Nothing was lost.")
            systemImage = "arrow.uturn.backward.circle"
        case .itemSkipped:
            title = String(localized: "Something could not be read")
            message = warning.detail
            systemImage = "exclamationmark.triangle"
        case .orphanDataDirectory:
            title = String(localized: "A profile folder is not listed")
            message = String(localized: "It has no launcher, so Claude Studio is not showing it as a profile. \(warning.detail)")
            systemImage = "questionmark.folder"
        case .profileRecycled:
            title = String(localized: "A profile was recreated")
            message = String(localized: "A profile with the same identifier was created again. Its name and position were kept.")
            systemImage = "arrow.triangle.2.circlepath"
        case .recoveredFromInterruptedOperation:
            title = String(localized: "Claude Studio recovered its data")
            message = String(localized: "A previous save was interrupted, so a safety copy was restored. \(warning.detail)")
            systemImage = "checkmark.shield"
        case .storeReadOnly:
            title = String(localized: "Claude Studio is open elsewhere")
            message = String(localized: "Editing is turned off here because another copy of Claude Studio is using your data.")
            systemImage = "lock"
        case .other:
            title = String(localized: "Notice")
            message = warning.detail
            systemImage = "info.circle"
        }
    }

    /// True when any warning means writes will fail, so the UI should disable editing up front.
    static func disablesEditing(_ warnings: [StoreWarning]) -> Bool {
        warnings.contains { $0.kind == .storeReadOnly }
    }
}
