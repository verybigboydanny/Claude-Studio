import Foundation
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#endif

@Suite("Core contracts")
struct CoreContractTests {
    @Test func idsEncodeAsPlainStrings() throws {
        let encoder = JSONEncoder()
        #expect(String(decoding: try encoder.encode(ProfileID(rawValue: "webdesign")), as: UTF8.self) == "\"webdesign\"")
        #expect(String(decoding: try encoder.encode(PromptID(rawValue: "p-1")), as: UTF8.self) == "\"p-1\"")
        #expect(String(decoding: try encoder.encode(Revision(rawValue: "abc")), as: UTF8.self) == "\"abc\"")
        #expect(try JSONDecoder().decode(ProfileID.self, from: Data("\"x\"".utf8)) == ProfileID(rawValue: "x"))
    }

    @Test func defaultInstanceUsesSentinel() {
        #expect(ProfileID.defaultInstance.rawValue == "default")
    }

    @Test func promptScopeRoundTrips() throws {
        for scope in [PromptScope.global, .profile(ProfileID(rawValue: "claude1"))] {
            let data = try JSONEncoder().encode(scope)
            #expect(try JSONDecoder().decode(PromptScope.self, from: data) == scope)
        }
    }

    @Test func standardPathsMatchTheVerifiedLayout() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        let paths = StudioPaths.standard(home: home)

        #expect(paths.studioRoot.path == "/Users/someone/Library/Application Support/Claude Studio")
        #expect(paths.launchersDirectory.path == "/Users/someone/Applications")
        #expect(paths.instancesDirectory.path == "/Users/someone/.claude-instances")
        #expect(paths.defaultInstanceDirectory.path == "/Users/someone/Library/Application Support/Claude")
        #expect(paths.storeFiles.map(\.lastPathComponent) == ["profiles.json", "prompts.json", "skills.json", "preferences.json"])
        // Studio's store must never sit inside Claude's or Claude Profiles' folders.
        #expect(!paths.studioRoot.path.hasPrefix(paths.defaultInstanceDirectory.path + "/"))
        #expect(!paths.studioRoot.path.hasPrefix(paths.instancesDirectory.path + "/"))
        #expect(paths.studioRoot.path != paths.defaultInstanceDirectory.path)
    }

    @Test func limitsMatchPublishedContract() {
        #expect(StudioLimits.profileNameMax == 64)
        #expect(StudioLimits.promptTitleMax == 200)
        #expect(StudioLimits.promptBodyMax == 100_000)
        #expect(StudioLimits.importFileMaxBytes == 10 * 1_024 * 1_024)
    }
}
