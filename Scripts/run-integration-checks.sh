#!/bin/bash
# Integration checks: compiles Core/, Backend/, UI/, and App/ together into one module in a
# throw-away SwiftPM harness outside the repository and runs end-to-end tests of the UI models
# against real StudioServices.make(paths:) over a temporary directory only.
# Source: Docs/Contracts/10-integration-plan.md section 4 step 5.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HARNESS="${TMPDIR:-/tmp}/claude-studio-integration-harness"

mkdir -p "$HARNESS/Sources/StudioApp" "$HARNESS/Tests/IntegrationTests"

cat > "$HARNESS/Package.swift" <<'EOF'
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StudioIntegrationHarness",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "StudioApp", path: "Sources/StudioApp"),
        .testTarget(name: "IntegrationTests", dependencies: ["StudioApp"], path: "Tests/IntegrationTests"),
    ]
)
EOF

sync_dir() {
  if [ -d "$1" ]; then
    mkdir -p "$2"
    rsync -a --delete "$1/" "$2/"
  else
    rm -rf "$2"
  fi
}

sync_dir "$ROOT/Core" "$HARNESS/Sources/StudioApp/Core"
sync_dir "$ROOT/Backend" "$HARNESS/Sources/StudioApp/Backend"
sync_dir "$ROOT/UI" "$HARNESS/Sources/StudioApp/UI"
sync_dir "$ROOT/App" "$HARNESS/Sources/StudioApp/App"
# Library targets in SwiftPM cannot contain @main; ClaudeStudioApp.swift is verified by syntax/app builds.
rm -f "$HARNESS/Sources/StudioApp/App/ClaudeStudioApp.swift"

cat > "$HARNESS/Tests/IntegrationTests/IntegrationTests.swift" <<'EOF'
import Foundation
import Testing
@testable import StudioApp

@MainActor
@Suite("UI + Backend Integration")
struct IntegrationTests {
    @Test func profilesAndPromptsEndToEndInTempDirectory() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("claude-studio-int-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let paths = StudioPaths(
            studioRoot: tempRoot.appendingPathComponent("StudioSupport", isDirectory: true),
            launchersDirectory: tempRoot.appendingPathComponent("Applications", isDirectory: true),
            instancesDirectory: tempRoot.appendingPathComponent("Instances", isDirectory: true),
            defaultInstanceDirectory: tempRoot.appendingPathComponent("DefaultClaude", isDirectory: true)
        )
        try StudioServices.seedFixtureProfiles(in: paths, slugs: ["alpha", "beta"])

        let services = try StudioServices.make(paths: paths)
        let profilesModel = ProfilesModel(store: services.profiles)
        let promptsModel = PromptsModel(store: services.prompts)
        let skillsModel = SkillsModel(store: services.skills)

        await profilesModel.load()
        #expect(profilesModel.profiles.count == 3) // default + alpha + beta

        await skillsModel.load()
        let alpha = ProfileID(rawValue: "alpha")
        let skill = await skillsModel.create(draft: SkillDraft(
            name: "alpha-helper",
            description: "Helps alpha profile.",
            body: "Instructions.",
            profileIDs: [alpha]))
        #expect(skill != nil)
        #expect(skillsModel.skills(for: alpha).count == 1)

        await promptsModel.load(.global)
        let created = await promptsModel.create(in: .global, draft: PromptDraft(title: "Integration Prompt", body: "Hello"))
        #expect(created != nil)
        #expect(promptsModel.prompts(in: .global).count == 1)

        if let created {
            let deleted = await promptsModel.delete(created)
            #expect(deleted)
            #expect(promptsModel.prompts(in: .global).isEmpty)

            let restored = await promptsModel.undoDelete()
            #expect(restored?.id == created.id)
            #expect(promptsModel.prompts(in: .global).count == 1)
        }
    }
}
EOF

cd "$HARNESS"
swift test "$@"
