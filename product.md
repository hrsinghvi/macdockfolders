# Nest: Product

## Problem
Since macOS 26 removed Launchpad, the Dock is where many people keep apps. With large icons it gets too long, and the Dock has no iPhone-style app folders.

## Users
First the author. Then any Mac user who wants a tidier Dock, especially iPhone users used to folders.

## Goals, in order
1. A tool the author uses daily.
2. Learn product architecture.
3. A strong open source project for GitHub and resume.
4. Money: $100 total counts as success.

## Competitors (checked 2026-12-29, prices change)
| App | What | Price seen |
|---|---|---|
| [DockNest](https://docknest.store/) | Dock folders | €14.99 |
| [TinyFolder](https://100xfounder.com/startup/tinyfolder/) | Dock folders | free tier, ~$21-30 |
| [DockPops](https://dockgroups.com/guides/dockgroups-vs-dockpops/) | Dock folders | free tier, ~$4-5 |
| [Screen Folders](https://screenfolders.delitx.dev/) | Desktop folders | $15 |
| [Launchie](https://www.launchie.app/press) | Launchpad replacement | free, $14.99 Pro |

## What makes Nest different
1. Drag one app onto another to make a folder (no competitor confirmed to do this; verify by trying them before claiming it).
2. A popup that looks like it came from Apple.
3. Open source and free to read, with no account or tracking.
4. Later: notification badges on folders.

## Scope
- **v1:** drag-merge, glass popup, jiggle editing, settings, menu bar toggle, restore Dock.
- **v1.1:** customization, update polish.
- **v2:** notification badges, auto-organize.

## Money
Free now. Decide pricing after the app works; leaning free plus a one-time purchase. Because the code is MIT, anyone can build it for free, so paid value would be convenience (ready-made builds) or donations.

## Launch plan
1. Use it daily for a week, fix what annoys.
2. README with a GIF of drag-merge, install steps including "Open Anyway".
3. GitHub Release.
4. Post the GIF: r/macapps, Show HN, Product Hunt.
5. Watch: GitHub stars, downloads per release, issues filed.

## Known limits
- Unnotarized: users must allow it in System Settings > Privacy & Security.
- Accessibility permission required for drag-merge.
- "Nest" is close to DockNest and Google Nest; rename before any paid launch if it causes confusion.
