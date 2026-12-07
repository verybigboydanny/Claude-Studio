# Claude Studio

A native macOS app for organizing, launching, and monitoring multiple Claude Desktop profiles, prompts, and skills.

## Features

- **Profiles Gallery & Live Resource Monitor**: View all your profiles in a dark Liquid Glass grid with real-time CPU and memory sparklines, custom SF Symbol icons, and multi-select **Open** / **Quit** controls.
- **Isolated Profile Management**: Create new isolated profiles in `~/BigBoyClaudes` or import existing Claude / Claude Profiles instances without modifying the originals.
- **Skill Manager**: Create, edit, and assign reusable skills (`SKILL.md`) to specific profiles, with `.md` and `.zip` import/export.
- **Prompt Library**: Organize prompts per profile with custom ordering, category grouping, debounced autosave, conflict resolution, and recoverable trash.

## Requirements

- macOS 15.0 or later
- Xcode 26 or later (for building from source with Swift 6)

## Building

Open `Claude Studio.xcodeproj` in Xcode and build the `Claude Studio` scheme, or run:

```bash
xcodebuild -project "Claude Studio.xcodeproj" -scheme "Claude Studio" -configuration Release build
```
