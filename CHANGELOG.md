# Changelog

## Unreleased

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
