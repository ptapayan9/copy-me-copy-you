import AppKit
import CryptoKit

enum InterfaceChecks {
    static func render(_ view: NSView, file: String) throws {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CheckFailed(reason: "missing bitmap") }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw CheckFailed(reason: "cannot encode screenshot") }
        try png.write(to: URL(fileURLWithPath: file), options: .atomic)
    }
    static func run(artwork: Data) throws {
        let history = try History(vault: Vault(path: ":memory:", key: SymmetricKey(size: .bits256)))
        let now = Date()
        let examples: [(String, String, String)] = [
            ("Editor", "com.apple.dt.Xcode", "SELECT item_id, created_at\nFROM clipboard_history\nWHERE pinned = 1\nORDER BY created_at DESC;"),
            ("Notes", "com.apple.Notes", "Remember to review the latest changes before merging."),
            ("Rex", "", "#B4B4B4"),
            ("Safari", "com.apple.Safari", "https://blood-lang.org"),
            ("Terminal", "com.apple.Terminal", "git switch -c silver-point"),
            ("Notes", "com.apple.Notes", "Ship the keyboard shortcuts first. Tune the image previews next.")
        ]
        for (i, entry) in examples.enumerated() {
            let item = try history.add(.text(entry.2, source: entry.0, bundle: entry.1), at: now.addingTimeInterval(-Double(6-i)*180))
            if i == 3 { try history.pin(item) }
        }
        try history.add(.image(artwork, format: "public.png", source: "Preview", bundle: "com.apple.Preview"))
        let panel = Palette()
        panel.canPaste = true
        panel.filter = { q, s in
            do { panel.update(try history.search(q, scope: s)) } catch { fatalError("query failed") }
        }
        panel.detail = { item, size, show in
            if let image = Capture.thumbnail(artwork, maxPixels: size) { show(.image(image)) }
        }
        panel.open()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
        try require(panel.results.count == 7 && panel.window.isVisible, "panel did not open")
        try render(panel.glass, file: "build/Clipboard.png")
        panel.choose(.code)
        try require(panel.results.count == 2, "code scope")
        panel.select(1)
        try render(panel.glass, file: "build/Code.png")
        panel.search.stringValue = "nothing"
        panel.request()
        try require(panel.results.count == 0, "empty scope")
        try render(panel.glass, file: "build/Empty.png")
        panel.search.stringValue = ""
        panel.choose(.all)
        var chosen = [UInt64]()
        panel.perform = { action, item in chosen.append(item.id) }
        func press(_ key: UInt16, _ char: String, _ flags: NSEvent.ModifierFlags = []) throws {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: panel.window.windowNumber,
                                          context: nil, characters: char, charactersIgnoringModifiers: char, isARepeat: false, keyCode: key)!
            if flags.contains(.command) {
                try require(panel.window.performKeyEquivalent(with: event), "command key \(key)")
            } else {
                panel.window.sendEvent(event)
            }
        }
        try press(125, "\u{f701}")
        try press(36, "\r")
        try press(35, "p", .command)
        try press(8, "c", .command)
        try press(18, "1", .command)
        try require(chosen == [6,6,6,7], "keyboard dispatch \(chosen)")
        try press(53, "\u{1b}")
        try require(!panel.window.isVisible && panel.results.count == 0, "dismiss did not clear view")
        panel.filter = nil
        NSApp.applicationIconImage = NSImage(contentsOfFile: "Artwork/Point.png")
        let setup = Setup()
        setup.load(Options())
        setup.update(SetupState())
        setup.window.orderFront(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.06))
        try render(setup.glass, file: "build/Setup.png")
        var denied = SetupState()
        denied.started = true
        denied.automatic = true
        denied.blocked = true
        setup.update(denied)
        try render(setup.glass, file: "build/Denied.png")
        setup.showOptions(true)
        try render(setup.glass, file: "build/Preferences.png")
        setup.closeWindow()
        print("PASS AppKit • panel, image, code, results, keyboard navigation, paste/copy/pin handlers, dismissal")
    }
}
