#if DEBUG
import Foundation

/// TEMPORARY fixtures for previews and tests. Never used by the shipping app.
///
/// Everything here is invented: names, paths, dates. Nothing is read from, or imitates the contents
/// of, any real profile file (Docs/Contracts/01 section 0). Native names carry a "Claude " prefix,
/// matching what the real launcher names look like; the UI shows `displayName` verbatim.
enum ProfileFixtures {
    static let referenceDate = Date(timeIntervalSince1970: 1_780_000_000)

    static func managed(
        _ slug: String, native: String, alias: String? = nil, running: Bool? = false, opened: Int? = 12
    ) -> Profile {
        Profile(
            id: ProfileID(rawValue: slug),
            kind: .managed,
            displayName: alias ?? native,
            nativeName: native,
            isAliased: alias != nil,
            details: ProfileDetails(
                location: URL(fileURLWithPath: "/Users/example/.claude-instances/\(slug)"),
                lastModified: referenceDate,
                lastOpened: referenceDate.addingTimeInterval(-3_600),
                openCount: opened,
                isRunning: running))
    }

    static let defaultInstance = Profile(
        id: ProfileID(rawValue: "default"),
        kind: .defaultInstance,
        displayName: "Claude",
        nativeName: "Claude",
        isAliased: false,
        details: ProfileDetails(lastOpened: referenceDate, openCount: 80, isRunning: true))

    /// Default instance plus three managed profiles; one is aliased and one is running.
    static var profiles: [Profile] {
        [
            defaultInstance,
            managed("design", native: "Claude Design", alias: "Design Studio", running: true),
            managed("research", native: "Claude Research"),
            managed("writing", native: "Claude Writing"),
        ]
    }
}
#endif
