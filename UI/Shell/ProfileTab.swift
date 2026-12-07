import Foundation

/// The two panes of a profile. A new case is added here when a per-profile feature (Skills, MCP
/// servers, Configuration, Backup) is built and its requirements are confirmed; none is pre-created.
enum ProfileTab: String, Codable, CaseIterable, Identifiable {
    case overview
    case prompts
    case skills

    var id: String { rawValue }
}
