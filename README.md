<p align="center"><img src="assets/icon.png" width="128" height="128" alt=""></p>
<h1 align="center">Nest</h1>
<p align="center">iPhone-style app folders for the Mac Dock.</p>

![Dragging Notes onto Reminders in the Dock turns them into a folder](assets/demo.gif)

Big Dock icons and lots of apps make for a very long Dock. Nest lets you drop one app on another to make a folder, right in the real Dock.

- **Drag to merge.** Hold an app over another until a glass folder forms, then let go. Works from the Dock and from Finder. Hold Option to merge at once.
- **A popup that belongs there.** Liquid Glass, centered on the folder, and it follows the icon as the Dock magnifies.
- **Edit like on iPhone.** Click and hold to make the apps wiggle, then rearrange them, drag them out or remove them. Click the name to rename the folder.
- **Back in one drag.** Took a folder off the Dock? Drag it back from the menu bar icon.
- **Works anywhere.** Dock at the bottom, left or right, hidden or not. Safari web apps can go in folders too.
- **Private.** No account and no tracking. The only thing Nest asks the internet is whether there is a new version, when you click Check for Updates.

## Install

You need macOS 26 or later.

1. Download the zip from the [latest release](https://github.com/hrsinghvi/macdockfolders/releases/latest), open it, and move Nest to Applications.
2. Open Nest. macOS blocks it, because Nest is not signed through Apple's paid developer program. Go to **System Settings > Privacy & Security**, scroll down, and click **Open Anyway**.
3. Click **Turn On** in Nest's window and switch Nest on in the list that opens. Nest needs this to see which Dock icon you are pointing at. It never reads your keyboard. macOS keeps renaming this permission:

   | macOS | Name in Privacy & Security |
   |---|---|
   | 26 | Accessibility |
   | 27.0 to 27.2 | Device Control and Data Access |
   | 27.3 and later | System & App Protection Override |

You would rather not trust a download? [Build it yourself](#build-from-source), or compare the zip with the SHA-256 in the release notes.

## Good to know

- An app that is open still shows in the Dock, even when it is in a folder. **Hide open apps from the Dock** in settings changes that for apps you open from a folder. While hidden, they have no menus at the top of the screen and are not in Command-Tab. Nest's own switcher has them too: press **Option-Tab**, or have it replace Command-Tab in settings. If Nest is force-quit while it does, Command-Tab stops working until you open Nest again or log out.
- Changing a folder restarts the Dock. Nest waits until you are done and the Dock is hidden. If your Dock never hides, it blinks once when you move away from it.

## Uninstall

In Nest's settings, click **Restore my Dock**. That puts back the Dock from before Nest and removes your folders. Then move Nest to the Trash.

## Build from source

You need Xcode 27.

```sh
git clone https://github.com/hrsinghvi/macdockfolders.git
cd macdockfolders
scripts/build.sh
open dist/Nest.app
```

`scripts/check.sh` runs the linter and the tests. There are no dependencies.

How it works: each folder is a tiny app, made on your Mac, that sits in the Dock like any other. Clicking it asks Nest to show the popup. [design.md](design.md) has the details, and [security.md](security.md) says what Nest can and can't touch.

## License

[MIT](LICENSE)
