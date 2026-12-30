# Nest: Design

Status: approved. Date: 2026-12-29.

## Intent
Big Dock icons plus many apps makes the Dock too long. Nest puts iPhone-style app folders in the Apple Dock: drop one app on another, get a folder; click it, a Liquid Glass popup opens above it. Built first for the author's own use, open source, also a way to learn product architecture.

## Goals
- App folders in the real Apple Dock.
- Create by dragging: Dock icon onto Dock icon, Finder app onto Dock app, app onto an existing folder.
- Apps only, including Safari "Add to Dock" web apps.
- A popup that looks good. Ugly popups are why the author rejected Dock folders before.
- Native Swift/SwiftUI, built with Xcode, macOS 26+, following Apple's Liquid Glass design rules.

## Non-goals (v1)
Replacing the Dock, desktop folders, file or website folders, App Store release, Apple Developer account, payments.

## Anti-goals
Failure even if it "works": popup feels unlike Apple's; a user loses their Dock layout; dragging to reorder the Dock accidentally creates folders.

## Approaches
| Approach | Trade-off |
|---|---|
| **A. Apple Dock + generated folder apps (chosen)** | Keeps the real Dock, small build. Needs Accessibility permission, Dock restarts on change, drag-merge unproven. |
| B. Custom Dock replacement | Full control of animation and badges. Must rebuild Trash, running indicators, minimize. Far bigger. |
| C. Desktop folders (rejected early) | Easy to own the drag, but does not shorten the Dock. |

## Look
**Folder icon (Dock):** clear glass rounded-square tile, 2x2 mini icons (first four apps). A Dock icon made at runtime is a static image, so this is a translucent glass-style rendering, not live refraction.

**Popup:** real Liquid Glass (`glassEffect`), folder title on top, 2x2 grid with app names, 4 apps per page, page dots, pointer toward the folder. Follows light/dark and the system Liquid Glass setting. Works with the Dock at bottom, left or right.

```
          Work
   ╭───────────────╮
   │  [ ]     [ ]  │
   │  Jira   Conf  │
   │  [ ]     [ ]  │
   │  Mail   Drive │
   │      ● ○      │
   ╰───────▼───────╯
        [▦ Work]
```

## Behaviour
- **Merge:** both apps leave the Dock, the folder takes the target's position, the popup opens with a name field (ask the user; default "Folder").
- **Add:** drop an app on a folder.
- **Open:** click folder. Click an app to launch. Esc or click outside closes.
- **Edit:** long-press to jiggle; drag to reorder, including across pages; drag out to remove; click title to rename.
- **Removed app** returns to the Dock beside the folder (builder's call).
- **One app left:** folder dissolves into that app, as on iPhone (builder's call).
- Finder and Trash cannot be foldered.

## App surfaces
- **Settings window:** menu bar icon on/off, launch at login, version, check for updates, list of folders, "Restore my Dock", customization.
- **Menu bar item (toggleable):** folders list, new folder, settings, quit.
- With the menu bar icon off, opening Nest.app again shows Settings.
- Customization candidates (later): tint, grid size, popup size, animation speed.

## Architecture
| Unit | Job |
|---|---|
| `FolderStore` | Folders and their apps, JSON in Application Support. Source of truth. |
| `StubBuilder` | Writes `~/Applications/Nest/<Name>.app`: tiny launcher, ad-hoc signed, with a see-through custom icon (macOS puts its own tile behind translucent bundle icons). Click sends `nest://open?folder=<id>` to Nest. |
| `DockEditor` | Reads and writes `com.apple.dock` `persistent-apps`, backs it up, restarts the Dock. |
| `DragWatcher` | Global mouse monitor + Accessibility hit test on Dock items; reports "X dropped on Y". |
| `PopupController` | Non-activating panel positioned at the folder, hosting SwiftUI. |
| `SettingsUI` | Window and menu bar item. |

Folder apps declare they accept application bundles, so Finder drops onto a folder arrive as an open-file event. This is the fallback path if `DragWatcher` proves unreliable.

## Risk: test before building
Throwaway spike, in order:
1. Can we tell which Dock icon another was dropped on? The Dock shifts icons aside during a drag, so record positions at drag start.
2. Merge versus reorder: try requiring a short hover (~0.5 s) over the target; fallback is holding Option.
3. Does dropping a Finder app onto a generated folder app deliver the event?
4. How bad is the Dock restart blink?

If 1 or 2 fails: create folders by dropping onto a "New Folder" tile or from the menu bar, or revisit approach B.

## Updates and release
Check the GitHub Releases API and open the download page (no auto-updater). Ship a zip on GitHub Releases, signed with one stable self-signed certificate so the Accessibility permission survives updates. License: MIT (builder's call).

## Later
Notification badges, auto-organize by category.
