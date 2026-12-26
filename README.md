# <img src="Artwork/Point.png" alt="" width="48" align="center"> Copy Me Copy You

Press **⌘⇧V** to search text, code, links, images and Finder file references from your clipboard. History is encrypted on your Mac. Requires Apple silicon and macOS 15.4 or later.

[Benchmarks](#benchmarks) · [Installation](#install-locally) · [Shortcuts](#use-the-panel) · [Privacy](#privacy-and-limits)

<!-- release-link -->
**Mac download** · The first Developer ID signed and notarized installer is pending. [View GitHub releases](https://github.com/ptapayan9/copy-me-copy-you/releases)
<!-- /release-link -->

![Silver Point Dark clipboard with image preview](Evidence/Clipboard.png)

## Benchmarks

With **10,000 saved items**, the warm panel opened in **12.5–18.7 ms** at the median and used **21.3 MiB** while hidden before the first open. These measurements come from [build f429927](https://github.com/ptapayan9/copy-me-copy-you/commit/f429927b07c0cd4d6556c079743724213ee52690) on an Apple M4 Pro with 24 GiB of memory and macOS 26.7.1.

| Panel and process | Immediate input | Input after 80 ms |
| --- | ---: | ---: |
| First open, one sample per run | 118.5 ms | 136.6 ms |
| Warm open, median of 36 | 12.5 ms | 18.7 ms |
| Warm open, 95th percentile | 14.8 ms | 21.6 ms |
| Filter and redraw, median | 18.7 ms | 17.1 ms |
| Memory before opening | 21.25 MiB | 21.27 MiB |
| Memory after image use | 47.31 MiB | 46.22 MiB |
| Idle CPU before opening | 0.349% of one core | 0.352% of one core |

Panel timings cover the controller call, layout and AppKit display flush. Keyboard delivery, screen refresh and asynchronous image decoding can add time.

### What changed

Comparisons use this project's first working implementation of each operation. The two search datasets use synthetic data and the same queries for both versions.

| Operation | Earlier | Optimized | Result |
| --- | ---: | ---: | ---: |
| Fresh search, 10,000 rows | 102.8–106.6 µs | 61.5–62.4 µs | 1.65–1.73× faster |
| Cached search, 10,000 rows | 114.6–117.0 µs | 35.9–39.6 ns | 2,895–3,255× faster |
| Insert at the 10,000-item cap | 354.3 µs | 84.4 µs | 4.2× faster |
| Peak memory for a 56.25 MiB TIFF | 237.3 MiB | 127.6 MiB | 46% less memory |
| Restore that TIFF | 14.25 ms | 23.55 ms | 9.30 ms longer |

**The 1,000× gain applies only to cached lookups.** Four repeated queries reuse results until history changes. Fresh queries cycle through 20 keys. Both timings come from batches of 80 calls and exclude UI rendering. All 24 TIFF restores matched the original bytes.

**Capture limit.** Both runs recorded 20 of 20 writes spaced 40 ms apart. At 15 ms, they recorded 17 and 18. A new copy can overwrite the old one between checks.

[Full report and methods](Evidence/Results.md) · [Panel timings](Evidence/Panel.txt) · [Search data](Evidence/ShipmentSearch/summary.txt) · [Image data](Evidence/Images/summary.txt) · [Reproduce the tests](#build-and-verify)

## Install locally

Open the DMG, drag the app into **Applications**, then eject the installer and launch the copy in Applications. Opening the app on a read-only disk shows installation instructions before history can start.

Developers can [build locally](#build-and-verify) to create `build/Copy-Me-Copy-You.dmg` and a ZIP with a [Start Here guide](Setup.txt). Those builds use an ad hoc signature. Keep Gatekeeper enabled. See [release verification](RELEASING.md#check-a-public-download) for the public installer.

If Finder says the disk is in use, choose **Quit Copy Me Copy You** from the pointing-hand menu, eject the disk and reopen the app from Applications. You can use the installed app without keeping the disk mounted.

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
| ⌘P | Toggle pin |
| Backspace (⌫) | Delete the highlighted item when search is empty. Otherwise, edit the search text. |
| ⌘⌫ or the trash button | Delete the highlighted item even while searching |
| ⌘F, ⌘, or Esc | Focus search, open setup, dismiss |

Combine terms such as `app:terminal git`, `type:image today`, `type:code select`, `yesterday`, or `pinned:true`. Search covers text and source names. It does not run OCR. A new copy of an existing item moves it to the top without losing its pin.

Choose **Copy Image** or use a screenshot copied to the clipboard to keep actual image data. When available, the app keeps the chosen PNG, JPEG, HEIC, TIFF or GIF representation intact, with a smaller preview. An image URL is a link. A Finder file is a reference that depends on the original path. Only the first compatible representation of a copy is kept. Rich text formatting, multi-file archives and proprietary formats are outside this version.

## Privacy and limits

- The app uses a local SQLite database in `~/Library/Application Support/Copy Me Copy You`. CryptoKit encrypts content and summaries with AES-GCM. Contents larger than 1 MiB use individually authenticated chunks to limit memory during saves. The login Keychain holds a device-local key. Rebuilding an ad hoc signed app may require Keychain or Accessibility approval again.
- Timestamps, lengths, order, pin flags and keyed duplicate fingerprints remain visible in the database. Search summaries and transient previews exist in memory while running. Anyone with access to the unlocked session could see history.
- Known password managers, concealed, transient and auto-generated types are excluded. Source attribution is best effort. Ordinary unmarked credentials can be saved. **Pause Recording** before handling secrets. Resume skips the current clipboard.
- The default limits are 30 days, 10,000 entries, and 2 GiB of original payloads. The on-disk database, indexes and journal add overhead. Changing the limits can prune old entries. Pins consume capacity. When pins occupy the budget, new captures can fail. One copy can contain up to 8 MiB of text or 64 MiB of image data, with a 128 megapixel image limit.
- The panel shows up to 64 KiB of selected text. Copy restores the complete accepted item. History only covers clipboard changes observed while running. Very fast overwrites can be missed. Clearing history also removes pins, while leaving the current macOS clipboard and other clipboard histories alone.
- No cloud account, network lookup, telemetry, screen recording or input monitoring is used. The app requests [current Mac only](https://developer.apple.com/documentation/appkit/nspasteboard/contentsoptions/currenthostonly) when restoring an item. Other apps' original copies can still participate in Universal Clipboard.
- History uses owner-only file permissions. Recording stops on system sleep, display sleep and user session deactivation. The app waits for all three to clear, then skips the clipboard contents from the inactive period.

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
python3 Tests/DistributionChecks.py
```

GUI tests briefly show synthetic panels and register and release the shortcut. The tests use private pasteboards, generated keys and disposable databases. Run them in a graphical login session. They never approve permissions or inject keystrokes into another app.

- **Blood** owns the search algorithm, content classification, sensitive-copy rules, retention decisions, keyboard boundaries and paste safety policy. The compiler generates a native static library and C header.
- **Swift and AppKit** provide the application host, windows and menu, pasteboard, system hotkey, permission flow, scheduling, encrypted SQLite adapter and image rendering. Apple CryptoKit and Security handle encryption and key access.
- [Performance evidence and known gaps](Evidence/Results.md) · [Desktop wallpaper](Artwork/Silver-Point-Desktop.png) · [Icon](Artwork/Point.png) · [Built-in image generation prompts](Artwork/Prompts.md)
- [Maintainer guide for signing, notarization and GitHub releases](RELEASING.md)
