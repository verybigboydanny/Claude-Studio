import Foundation
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#endif

/// Optional read-only smoke test against the real machine layout. It is OFF by default so normal
/// test runs never look at real data. Enable with: STUDIO_REAL_LAYOUT_SMOKE=1 Scripts/run-backend-tests.sh
///
/// It only runs discovery (read-only): it reads launcher Info.plist files and `.profile-activity`,
/// writes nothing, never opens Studio's store, and prints names and counts only.
@Suite("Real layout smoke (opt-in)")
struct RealLayoutSmokeTests {
    static let enabled = ProcessInfo.processInfo.environment["STUDIO_REAL_LAYOUT_SMOKE"] == "1"

    @Test(.enabled(if: RealLayoutSmokeTests.enabled))
    func discoversRealProfilesReadOnly() throws {
        let result = try ProfileDiscoveryService(paths: .standard()).discover()

        print("SMOKE profiles=\(result.profiles.count) warnings=\(result.warnings.count)")
        for profile in result.profiles {
            print("SMOKE id=\(profile.id.rawValue) kind=\(profile.kind) name=\(profile.nativeName) "
                  + "hasData=\(profile.dataDirectory != nil) opens=\(profile.openCount.map(String.init) ?? "-")")
        }
        for warning in result.warnings {
            print("SMOKE warning kind=\(warning.kind) subject=\(warning.subject?.rawValue ?? "-")")
        }
        #expect(result.profiles.contains { $0.kind == .managed })
        #expect(result.profiles.first?.id == .defaultInstance)
    }

    @Test(.enabled(if: RealLayoutSmokeTests.enabled))
    func detectsRunningStateOnTheRealMachine() throws {
        let discovery = try ProfileDiscoveryService(paths: .standard()).discover()
        let running = RunningProfileDetector().runningProfileIDs(among: discovery.profiles)

        print("SMOKE running=\(running.map { $0.map(\.rawValue).sorted().joined(separator: ",") } ?? "unknown")")
        #expect(running != nil)
    }
}
