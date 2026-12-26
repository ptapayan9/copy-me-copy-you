import AppKit
import CryptoKit
import Carbon.HIToolbox

func waitFor(_ label: String, seconds: Double = 3, _ ready: () -> Bool) throws {
    let deadline = Date(timeIntervalSinceNow: seconds)
    while !ready() && deadline > Date() {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.001))
    }
    try require(ready(), "timed out waiting for \(label)")
}

enum SystemChecks {
    static func run(root: URL, artwork: Data) throws {
        print("Display maximum refresh rate: \(NSScreen.main?.maximumFramesPerSecond ?? 0) Hz")
        let shortcut = HotKey()
        var fired = false
        shortcut.action = { fired = true }
        let registered = shortcut.register(0)
        print("⌘⇧V registration: \(registered ? "available" : "conflict — choose alternative in setup")")
        if registered {
            var e: EventRef?
            let made = CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &e)
            guard made == noErr, let e else { throw CheckFailed(reason: "create local hotkey event") }
            defer { ReleaseEvent(e) }
            var key = EventHotKeyID(signature: 0x504E5456, id: 1)
            let set = SetEventParameter(e, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &key)
            try require(set == noErr && SendEventToEventTarget(e, GetApplicationEventTarget()) == noErr && fired, "hotkey dispatch")
            print("PASS process-local Carbon hotkey delivery")
        }
        try require(shortcut.register(3), "switch to menu only")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let suite = "dev.copyme.copyyou.tests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = SymmetricKey(size: .bits256)
        let path = root.appendingPathComponent("system.sqlite").path
        var access = NSPasteboard.AccessBehavior.alwaysAllow
        func launch() -> Application {
            Application(defaults: defaults, testing: true, board: { board }, access: { _ in access }, vault: { try Vault(path: path, key: key) })
        }
        func replace(_ s: String) {
            board.clearContents()
            board.setString(s, forType: .string)
        }
        replace("before opt-in")
        do {
            let app = launch()
            defer { app.stop() }
            app.poll()
            try require(!app.ready && !FileManager.default.fileExists(atPath: path), "opened history before Start")
            app.toggle()
            try waitFor("consent") { app.ready }
            app.poll()
            try require(app.count == 0, "pre-consent copy was saved")
            for behavior in [NSPasteboard.AccessBehavior.alwaysDeny, .ask] {
                access = behavior
                replace("while clipboard access was unavailable")
                app.openHistory()
                try require(app.palette?.needsAccess == true, "missing access guidance")
                app.palette?.hide()
                access = .alwaysAllow
                app.openHistory()
                try require(app.palette?.needsAccess == false && app.count == 0, "restricted copy captured on permission change")
                app.palette?.hide()
            }
            replace("First test copy")
            try waitFor("timer capture") { app.count == 1 }
            app.openHistory()
            try waitFor("visible before sleep") { app.palette?.results.count == 1 }
            app.sleeping(Notification(name: NSWorkspace.screensDidSleepNotification))
            app.sleeping(Notification(name: NSWorkspace.sessionDidResignActiveNotification))
            app.sleeping(Notification(name: NSWorkspace.willSleepNotification))
            try require(app.palette == nil, "sleep left history visible")
            app.waking(Notification(name: NSWorkspace.didWakeNotification))
            app.waking(Notification(name: NSWorkspace.screensDidWakeNotification))
            replace("before session resume")
            app.poll()
            app.openHistory()
            try require(app.palette == nil, "session resumed on screen wake alone")
            app.waking(Notification(name: NSWorkspace.sessionDidBecomeActiveNotification))
            app.poll()
            app.openHistory()
            try waitFor("resume after overlapping suspensions") { app.palette?.results.count == 1 }
            app.palette?.hide()
            app.toggle()
            replace("private")
            app.poll()
            app.toggle()
            app.poll()
            board.clearContents()
            board.setData(artwork, forType: .png)
            app.poll()
            try waitFor("image") { app.count == 2 }
            replace("Second test copy")
            app.openHistory()
            app.poll()
            try waitFor("history panel") { app.palette?.results.count == 3 }
            let panel = app.palette!
            panel.search.stringValue = "First"
            panel.request()
            try waitFor("search") { panel.results.count == 1 }
            panel.act(.pin)
            panel.choose(.pinned)
            try waitFor("pin") { panel.results.count == 1 && panel.results[0].pinned }
            panel.act(.paste)
            try waitFor("copy-only fallback") { !panel.window.isVisible }
            try require(board.string(forType: .string) == "First test copy", "copy-only restoration")
            app.openHistory()
            try waitFor("reopen") { panel.results.count == 3 }
            panel.choose(.images)
            try waitFor("image filter") { panel.results.count == 1 && panel.results[0].summary.kind == .image }
            panel.act(.copy)
            try waitFor("restore image") { !panel.window.isVisible }
            try require(board.data(forType: .png) == artwork, "restored wrong image")
            app.openHistory()
            try waitFor("second reopen") { panel.results.count == 3 }
            panel.act(.copy)
            replace("newer copy wins")
            try waitFor("capture after restore") { app.count == 4 }
            try require(board.string(forType: .string) == "newer copy wins", "stale restore overwrote newer copy")
            panel.hide()
            app.releaseViews()
            try require(app.palette == nil, "hidden panel on pressure")
            app.toggle()
        }
        do {
            let app = launch()
            defer { app.stop() }
            app.start()
            try waitFor("process restart") { app.ready && app.count == 4 }
            try require(defaults.bool(forKey: "paused"), "pause did not survive restart")
            replace("ignore after restart")
            app.poll()
            app.openHistory()
            try waitFor("resume with old history") { app.palette?.results.count == 4 }
            app.palette?.choose(.pinned)
            try waitFor("pinned through restart") { app.palette?.results.count == 1 }
            let window = app.palette!.window
            let backspace = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                             windowNumber: window.windowNumber, context: nil, characters: "\u{7f}",
                                             charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: 51)!
            window.sendEvent(backspace)
            try waitFor("individual deletion") { app.count == 3 && app.palette?.results.count == 0 }
            try require(board.string(forType: .string) == "ignore after restart", "Backspace changed clipboard")
            app.clearHistory()
            try waitFor("clear") { app.count == 0 }
            try require(board.string(forType: .string) == "ignore after restart", "clear unexpectedly changed clipboard")
        }
        print("PASS controller • consent, denied/ask to allowed, overlapping sleep and session changes, timer, search, pin, exact text/image, clipboard race, pressure, persisted pause, deletion")
    }
}
