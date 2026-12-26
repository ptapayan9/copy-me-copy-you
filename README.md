# Copy Me Copy You

An Apple silicon menu bar clipboard manager for macOS 15.4 and later. Press **⌘⇧V** to search text, links, code, image data and Finder file references. Everything saved by this app stays on this Mac.

![Silver Point Dark clipboard with image preview](Evidence/Clipboard.png)

## Install locally

Open `build/Copy-Me-Copy-You.dmg`, drag the app to Applications, and launch it there. The ZIP includes the same app and a [Start Here guide](Setup.txt). This is a local, ad hoc signed build. A public release would require a Developer ID signature and Apple notarization. The app never grants itself permissions.

1. Select **Start history** to save future copies. If macOS requests clipboard access, choose **Always Allow** for background recording. If access is denied or set to ask every time, use **Open Settings** and **Check again**. The app may only appear in the system list [after the first prompt](https://developer.apple.com/documentation/appkit/nspasteboard/accessbehavior-swift.enum).
2. **Return** initially copies the chosen item. Use **⌘V** to paste. **Set up paste** is optional. It asks for event-posting access so Return can send ⌘V to the previous app. In **System Settings → Privacy & Security → Accessibility**, enable the installed copy, then choose **Check again**. If the app is missing, use the plus button to select it in Applications.
3. Optionally choose **Enable login**. Manage the app from the pointing-hand menu, even if the keyboard shortcut is already taken. Use the gear for retention, exclusions and shortcut preferences.

![First launch with permission choices](Evidence/Setup.png)

## Use the panel

| Control | Action |
| --- | --- |
| ⌘⇧V or menu bar | Show or dismiss history on the display with the pointer |
| Type, ↑, ↓, Tab or ⇧Tab | Search, move between results, or cycle categories |
| Return or double-click | Restore the full item and paste if enabled |
| ⌘Return | Prefer plain text or a file path |
| ⌘C | Copy the item without automatic paste, or copy selected text |
| ⌘1 through ⌘9 | Choose and restore a visible result by rank |
| ⌘P, ⌘⌫ | Toggle pin, delete item |
| ⌘F, ⌘, or Esc | Focus search, open setup, dismiss |

Combine terms such as `app:terminal git`, `type:image today`, `type:code select`, `yesterday`, or `pinned:true`. Search covers text and source names. It does not run OCR. A new copy of an existing item moves it to the top without losing its pin.

Choose **Copy Image** or use a screenshot copied to the clipboard to keep actual image data. When available, the app keeps the chosen PNG, JPEG, HEIC, TIFF or GIF representation intact, with a smaller preview. An image URL is a link. A Finder file is a reference that depends on the original path. Only the first compatible representation of a copy is kept. Rich text formatting, multi-file archives and proprietary formats are outside this version.

## Privacy and limits

- The app uses a local SQLite database in `~/Library/Application Support/Copy Me Copy You`. CryptoKit encrypts content and summaries with AES-GCM. Contents larger than 1 MiB use individually authenticated chunks to limit memory during saves. The login Keychain holds a device-local key. Rebuilding an ad hoc signed app may require Keychain or Accessibility approval again.
- Timestamps, lengths, order, pin flags and keyed duplicate fingerprints remain visible in the database. Search summaries and transient previews exist in memory while running. Anyone with access to the unlocked session could see history.
- Known password managers, concealed, transient and auto-generated types are excluded. Source attribution is best effort. Ordinary unmarked credentials can be saved. **Pause Recording** before handling secrets. Resume skips the current clipboard.
- The default limits are 30 days, 10,000 entries, and 2 GiB of original payloads. The on-disk database, indexes and journal add overhead. Changing the limits can prune old entries. Pins consume capacity. When pins occupy the budget, new captures can fail. One copy can contain up to 8 MiB of text or 64 MiB of image data, with a 128 megapixel image limit.
- The panel shows up to 64 KiB of selected text. Copy restores the complete accepted item. History only covers clipboard changes observed while running. Very fast overwrites can be missed. Clearing history also removes pins, while leaving the current macOS clipboard and other clipboard histories alone.
- No cloud account, network lookup, telemetry, screen recording or input monitoring is used. The system clipboard may separately participate in Apple's Universal Clipboard.

## Build and verify

Use the Apple silicon Blood 0.0.23 toolchain and a recent Xcode with a macOS SDK. The scripts find Blood under `~/.blood/bin`. There are no fetched package dependencies. Python 3 is used for benchmark reporting.

```sh
(cd Engine && ~/.blood/bin/blood test --release)
Scripts/compile checks
./build/Checks
./build/Checks --gui
./build/Checks --limits build/limits.csv
Scripts/benchmark build/search
Scripts/benchmark-images build/images
./build/Checks --gui --profile build/Immediate.csv
./build/Checks --gui --profile build/Paced.csv
Scripts/package --dmg
Scripts/verify-image
```

GUI tests briefly show synthetic panels and register and release the shortcut. The tests use private pasteboards, generated keys and disposable databases. Run them in a graphical login session. They never approve permissions or inject keystrokes into another app.

- **Blood** owns the search algorithm, content classification, sensitive-copy rules, retention decisions, keyboard boundaries and paste safety policy. The compiler generates a native static library and C header.
- **Swift and AppKit** provide the application host, windows and menu, pasteboard, system hotkey, permission flow, scheduling, encrypted SQLite adapter and image rendering. Apple CryptoKit and Security handle encryption and key access.
- [Performance evidence and known gaps](Evidence/Results.md) · [Desktop wallpaper](Artwork/Silver-Point-Desktop.png) · [Icon](Artwork/Point.png) · [Built-in image generation prompts](Artwork/Prompts.md)
