# Nest: Security and privacy

## Permissions
- **Accessibility** (called Device Control and Data Access in macOS 27.0, System & App Protection Override in 27.3): to find which Dock icon is under the pointer, to pick "Remove from Dock" for an app you put in a folder (matched by exact name), and to take left clicks on a Dock icon while Nest covers it with an updated one, and to move a drop that lands on a Dock icon into the gap beside it (this posts mouse events, only at the end of a drag you started in Nest). It is a powerful permission, so: watch mouse events only, never keyboard; read only the Dock's elements; store nothing about them. Without it, Nest still works using drop-on-folder and the menu bar.
- Not sandboxed (it must edit Dock settings and write folder apps).

- The app switcher uses the same registration for Option-Tab or Command-Tab, and for Escape, the arrow keys, backtick, Q and H together with that key while it is open. It asks macOS whether Option or Command is still down, and nothing else about the keyboard.
- The switcher reads the titles of open windows through Accessibility, and asks macOS which apps are playing sound, only when it opens. Neither is stored, logged or sent, and Nest doesn't listen to the sound.
- Folder shortcuts use macOS's hot key registration, which needs no permission: macOS tells Nest when one of the chosen combinations is pressed and nothing else. There is no keyboard event tap or key monitor; Nest never reads typing. While you record a shortcut, the recorder reads keys sent to its own focused field.

- While something is dragged, Nest looks at what it is, to notice an app dropped on a Dock icon. Anything else is ignored and nothing is kept.
- "Hide open apps" starts an app through a private macOS call, without changing the app.

## Data
Folder list stored locally in `~/Library/Application Support/Nest`. No accounts, analytics or telemetry. Folder suggestions are worked out on your Mac, from the apps in the Dock and the category each names in its `Info.plist`. The only network call is the update check to GitHub.

## Protecting the Dock
- Back up the Dock settings before the first change and keep that original; also back up before each later change.
- While you edit a folder, automatic hiding is switched off through a private Dock call and then back on. Nest notes this on disk, so it is put right at the next launch if Nest crashes.
- "Restore my Dock" in Settings.
- Never write an empty or unparsable app list.

## Inputs
- `nest://` links can be sent by any app or web page: accept only `open` with an existing folder id. No paths, no commands.
- Accept only `.app` bundles as dropped items.
- Sanitize folder names before using them as file names.

## Release
Built with the hardened runtime, so other programs can't load code into Nest and borrow its Dock permission. No entitlements loosen it.

Not notarized (no paid Apple account). Signed with a self-made certificate, "Nest Local Signing", so the Dock permission survives updates; its private key stays in the maintainer's Keychain. Publish a SHA-256 for each zip. Users can build from source.

## Reporting
Open a GitHub issue, or use GitHub private vulnerability reporting.
