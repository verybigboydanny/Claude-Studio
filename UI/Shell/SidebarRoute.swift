import Foundation

/// Where a window is pointed. Source: Docs/UI/app-shell-architecture.md section 2.
///
/// Only destinations that exist today have cases. Skills, MCP servers and the other future areas get a
/// case when their requirements are confirmed and the backend has verified the storage. Adding a case
/// makes every exhaustive `switch` over this type fail to compile until it is handled.
enum SidebarRoute: Hashable, Codable {
    /// Grid gallery of all profiles with resource monitors and Open/Quit controls.
    case gallery
    /// Studio-managed skills that can be assigned to specific Claude profiles.
    case skills
    case profile(ProfileID)
    /// Prompts that were deleted and can still be restored.
    case recentlyDeleted

    /// A stable string for `@SceneStorage`, so a window reopens where it was.
    ///
    /// The profile id is only wrapped and unwrapped here, never interpreted.
    var storageValue: String {
        switch self {
        case .gallery: Self.galleryValue
        case .skills: Self.skillsValue
        case .profile(let id): Self.profilePrefix + id.rawValue
        case .recentlyDeleted: Self.deletedValue
        }
    }

    init?(storageValue: String) {
        switch storageValue {
        case Self.galleryValue:
            self = .gallery
        case Self.skillsValue:
            self = .skills
        case Self.deletedValue:
            self = .recentlyDeleted
        default:
            guard storageValue.hasPrefix(Self.profilePrefix) else { return nil }
            let raw = String(storageValue.dropFirst(Self.profilePrefix.count))
            guard !raw.isEmpty else { return nil }
            self = .profile(ProfileID(rawValue: raw))
        }
    }

    private static let profilePrefix = "profile:"
    private static let galleryValue = "gallery"
    private static let skillsValue = "skills"
    private static let deletedValue = "recently-deleted"
}
