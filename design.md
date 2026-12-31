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
- **Menu bar item (toggleable):** folders list (click to open, drag to the Dock to pin or move), new folder, settings, quit.
- With the menu bar icon off, opening Nest.app again shows Settings.
- Customization candidates (later): tint, grid size, popup size, animation speed.

## Architecture
| Unit | Job |
|---|---|
| `FolderStore` | Folders and their apps, JSON in Application Support. Source of truth. |
| `StubBuilder` | Writes `~/Applications/Nest/<Name>.app`: tiny launcher, ad-hoc signed, with a see-through custom icon (macOS puts its own tile behind translucent bundle icons). Click sends `nest://open?folder=<id>` to Nest. |
| `DockEditor` | Reads and writes `com.apple.dock` `persistent-apps`, backs it up, restarts the Dock. |
| `DragWatcher`, `DragTracker`, `DockCover` | Follow a drag over live Dock icons, decide merge or reorder, preview the folder. |
| `DockSession`, `DockHiding`, `ClickTap` | Hold Dock changes back while folders are edited: keep the Dock on screen, cover icons that are out of date, take clicks on them. |
| `PopupController` | Non-activating panel positioned at the folder, hosting SwiftUI. |
| `SettingsView`, `MenuBarItem` | Settings window and menu bar item. |

Folder apps declare they accept application bundles, so Finder drops onto a folder arrive as an open-file event. This is the fallback path if `DragWatcher` proves unreliable.

## What we learned from the real Dock
Recorded on macOS 27.0.1 with magnification and auto-hide on.
- **Merge rule:** the Dock slides an icon aside as soon as the pointer enters it, and magnification moves the others. So each icon's frame is remembered from the moment the pointer enters it. Resting 0.5 s within the middle 60% of that frame, or of where the icon is now, merges; Option merges at once; anything else is a reorder. A folder preview appears when letting go would merge.
- **Dock restarts:** a Dock that is asked to quit saves its old list over ours if the last change was under about 2 seconds ago, which made folders vanish. It is killed instead (`killall -KILL`).
- **Popup position:** follows the icon's middle along the Dock every frame and never moves toward it, so magnification and auto-hide don't make it bob. From the menu bar it hangs from Nest's icon.
- **One restart, out of sight:** the Dock only learns of a change by restarting, which hides it and looks choppy. So changes wait until the popup is closed and the Dock is hidden (or, if it never hides, until the pointer leaves it). Until then the Dock is kept from hiding (`CoreDockSetAutoHideEnabled`, a private call; without it the Dock just hides as usual) and a cover with the new folder icon lies over the old one, animated by Core Animation.
- **Dragged app:** the Dock removes it itself, without a restart, when Nest picks "Remove from Dock" in its menu. The menu shows for a frame or two. Skipped for running apps, which keep their icon anyway.
- **Stale icons:** the Dock remembers an icon per entry, so a folder whose icon changed gets a new entry.
- **Opening speed:** starting a folder app takes about 0.1 s, so with permission Nest opens the popup itself on mouse up and ignores the folder app's request that follows.
- **Permission name:** Accessibility (macOS 26), Device Control and Data Access (27.0 to 27.2), System & App Protection Override (27.3). Without it, merging is off and the popup opens at the Dock where you last clicked.
- **Running apps** get their own Dock icon from macOS, even when they are in a folder. Another app's type can't be changed while it runs (tried on 27.0.1: `lsappinfo setinfo`, `TransformProcessType`), but it can be *started* as a background app with a private LaunchServices option (`_kLSOpenOptionUIElementLaunchKey`), without editing it and with System Integrity Protection on. Works on Apple's apps and Electron apps. Such an app has no menu bar and is not in Command-Tab, so this is a setting, off by default. It only affects apps opened from a folder.
- **Icons being dragged** are missing from the Dock's saved list until shortly after the drop, so never conclude from the list that an app is not pinned.

## Updates and release
Check the GitHub Releases API and open the download page (no auto-updater). Ship a zip on GitHub Releases, signed with one stable self-signed certificate so the Accessibility permission survives updates. License: MIT (builder's call).

## Later
Notification badges, auto-organize by category.
