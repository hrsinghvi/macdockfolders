# Nest: Security and privacy

## Permissions
- **Accessibility** (called Device Control and Data Access in macOS 27.0, System & App Protection Override in 27.3): to find which Dock icon is under the pointer, to pick "Remove from Dock" for an app you put in a folder (matched by exact name), and to take left clicks on a Dock icon while Nest covers it with an updated one. It is a powerful permission, so: watch mouse events only, never keyboard; read only the Dock's elements; store nothing about them. Without it, Nest still works using drop-on-folder and the menu bar.
- Not sandboxed (it must edit Dock settings and write folder apps).

## Data
Folder list stored locally in `~/Library/Application Support/Nest`. No accounts, analytics or telemetry. The only network call is the update check to GitHub.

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
Not notarized (no paid Apple account). Signed with a self-made certificate, "Nest Local Signing", so the Dock permission survives updates; its private key stays in the maintainer's Keychain. Publish a SHA-256 for each zip. Users can build from source.

## Reporting
Open a GitHub issue, or use GitHub private vulnerability reporting.
