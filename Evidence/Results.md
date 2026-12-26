# Copy Me Copy You 0.1.0 · local performance report

These results and [recorded checksums](SHA256SUMS) describe the original local build at [f429927](https://github.com/ptapayan9/copy-me-copy-you/commit/f429927b07c0cd4d6556c079743724213ee52690). For downloaded releases, use the checksum attached to that specific release.

**Verdict.** Cached searches on an unchanged history exceeded 1,000× the speed of the first working version. A new query improved by 1.65–1.73×. Opening the entire panel took 12.5–18.7 ms warm in these trials. The 1,000× target did not hold for the app as a whole.

These are local measurements from 25–26 December 2026 on an Apple M4 Pro, 24 GiB, macOS 26.7.1, arm64. Blood 0.0.23 ran in release mode. Swift 6.4.4 compiled the host with optimization and whole-module optimization. The baseline is this project's own first working implementation for each operation. No comparison to CopyQ was made. The workload used synthetic data, generated images and private pasteboards.

## What opening the panel costs

Each run loaded 10,000 text records from encrypted SQLite and used the real application controller and AppKit windows in a test host. The host substitutes a private pasteboard, disposable defaults and a test key. The tests measure from the call to open through layout, display and Core Animation flush. Hardware shortcut delivery, compositor latency, display scanout and completion of asynchronous image decoding are outside this timing.

| Operation | First controller | Final, immediate input | Final, paced input |
| --- | ---: | ---: | ---: |
| Load 10,000 items, once | 93.9 ms | 100.4 ms | 95.2 ms |
| First open, once | 101.8 ms | 118.5 ms | 136.6 ms |
| Warm open, median | 17.12 ms | 12.51 ms | 18.71 ms |
| Warm open, p95 | 20.74 ms | 14.76 ms | 21.55 ms |
| Filter and redraw, median | 12.19 ms | 18.70 ms | 17.15 ms |
| Capture and fetch results, median | 28.15 ms | 22.46 ms | 22.38 ms |
| Reopen after 13 seconds, once | — | 39.92 ms | 41.61 ms |

There were 36 warm opens after three excluded opens. The same `git log` filter ran immediately or after an 80 ms pause. Capture and fetch used 12 distinct writes and ended when results arrived. The first controller used the immediate sequence. In that comparison, opening improved 1.37× and filter redraw slowed by 6.51 ms. Pace and the graphics system influence the timings. Treat single observations and differences between runs as directional.

Keeping the cleared panel ready helped the first open after 13 seconds. Earlier runs that discarded the whole window took [81.5 ms](Trials/ReleaseImmediate.csv) and [76.5 ms](Trials/ReleasePaced.csv). The hidden window is now discarded on sleep or memory pressure.

**What would 1,000× require?** Starting from the 17.115 ms warm median, the budget would be 17.115 microseconds. The measured layout, display and flush portion alone took 9.54–14.43 milliseconds at the median. Making search free cannot reach that budget on this measured path. For visible changes, the display reports up to 120 Hz. Under a fixed 120 Hz refresh model with input uniformly distributed between frames, the median wait for the next frame alone is 4.17 ms. This is a conditional bound for that display model. Individual keypresses can land close to a refresh, and other implementations can have different costs.

See [timings](Panel.txt), [first run](ControllerFirst.csv), [immediate input](FinalImmediate.csv), [paced input](FinalPaced.csv) and [the measurement code](../Tests/Profile.swift).

## Resource use and missed copies

| Process sample | Immediate | Paced |
| --- | ---: | ---: |
| Ready with 10,000 entries, hidden | 21.25 MiB | 21.27 MiB |
| Open | 35.31 MiB | 35.09 MiB |
| Hidden for 13 seconds | 34.50 MiB | 34.19 MiB |
| PNG preview | 47.69 MiB | 46.53 MiB |
| Settled after image use | 47.31 MiB | 46.22 MiB |
| After 20 more PNG restores | 50.03 MiB | 49.41 MiB |
| Idle CPU before opening | 0.349% | 0.352% |
| Idle CPU after 36 opens | 0.428% | 0.422% |

Memory is Darwin process physical footprint including the host and fixtures. GPU and WindowServer memory are outside the process. CPU is process time divided by wall time, as a percentage of one core over 4 or 13 seconds. The image phase follows clearing the 10,000 text rows. Actual peaks can be higher. The app caches at most 32 small list thumbnails with a 1 MiB cost target and one preview up to 4 MiB. Decoding and original clipboard bytes can cost more.

| Interval between writes | First, 120 ms polling | Final run 1 | Final run 2 |
| --- | ---: | ---: | ---: |
| 200 or 125 ms | 20/20 each | 20/20 each | 20/20 each |
| 80 ms | 14/20 | 20/20 | 20/20 |
| 40 ms | 8/20 | 20/20 | 20/20 |
| 15 ms | 4/20 | 17/20 | 18/20 |

The app now polls every 65 ms when idle and every 10 ms for 350 ms after an observed change. Opening the panel also checks for new data. This raised hidden CPU from 0.10% to about 0.35% of a core. A copy overwritten between reads cannot be recovered from the current pasteboard. A burst may start between polls, and a slow source app or a large image can delay observation. Twenty trials at each interval do not guarantee future capture rates.

## Search and history limits

The [release search comparison](ShipmentSearch/summary.txt) builds both variants from the same sources with a [small patch](../Tests/FirstSearch.patch) that restores the first search implementation in a temporary folder. It alternates first, current, current, first for two seeds. Each variant and seed has 40 measured batches of 80 calls after warm-up. Numbers below are the median batch time divided by 80. A batch captures sub-clock-tick lookups more reliably than timing one call at a time. The ratio is computed before rounding.

| Workload, 10,000 rows | First | Current | Speedup |
| --- | ---: | ---: | ---: |
| Fresh terms, seed 73 | 102.76 µs | 62.35 µs | 1.65× |
| Fresh terms, seed 91483 | 106.62 µs | 61.47 µs | 1.73× |
| Cached revisits, seed 73 | 114.61 µs | 39.6 ns | 2,895× |
| Cached revisits, seed 91483 | 116.99 µs | 35.9 ns | 3,255× |

Fresh queries cycle through 20 distinct keys. A compact three-byte substring filter in Blood rejects impossible matches before exact comparisons. Revisits cycle through four keys that fit in the six-entry result cache. The app can reuse the ordered results while history, day, scope and query match. A new copy, removal or pin change invalidates cached results. The timings cover lookup and basic result checks, excluding redraw, disk access and paste. At 50,000 rows, fresh searches took 303–308 µs. That is a search-only stress test beyond the app's retention cap.

[Independent array comparisons](../Tests/Benchmark.swift) checked the complete ordered results against a separate Swift scan. Each seed had 2,160 matching records across all four passes. The CSV files include exploratory single-call timings with limited clock resolution. Use the batch rows for ratios. [A previous run](FinalSearch/summary.txt) shows how much measurements vary.

The [capacity test](../Tests/Limits.swift) used encrypted in-memory SQLite to separate data structure cost from disk sync. It wrote 10,032 distinct copies, retained 10,000, preserved the oldest pin and verified the eviction order. Among the 32 insertions at full capacity the median fell from [354.25 µs](CapacityFirst.csv) to [84.44 µs](CapacityShipment.csv) by updating the packed index incrementally. The 95th percentile was 167.08 µs in the last run. A run with an earlier reset loop measured [76.44 µs](CapacityFinal.csv).

For 500 varied multi-line clips and 24 fresh searches beyond the first 1,024 bytes, the median went from [36.07 ms](CapacityVaried.csv) to [1.13 ms](CapacityShipment.csv), p95 3.80 ms. Each eligible 1–64 KiB clip now has a 128-byte search filter within its encrypted summary. Possible matches still require full verification. Longer bodies and short or common search terms can require more reads. A full 8 MiB text round trip passed. The tests refused text over 8 MiB and image payloads over 64 MiB. The 2 GiB default and 4 GiB optional disk budgets were exercised with smaller limits, without filling the Mac.

## Image memory and accuracy

The image comparison uses a fresh process for every trial, with a separate fixture generator and four launches per size and variant in balanced order. It saves an uncompressed TIFF in encrypted, file-backed SQLite, decodes 76 px and 900 px previews twice each, restores the original, verifies its SHA-256 digest and clears history. Peak includes the input, database work, decryption, preview and clear. It excludes AppKit windows, live pasteboard IPC and the fixture generator. Settled memory was sampled 600 ms after clearing. The sample represents the process footprint, including allocator caches.

| Test image | Peak before → after | Settled before → after | Save before → after | Restore before → after |
| --- | ---: | ---: | ---: | ---: |
| 1920 × 1080, 7.91 MiB | 37.52 → 25.33 MiB | 29.05 → 16.84 MiB | 39.87 → 39.00 ms | 1.94 → 3.36 ms |
| 3840 × 2160, 31.64 MiB | 136.02 → 74.92 MiB | 102.20 → 40.98 MiB | 84.54 → 84.56 ms | 7.82 → 13.46 ms |
| 5120 × 2880, 56.25 MiB | 237.30 → 127.56 MiB | 177.20 → 67.27 MiB | 136.05 → 141.44 ms | 14.25 → 23.55 ms |

Payloads larger than 1 MiB are now divided into 1 MiB AES-GCM records in the same SQLite transaction. Each piece is bound to the content fingerprint, total length and position. Missing parts cause a failed restore. The largest image used 46% less peak memory at a cost of 9.3 ms longer retrieval. The [summary](Images/summary.txt), [fixture and checks](../Tests/ImageChecks.swift) and [original storage comparison](../Tests/FirstImages.patch) are included. All 24 restored TIFFs matched. The GUI tests also checked exact PNG restoration on a private pasteboard. Other formats depend on Image I/O and the receiving application.

## Verification and reproduction

The packaged app launched with the white glove, **Start history**, optional **Set up paste** and **Enable login**. The live Preferences window showed ⌘⇧V, 30 days, 2 GiB and 10,000 copies. The app was quit with recording still off. No history folder or recording preference was created. The executable targets arm64 macOS 15.4 and includes all eight exported Blood entry points. The ZIP was extracted and verified. The DMG was mounted read-only, checked against the app, icon, metadata and guide, then detached. See [disk image verification](DiskImage.txt) and [hashes for this build](SHA256SUMS).

[Blood checks](Blood.txt) and [native checks](Checks.txt) cover search and privacy rules, encrypted persistence, wrong-key handling, pinning, eviction, interrupted payloads, ignored clipboard types, permission states, pause and resume, restore races, menu shortcut registration, process-local hotkey delivery and panel interaction. [Panel](Clipboard.png), [code](Code.png), [empty results](Empty.png), [setup](Setup.png), [denied access](Denied.png) and [preferences](Preferences.png) are native views with synthetic records and simulated permission states.

The live clipboard, login keychain, cross-application keystrokes and login item approvals were left alone. macOS permissions, other clipboard managers and different hardware can change real-world behavior. The only Mac tested was the one described above. This is a locally ad hoc signed package. Apple describes [distribution notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) and [Accessibility access](https://support.apple.com/guide/mac-help/allow-accessibility-apps-to-access-your-mac-mh43185/mac) separately.

Run the [build and benchmark commands](../README.md#build-and-verify) while other work is idle. Use `python3 Scripts/panel-report.py build/Immediate.csv build/Paced.csv` for fresh controller summaries. The named Immediate run sends the query straight away. The other run waits 80 ms. The earlier [trial files](Trials/) include superseded experiments. Early ImageFirst samples also include the fixture generator in the same process and should be excluded from memory comparisons. The final panel and TIFF measurements preceded a lint-only change to clear the long-text search filter. Their inputs do not call that filter. The final release search and capacity tests ran afterward.
