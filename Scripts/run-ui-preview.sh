#!/bin/bash
# Builds and launches a RUNNABLE PREVIEW of Claude Studio's UI before the Xcode project exists.
#
# This is NOT the Xcode project and not the shipping app. It is a throw-away SwiftPM harness in a
# temp directory OUTSIDE the repository (owner decision: no Swift packages in the repo). It copies
# Core/, UI/ and Backend/ into one module (like the app target will be), adds a tiny composition root
# that stands in for App/, builds a real macOS .app bundle (ad-hoc signed) and opens it.
# Nothing in the repo is modified. Whatever UI/ contains at the moment is what you see.
#
# Modes (STUDIO_PREVIEW_MODE or the first argument):
#   mock      UI over the in-memory mock stores (default; invented profiles, never real data)
#   readonly  same, with the "read-only" banner shown
#   empty     same, with no profiles
#   seeded    UI over the REAL backend (StudioServices) running on a temporary fake Claude Profiles
#             layout. Nothing outside the system temp directory is read or written.
#
# Options:
#   --dark | --light    force dark or light appearance (default: follow the system)
#   --snapshot DIR      drive the app, save PNG screenshots of its windows into DIR, then quit
#   --no-launch         build only
#
# Usage: Scripts/run-ui-preview.sh [mock|readonly|empty|seeded] [--dark|--light] [--snapshot DIR] [--no-launch]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HARNESS="${TMPDIR:-/tmp}/claude-studio-preview-harness"
MODE="${STUDIO_PREVIEW_MODE:-mock}"
APPEARANCE=""
SNAPSHOT_DIR=""
LAUNCH=1

while [ $# -gt 0 ]; do
  case "$1" in
    mock|readonly|empty|seeded) MODE="$1" ;;
    --dark) APPEARANCE="dark" ;;
    --light) APPEARANCE="light" ;;
    --snapshot) shift; SNAPSHOT_DIR="$1" ;;
    --no-launch) LAUNCH=0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done

SRC="$HARNESS/Sources/ClaudeStudioPreview"
mkdir -p "$SRC"

cat > "$HARNESS/Package.swift" <<'EOF'
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClaudeStudioPreviewHarness",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "ClaudeStudioPreview", path: "Sources/ClaudeStudioPreview"),
    ]
)
EOF

for dir in Core UI Backend; do
  mkdir -p "$SRC/$dir"
  rsync -a --delete "$ROOT/$dir/" "$SRC/$dir/"
done

cat > "$SRC/PreviewMain.swift" <<'EOF'
import AppKit
import SwiftUI

// Composition root for the PREVIEW only. It stands in for App/ (owned by the UI Engineer) and lives
// outside the repository.

@MainActor
enum PreviewHolder {
    static var services: StudioServices?   // keeps the temporary store lock alive in "seeded" mode
    static var note = ""
}

@main
struct ClaudeStudioPreviewApp: App {
    @State private var profiles: ProfilesModel
    @State private var driver = SnapshotDriver()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        _profiles = State(initialValue: Self.makeModel())
    }

    var body: some Scene {
        WindowGroup("Claude Studio") {
            RootView(profiles: profiles)
                .frame(minWidth: 820, minHeight: 520)
                .onAppear {
                    switch ProcessInfo.processInfo.environment["STUDIO_PREVIEW_APPEARANCE"] {
                    case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
                    case "light": NSApp.appearance = NSAppearance(named: .aqua)
                    default: break
                    }
                    NSApp.activate(ignoringOtherApps: true)
                    driver.startIfNeeded()
                }
        }
        .defaultSize(width: 1100, height: 720)
        .commands { ProfileCommands() }
    }

    @MainActor
    private static func makeModel() -> ProfilesModel {
        let mode = ProcessInfo.processInfo.environment["STUDIO_PREVIEW_MODE"] ?? "mock"
        switch mode {
        case "readonly":
            return ProfilesModel(store: MockProfileStore(warnings: [StoreWarning(kind: .storeReadOnly, detail: "")]))
        case "empty":
            return ProfilesModel(store: MockProfileStore(profiles: []))
        case "seeded":
            do {
                let root = FileManager.default.temporaryDirectory
                    .appendingPathComponent("ClaudeStudioPreview-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
                let paths = StudioPaths(
                    studioRoot: root.appendingPathComponent("Support/Claude Studio", isDirectory: true),
                    launchersDirectory: root.appendingPathComponent("Applications", isDirectory: true),
                    instancesDirectory: root.appendingPathComponent(".claude-instances", isDirectory: true),
                    defaultInstanceDirectory: root.appendingPathComponent("Support/Claude", isDirectory: true))
                try StudioServices.seedFixtureProfiles(in: paths, slugs: ["design", "research", "writing", "personal"])
                let services = try StudioServices.make(paths: paths)
                PreviewHolder.services = services
                return ProfilesModel(store: services.profiles)
            } catch {
                print("PREVIEW: could not start the seeded backend (\(error)); falling back to mock data.")
                return ProfilesModel(store: MockProfileStore())
            }
        default:
            return ProfilesModel(store: MockProfileStore())
        }
    }
}

