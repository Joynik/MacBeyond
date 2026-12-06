# Changelog

## Unreleased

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

- Store app settings in `~/.config/macbeyond/config.toml` and migrate existing preferences.
- Use a compact settings toolbar with sidebar and navigation controls.
- Keep a single Accessibility request button.
- Provide Quick Actions, Settings, About, and Quit in the menu bar menu.

### Added

- Show a guide to the active app’s menu shortcuts while holding a configurable key.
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
