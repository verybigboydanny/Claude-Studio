#!/bin/bash
# Builds and tests the UI layer before (or without) the Xcode project. Owner: UI Engineer.
#
# Like Scripts/run-backend-tests.sh: a throw-away SwiftPM harness in a temp directory OUTSIDE the
# repository. It copies Core/ and UI/ (NOT Backend/) into ONE module, as the app target will be,
# and compiles with the macOS 15 deployment target and Swift 6 language mode. Compiling UI/ without
# Backend/ also proves the UI never depends on a backend type.
# No Package.swift is added to the repo (owner decision: no Swift packages).
#
# What this proves:  UI code compiles against Core/ with strict concurrency, and the unit tests in
#                    Tests/UITests pass.
# What it does NOT prove: how anything looks. Visual checks need the app target, previews or a run.
#
# Usage: Scripts/run-ui-checks.sh [extra `swift test` arguments, e.g. --filter StudioErrorPresentation]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HARNESS="${TMPDIR:-/tmp}/claude-studio-ui-harness"

mkdir -p "$HARNESS/Sources/StudioApp" "$HARNESS/Tests/UITests"

cat > "$HARNESS/Package.swift" <<'EOF'
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StudioUIHarness",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "StudioApp", path: "Sources/StudioApp"),
        .testTarget(name: "UITests", dependencies: ["StudioApp"], path: "Tests/UITests"),
    ]
)
EOF

sync_dir() { # source, destination
  if [ -d "$1" ]; then
    mkdir -p "$2"
    rsync -a --delete "$1/" "$2/"
  else
    rm -rf "$2"
  fi
}

sync_dir "$ROOT/Core" "$HARNESS/Sources/StudioApp/Core"
sync_dir "$ROOT/UI" "$HARNESS/Sources/StudioApp/UI"
sync_dir "$ROOT/Tests/UITests" "$HARNESS/Tests/UITests"

cd "$HARNESS"
swift test "$@"
