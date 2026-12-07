#!/bin/bash
# Runs the backend unit tests before (or without) the Xcode project.
#
# It builds a throw-away SwiftPM harness in a temp directory OUTSIDE the repository, copies
# Core/, Backend/ and Tests/BackendTests/ into it as ONE module (like the app target), and runs
# `swift test`. No Package.swift is added to the repo (owner decision: no Swift packages).
# The tests only use temporary directories; they never touch real Claude or Studio data.
#
# Usage: Scripts/run-backend-tests.sh [extra `swift test` arguments, e.g. --filter BackupService]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HARNESS="${TMPDIR:-/tmp}/claude-studio-backend-harness"

mkdir -p "$HARNESS/Sources/StudioApp" "$HARNESS/Tests/BackendTests"

cat > "$HARNESS/Package.swift" <<'EOF'
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StudioBackendHarness",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "StudioApp", path: "Sources/StudioApp"),
        .testTarget(name: "BackendTests", dependencies: ["StudioApp"], path: "Tests/BackendTests"),
    ]
)
EOF

sync_dir() { # source, destination
  if [ -d "$1" ]; then
    mkdir -p "$2"
    rsync -a --delete "$1/" "$2/"
  fi
}

sync_dir "$ROOT/Core" "$HARNESS/Sources/StudioApp/Core"
sync_dir "$ROOT/Backend" "$HARNESS/Sources/StudioApp/Backend"
sync_dir "$ROOT/Tests/BackendTests" "$HARNESS/Tests/BackendTests"

cd "$HARNESS"
swift test "$@"
