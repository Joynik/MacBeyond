# Changelog

## Unreleased

## 0.3.2 — 2026-12-26

### Changed

- Homebrew can now quit and reopen a running MacBeyond when upgrading from 0.3.2 or later.

## 0.3.1 — 2026-12-26

### Fixed

- Open System & App Protection Override directly from permission buttons. Show Finder and global
  control separately on macOS 27.3 and later. Request Finder access without requiring global
  control.

## 0.3.0 — 2026-12-25

### Added

- Track file operations in the menu bar. Cancel checksums or stop a transfer after the current item.
  Copy a completed checksum manually if the clipboard has changed.
- Check a shortcut in Hotkeys to see its commands, scope, conflicts, and missing permissions.
- Keep the Mac awake for 15, 30, or 60 minutes. Check the remaining time or stop early.

### Fixed

- Preserve newer clipboard contents during delayed Finder commands. Reject files replaced while
  choosing a destination. Stop creating symbolic links when you cancel a name prompt.
- Detect conflicts with quit protection and overlapping gestures for layouts and the shortcut guide.
- Keep the last valid settings when configuration loading fails. Apply external edits on activation
  and preserve them when updating lists.
- Restore audio channels after a partial failure. Allow independent quick actions to run together.
- Report command timeouts even after a clean exit and avoid hanging on fast commands.

### Changed

- Reduce memory use for checksums and Finder menus. Reuse Git folder lookups within a selection.
- Move image processing and file checks out of input handlers. Save the shortcut guide delay when
  dragging ends.

## 0.2.1 — 2026-12-23

### Fixed

- Check all sources before a Finder transfer. Restore verified moves after a failure and report
  destinations that need attention.
- Reject stale Finder paste requests when the clipboard changes.
- Keep global shortcuts inactive while recording a new shortcut.
- Copy SHA-256 checksums for multiple files with a single shortcut.
- Limit terminal launcher runtime and output. Avoid incompatible display controls.

### Changed

- Reduce work during keyboard input and speed up selection inversion in large Finder folders.

## 0.2.0 — 2026-12-14

### Added

- Choose Finder actions and macOS Services independently. Open selections with chosen apps, toggle
  hidden files, copy paths in six formats and calculate eight optional checksums.
- Open Finder items with Return and assign a rename key. Add favorite folders to the menu bar and
  file transfer dialogs, with optional keyboard shortcuts.
- Paste plain text with configurable shortcuts and app exclusions. Select or remember a keyboard
  layout for each app.
- Restart Finder or Dock after confirmation.
- Choose one layout switching mode. Only the active mode controls indicators and menu actions.
- Manage additional keyboard layouts from the menu bar and optionally activate them when added.
- Request and check read and write access to iCloud Drive and Google Drive in Permissions.
- Invert the selection in Finder and copy names or paths one per line. Cut, copy, move and create
  symbolic links for multiple items.
- Optionally paste text and images into Finder as uniquely named TXT and PNG files with Command-V.
- Offer Finder actions in local iCloud Drive and Google Drive folders when Finder allows extensions.
- Optionally fill and restore windows with the green button and require two presses of Command-Q
  within one second to quit an app.
- Keep a bounded error log for MacBeyond and its Finder extension in
  `~/.config/macbeyond/errors.log`.
- Show the confirmed keyboard language in the center of the active display. Preview and adjust the
  indicator’s size, duration and background transparency in Keyboard settings.
- Optionally hide the macOS language indicator system-wide.

### Changed

- Group SHA-256 and all other checksums in the Copy Hash submenu in Finder.

### Fixed

- Preserve native icons for mounted drives in the Finder sidebar.
- Track hidden file toggles when Finder leaves its saved preference unchanged.
- Reopen MacBeyond to restore its menu item and open settings.

## 0.1.2 — 2026-12-12

### Fixed

- Expire Finder requests after a minute, retry temporary read failures and preserve newer clipboard
  contents during checksum calculation.
- Reject conflicting keyboard shortcuts and pass hidden Finder commands through to Finder.
- Check all audio channels before reporting mute and remember fallback volume levels across
  launches.
- Avoid blocking the menu during disk operations and report window management failures.
- Limit visible notification cleanup to visible items and clarify the English Finder shortcut help.
- Refresh system controls when menus open and check folder access without loading directory
  listings.

## 0.1.1 — 2026-12-07

### Changed

- Distribute MacBeyond as a DMG with an Applications shortcut.

## 0.1.0 — 2026-12-06

### Fixed

- Restore blue Settings sidebar icons and check folder access at startup.
- Give the settings title bar more height and a continuous background.
- Show the settings title and navigation in the native title bar.
- Bring Settings to the front when opened from the menu bar.
- Pass the selected preset from the Finder menu to MacBeyond when creating items.
- Keep folder access results when switching settings sections.
- Request access to all supported protected folders and connected external disks with one button.
- Show the Finder preset insertion line between rows.
- Show the macOS Accessibility prompt before opening System Settings.

### Changed

- Make Quick Actions more compact, show command icons, and separate applications from windows.
- Reorder Quick Actions groups and commands in Settings. Theme and audio commands now show what the
  next click will do.
- Store app settings in `~/.config/macbeyond/config.toml` and migrate existing preferences.
- Use a compact settings toolbar with sidebar and navigation controls.
- Keep a single Accessibility request button.
- Show Quick Actions directly in the menu bar menu, with Settings, About, and Quit under ⋯.

### Added

- Toggle Grayscale Mode and Night Shift from Quick Actions.
- Open Activity Monitor from Quick Actions and assign optional hotkeys to Quick Actions and Finder
  commands.
- Add Ukrainian localization for the app and Finder extension.
- Add configurable menu bar actions for system settings, cleaning, disks, notifications,
  applications, and windows.
- Show on-screen instructions for leaving keyboard or display cleaning with five Command presses.
- Add Finder actions to copy names and SHA-256, cut and paste, move, copy, and create symbolic
  links.
- Let the shortcut guide close on key release or when focus moves elsewhere.
- Show a compact guide to the active app’s menu shortcuts from Quick Actions or a configurable key.
- Add global keyboard layout switching with configurable shortcuts and press types.
- Copy absolute paths, select Terminal for macOS, and arrange or hide Finder menu commands.
- Open Finder folders and files in the preferred terminal: Warp, Rex, or cmux.
- System, light, and dark themes with optional Liquid Glass in Settings.
- MacBeyond menu bar app with launch-at-login settings.
- Eclipse icon for the app, menu bar, and Finder toolbar.
- Finder context and toolbar menus for creating folders and files, with configurable presets and
  icons.
- Searchable settings sidebar with grouped controls.
- Settings window Dock entry, visual permission status, and drag-to-reorder Finder presets.
- Permissions settings for Finder Sync, Accessibility, and protected folders.
- English and Russian localization with a language picker.
