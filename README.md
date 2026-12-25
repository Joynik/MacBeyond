# MacBeyond

MacBeyond extends Finder and gives you quick access to macOS controls from the menu bar. Create
files, copy paths, and open folders in a terminal directly from Finder.

## Finder Services

In iCloud Drive or Google Drive, select files or folders and open **Services** in the context menu.
Choose a MacBeyond action. For **Paste Cut Item** or **Paste Symbolic Link**, select one destination
folder. **Create** is available only in the Finder extension menu. Select each command independently
in the Finder and Services columns. Cloud providers may restrict symbolic links.

## Keyboard and Finder tools

Use Finder settings to choose **Open In** applications, favorite folders, path formats, and optional
checksums. **Copy Hash** groups SHA-256 and the other enabled algorithms. **Tools** toggles hidden
files. Reopen MacBeyond to restore the menu item and open settings. Enable Return to open selections
and optionally record a rename key. File operations, shortcuts, and hidden file toggling may require
permission to control other apps. Open **Privacy & Security → System & App Protection Override** and
select **MacBeyond**. On macOS 27.3 or later, you can allow Finder alone for automatic renaming.
Global shortcuts require control of the entire Mac and all apps.

In Keyboard settings, choose a layout per app or remember the last layout used during this session.
Text paste shortcuts can swap plain and formatted paste. MacBeyond temporarily places plain text on
the clipboard and restores formatting if the clipboard has not changed. Exclude apps that handle
paste themselves.

In **Hotkeys**, choose **Check Shortcut…** and press a key or combination. MacBeyond shows the
assigned commands, where they work, and any missing permissions. The check does not save keystrokes.

## Menu bar

- Track checksums by file count and bytes processed. Cancel a calculation at any time. If the
  clipboard changes, copy the latest result before closing the menu.
- Stop a batch copy or move after the current item. Completed items stay at the destination. The
  byte count covers completed files and excludes folder contents.
- Choose **Keep Awake** for 15, 30, or 60 minutes, or until you turn it off. The menu shows the
  remaining time and lets you stop early. The display can still sleep.

## Install

Requires macOS 27 or later on Apple Silicon.

```sh
brew install --cask joynik/tap/macbeyond
```

## License

[MIT](LICENSE)
