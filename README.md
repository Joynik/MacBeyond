# MacBeyond

MacBeyond adds folder actions to Finder and runs in the macOS menu bar. It requires macOS 27 or
later on Apple Silicon.

## Build and open

Open `MacBeyond.xcodeproj` in Xcode and run the MacBeyond scheme. To regenerate the project after
changing its targets or file layout, run `xcodegen generate`.

1. Open **Permissions** from the MacBeyond menu bar icon. Enable the Finder extension in System
   Settings and grant Accessibility access for automatic renaming.
2. In Finder, choose **View → Customize Toolbar** and drag **MacBeyond** onto the toolbar.
3. Use **Create** from the toolbar button or right-click the background of a local folder. macOS
   checks permissions when MacBeyond writes to protected folders or external disks.

## Local signing

To keep the same macOS app identity across builds, set `CODE_SIGN_IDENTITY` in
`Config/Signing.local.xcconfig` to the fingerprint of an Apple Development certificate in your
keychain. List the available identities with `security find-identity -v -p codesigning`. Both
`mise run build` and `mise run build-release` use this configuration.

After switching from ad hoc signing, grant access once to the newly signed app. Keep the same
signing identity for later builds.

## Settings

App preferences are stored in `~/.config/macbeyond/config.toml`. MacBeyond imports older preferences
on first launch. macOS manages login items and system permissions.

**General** controls launch at login. **Finder** controls the Create menu and its presets. Each file
starts empty with the selected extension.

**Permissions** shows the Finder extension and Accessibility status and opens the relevant System
Settings pages.