/// Drives the running app and saves PNGs of its own window. Only active with STUDIO_PREVIEW_SNAPSHOT_DIR.
@MainActor
final class SnapshotDriver {
    private var started = false

    func startIfNeeded() {
        guard !started, let path = ProcessInfo.processInfo.environment["STUDIO_PREVIEW_SNAPSHOT_DIR"] else { return }
        started = true
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        Task { await run(into: directory) }
    }

    private func run(into directory: URL) async {
        try? await Task.sleep(for: .seconds(3))
        let tag = ProcessInfo.processInfo.environment["STUDIO_PREVIEW_TAG"] ?? "preview"
        snapshot("\(tag)-01-initial", into: directory)

        if let window = mainWindow(), let table = findTable(in: window.contentView), table.numberOfRows > 0 {
            window.makeFirstResponder(table)
            for row in 0..<min(table.numberOfRows, 5) {
                table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                try? await Task.sleep(for: .milliseconds(900))
                snapshot("\(tag)-02-row\(row)", into: directory)
            }
            table.selectRowIndexes(IndexSet(integer: min(1, table.numberOfRows - 1)), byExtendingSelection: false)
            try? await Task.sleep(for: .milliseconds(600))
            performMenu("Profile", "Rename…")
            try? await Task.sleep(for: .milliseconds(900))
            snapshot("\(tag)-03-rename", into: directory)
        }
        if ProcessInfo.processInfo.environment["STUDIO_PREVIEW_QUIT_AFTER_SNAPSHOT"] == "1" {
            NSApp.terminate(nil)
        }
    }

    private func mainWindow() -> NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.contentView != nil && $0.frame.width > 400 }
    }

    private func snapshot(_ name: String, into directory: URL) {
        guard let window = mainWindow(), let content = window.contentView else { return }
        let target = content.superview ?? content   // the frame view includes the title bar and toolbar
        guard let rep = target.bitmapImageRepForCachingDisplay(in: target.bounds) else { return }
        target.cacheDisplay(in: target.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: directory.appendingPathComponent("\(name).png"))
            print("PREVIEW: saved \(name).png (\(Int(target.bounds.width))x\(Int(target.bounds.height)))")
        }
    }

    private func findTable(in view: NSView?) -> NSTableView? {
        guard let view else { return nil }
        if let table = view as? NSTableView { return table }
        for sub in view.subviews { if let found = findTable(in: sub) { return found } }
        return nil
    }

    private func performMenu(_ top: String, _ item: String) {
        guard let menu = NSApp.mainMenu, let topItem = menu.items.first(where: { $0.title == top }),
              let submenu = topItem.submenu, let index = submenu.items.firstIndex(where: { $0.title == item }) else {
            print("PREVIEW: menu item \(top) > \(item) not found")
            return
        }
        submenu.performActionForItem(at: index)
    }
}
EOF

cd "$HARNESS"
swift build -c debug 2>&1 | grep -E "error|warning: unre|Compiling|Build complete" | grep -v "^\[" | tail -15

BIN="$(swift build -c debug --show-bin-path)/ClaudeStudioPreview"
APP="$HARNESS/Claude Studio Preview.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/ClaudeStudioPreview"
cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>ClaudeStudioPreview</string>
  <key>CFBundleIdentifier</key><string>local.claude-studio.preview</string>
  <key>CFBundleName</key><string>Claude Studio Preview</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
EOF
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Built: $APP (mode: $MODE)"

[ "$LAUNCH" = "1" ] || exit 0

export STUDIO_PREVIEW_MODE="$MODE"
[ -n "$APPEARANCE" ] && export STUDIO_PREVIEW_APPEARANCE="$APPEARANCE"
if [ -n "$SNAPSHOT_DIR" ]; then
  export STUDIO_PREVIEW_SNAPSHOT_DIR="$SNAPSHOT_DIR" STUDIO_PREVIEW_QUIT_AFTER_SNAPSHOT=1
  export STUDIO_PREVIEW_TAG="${MODE}${APPEARANCE:+-$APPEARANCE}"
  "$APP/Contents/MacOS/ClaudeStudioPreview"
else
  open -n "$APP" --env "STUDIO_PREVIEW_MODE=$MODE" ${APPEARANCE:+--env "STUDIO_PREVIEW_APPEARANCE=$APPEARANCE"}
fi
