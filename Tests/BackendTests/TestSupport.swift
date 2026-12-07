import Foundation
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#endif
// When the Xcode project exists, add its module here, e.g.:
// #if canImport(ClaudeStudio) @testable import ClaudeStudio #endif

/// A throw-away directory under the system temp folder. Tests never touch real user data.
struct TempDir {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClaudeStudioTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func remove() {
        // Restore permissions first so removal works after permission tests.
        if let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) {
            for case let item as URL in enumerator {
                try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: item.path)
            }
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        try? FileManager.default.removeItem(at: url)
    }

    func path(_ components: String...) -> URL {
        components.reduce(url) { $0.appendingPathComponent($1) }
    }

    /// Standard layout rooted in this temp directory.
    var studioPaths: StudioPaths {
        StudioPaths(
            studioRoot: path("Support", "Claude Studio"),
            launchersDirectory: path("Applications"),
            instancesDirectory: path(".claude-instances"),
            defaultInstanceDirectory: path("Support", "Claude"))
    }
}

/// Deterministic clock for retention and naming tests.
final class ManualClock: StudioClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date = Date(timeIntervalSince1970: 1_800_000_000)) { current = start }

    func now() -> Date {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    func advance(_ seconds: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        current = current.addingTimeInterval(seconds)
    }
}

struct TestPayload: Codable, Sendable, Equatable {
    var items: [String]
}

/// Returns the `StudioError` thrown by `body`, or `nil` if nothing (or another error) was thrown.
func capturedError(_ body: () throws -> Void) -> StudioError? {
    do { try body() } catch let error as StudioError { return error } catch { return nil }
    return nil
}

func capturedError(_ body: () async throws -> Void) async -> StudioError? {
    do { try await body() } catch let error as StudioError { return error } catch { return nil }
    return nil
}

func fileNames(in directory: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
}
