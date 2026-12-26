import AppKit
import ServiceManagement

struct Options {
    static let shortcuts = ["⌘⇧V", "⌘⌥V", "⌃⌥V", "Menu only"]
    static let durations: [UInt64] = [1, 7, 30, 90, 0]
    static let sizes: [UInt64] = [128, 512, 2048, 4096]
    var hotkey = 0
    var age = 2
    var storage = 2
    var ignored = ""
    var limits: Limits { Limits(bytes: Self.sizes[storage] * 1_048_576, days: Self.durations[age]) }
    var exclusions: String { ignored.components(separatedBy: ",").joined(separator: "\n") }
    init(_ defaults: UserDefaults? = nil) {
        guard let defaults else { return }
        func valid(_ name: String, _ count: Int, _ fallback: Int) -> Int {
            guard let n = defaults.object(forKey: name) as? Int, n >= 0, n < count else { return fallback }
            return n
        }
        hotkey = valid("shortcut", Self.shortcuts.count, hotkey)
        age = valid("age", Self.durations.count, age)
        storage = valid("storage", Self.sizes.count, storage)
        ignored = defaults.string(forKey: "ignored") ?? ""
    }
    func save(_ defaults: UserDefaults) {
        defaults.set(hotkey, forKey: "shortcut")
        defaults.set(age, forKey: "age")
        defaults.set(storage, forKey: "storage")
        defaults.set(ignored, forKey: "ignored")
    }
}

struct SetupState {
    var started = false
    var paused = false
    var blocked = false
    var permitted = false
    var automatic = false
    var login = false
    var loginPending = false
    var conflict = false
    var fault: String?
}

final class Setup: NSObject, NSWindowDelegate {
    static let bounds = NSRect(x: 0, y: 0, width: 612, height: 516)
    let window = PanelWindow(contentRect: bounds, styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: false)
    let glass = Glass(frame: bounds)
    private let setup = Surface(frame: .zero)
    private let prefs = Surface(frame: .zero)
    private let intro = Silver.label(size: 13, color: Silver.secondary)
    private let help = Silver.label(size: 11.5, color: Silver.secondary)
    private let historyInfo = Silver.label(size: 12, color: Silver.secondary)
    private let pasteInfo = Silver.label(size: 12, color: Silver.secondary)
    private let loginInfo = Silver.label(size: 12, color: Silver.secondary)
    private let shortcut = NSPopUpButton()
    private let age = NSPopUpButton()
    private let storage = NSPopUpButton()
    private let ignored = NSTextField()
    private var state = SetupState()
    var onToggle: (() -> Void)?
    var onPaste: ((Bool) -> Void)?
    var onRefresh: (() -> Void)?
    var onLogin: (() -> Void)?
    var onSave: ((Options) -> Bool)?
    var onClear: (() -> Void)?
    var onQuit: (() -> Void)?
    var onClose: (() -> Void)?
    var onPrivacy: (() -> Void)?
    private lazy var record = ActionButton("Start history", size: 12.5, style: .primary) { [weak self] in
        guard let self else { return }
        if state.blocked { onPrivacy?() } else { onToggle?() }
    }
    private lazy var paste = ActionButton("Set up paste", size: 12.5, style: .subtle) { [weak self] in
        guard let self else { return }
        onPaste?(!(state.automatic && state.permitted))
    }
    private lazy var login = ActionButton("Enable login", size: 12.5, style: .subtle) { [weak self] in self?.onLogin?() }
    private lazy var manual = ActionButton("Use ⌘V instead", size: 12.5) { [weak self] in self?.onPaste?(false) }
    private lazy var refresh = ActionButton("Check again", size: 12, style: .subtle) { [weak self] in self?.onRefresh?() }
    private lazy var close = ActionButton("Done", size: 13, style: .primary) { [weak self] in self?.finish() }
    private lazy var switcher = ActionButton("Preferences", size: 12.5, style: .subtle) { [weak self] in
        guard let self else { return }
        if !prefs.isHidden && !save() { return }
        showOptions(prefs.isHidden)
    }
    override init() {
        super.init()
        window.configure()
        window.title = "Copy Me Copy You Settings"
        window.contentView = glass
        window.delegate = self
        window.level = .normal
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.handle = { [weak self] event in
            guard let self else { return false }
            if event.keyCode == 53 { self.closeWindow(); return true }
            if event.keyCode == 36 { self.finish(); return true }
            if event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "w" { self.closeWindow(); return true }
            return false
        }
        let mark = NSImageView()
        mark.image = NSApp.applicationIconImage
        mark.imageScaling = .scaleProportionallyUpOrDown
        glass.add(mark, NSRect(x: 20, y: 20, width: 65, height: 65))
        glass.add(Silver.label("Copy Me Copy You", size: 23, weight: .semibold), NSRect(x: 99, y: 25, width: 330, height: 32))
        glass.add(intro, NSRect(x: 99, y: 59, width: 355, height: 20))
        glass.add(switcher, NSRect(x: 460, y: 35, width: 124, height: 32))
        for page in [setup, prefs] {
            page.round(16, fill: Silver.tone(0, 0.2), stroke: Silver.line)
            glass.add(page, NSRect(x: 25, y: 103, width: 562, height: 303))
        }
        func row(_ y: CGFloat, _ icon: String, _ title: String, _ detail: NSTextField, _ button: ActionButton) {
            let symbol = NSImageView()
            symbol.contentTintColor = Silver.bright
            symbol.image = Silver.icon(icon, 18)
            symbol.round(11, fill: Silver.wash)
            setup.add(symbol, NSRect(x: 17, y: y+30, width: 40, height: 40))
            setup.add(Silver.label(title, size: 14, weight: .semibold), NSRect(x: 71, y: y+17, width: 296, height: 21))
            detail.usesSingleLineMode = false
            detail.lineBreakMode = .byWordWrapping
            detail.maximumNumberOfLines = 3
            setup.add(detail, NSRect(x: 71, y: y+42, width: 317, height: 51))
            setup.add(button, NSRect(x: 399, y: y+33, width: 146, height: 34))
        }
        row(0, "lock.shield", "Clipboard history", historyInfo, record)
        row(101, "arrow.turn.down.left", "Paste on Return", pasteInfo, paste)
        row(202, "power", "Open at login", loginInfo, login)
        for y: CGFloat in [100,201] { Silver.hairline(setup, NSRect(x: 17, y: y, width: 527, height: 1)) }
        func menu(_ pop: NSPopUpButton, _ y: CGFloat, _ label: String, _ options: [String]) {
            prefs.add(Silver.label(label, size: 13, weight: .medium), NSRect(x: 19, y: y + 5, width: 297, height: 21))
            pop.addItems(withTitles: options)
            pop.setAccessibilityLabel(label)
            prefs.add(pop, NSRect(x: 359, y: y, width: 185, height: 30))
        }
        menu(shortcut, 15, "Open history", Options.shortcuts)
        menu(age, 56, "Keep unpinned items", ["1 day", "7 days", "30 days", "90 days", "Until full"])
        menu(storage, 97, "Maximum saved content", ["128 MiB", "512 MiB", "2 GiB", "4 GiB"])
        prefs.add(Silver.label("Up to 10,000 copies. Oldest unpinned items expire first.", size: 12, color: Silver.secondary),
                  NSRect(x: 19, y: 133, width: 520, height: 19))
        Silver.hairline(prefs, NSRect(x: 19, y: 162, width: 524, height: 1))
        prefs.add(Silver.label("Ignore these apps", size: 13, weight: .medium), NSRect(x: 19, y: 178, width: 266, height: 20))
        ignored.placeholderString = "App names or bundle IDs, separated by commas"
        ignored.usesSingleLineMode = true
        ignored.cell?.isScrollable = true
        ignored.bezelStyle = .roundedBezel
        ignored.setAccessibilityLabel("Ignored applications")
        prefs.add(ignored, NSRect(x: 17, y: 206, width: 527, height: 27))
        prefs.add(ActionButton("Clear history…", size: 12.5, style: .subtle) { [weak self] in self?.onClear?() }, NSRect(x: 18, y: 249, width: 129, height: 32))
        prefs.add(ActionButton("Quit", size: 12.5) { [weak self] in self?.onQuit?() }, NSRect(x: 484, y: 249, width: 59, height: 32))
        help.maximumNumberOfLines = 2
        help.usesSingleLineMode = false
        help.lineBreakMode = .byWordWrapping
        glass.add(help, NSRect(x: 29, y: 420, width: 552, height: 33))
        glass.add(refresh, NSRect(x: 26, y: 459, width: 127, height: 32))
        glass.add(manual, NSRect(x: 163, y: 459, width: 131, height: 32))
        glass.add(close, NSRect(x: 439, y: 458, width: 147, height: 34))
        showOptions(false)
    }
    func load(_ options: Options) {
        shortcut.selectItem(at: options.hotkey)
        age.selectItem(at: options.age)
        storage.selectItem(at: options.storage)
        ignored.stringValue = options.ignored
    }
    private func save() -> Bool {
        var next = Options()
        next.age = age.indexOfSelectedItem
        next.storage = storage.indexOfSelectedItem
        next.hotkey = shortcut.indexOfSelectedItem
        next.ignored = ignored.stringValue
        return onSave?(next) ?? true
    }
    func showOptions(_ value: Bool) {
        setup.isHidden = value
        prefs.isHidden = !value
        refresh.isHidden = value
        switcher.rename(value ? "Setup" : "Preferences")
        refreshLabels()
    }
    func open(_ options: Options, state: SetupState) {
        load(options)
        self.state = state
        showOptions(false)
        window.position()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    func update(_ value: SetupState) {
        state = value
        refreshLabels()
    }
    func error(_ message: String) {
        help.stringValue = message
        help.toolTip = message
    }
    private func refreshLabels() {
        let hot = shortcut.titleOfSelectedItem ?? "⌘⇧V"
        intro.stringValue = prefs.isHidden ? (hot == "Menu only" ? "Open history from the menu bar." : "Press \(hot) to open your clipboard.") : "Preferences for this Mac"
        if state.blocked {
            historyInfo.stringValue = "In System Settings, find Clipboard or Paste and allow this app. Then click Check again."
            record.rename("Open Settings")
        } else {
            historyInfo.stringValue = !state.started ? "Save new text and images on this Mac. Allow clipboard access if macOS asks." :
                (state.paused ? "Paused. New copies stay out of your history." : "Saving new copies on this Mac. Use the menu bar to pause at any time.")
            record.rename(!state.started ? "Start history" : (state.paused ? "Resume" : "Pause"))
        }
        record.apply(state.started && !state.paused && !state.blocked ? .subtle : .primary)
        if state.permitted && state.automatic {
            pasteInfo.stringValue = "Return pastes into the last app. Use ⌘C to copy without pasting."
            paste.rename("Use ⌘V instead")
        } else if state.automatic {
            pasteInfo.stringValue = "In Privacy & Security → Accessibility, enable Copy Me Copy You. Then click Check again."
            paste.rename("Open Accessibility")
        } else {
            pasteInfo.stringValue = "Optional. Uses Accessibility to send ⌘V. Skip this and use ⌘V yourself."
            paste.rename("Set up paste")
        }
        loginInfo.stringValue = state.loginPending ? "Approve this app under Login Items in System Settings." :
            (state.login ? "This app will open when you sign in to your Mac." : "Optional. Move the app to Applications first, then start it when you sign in.")
        login.rename(state.loginPending ? "Open Login Items" : (state.login ? "Disable login" : "Enable login"))
        manual.isHidden = !prefs.isHidden || !state.automatic || state.permitted
        close.apply(!state.started && prefs.isHidden ? .subtle : .primary)
        close.rename(!prefs.isHidden ? "Save" : (!state.started ? "Set up later" : "Done"))
        let privacy = "History is encrypted locally. Unmarked passwords can still be saved. Pause before copying secrets."
        let instructions = "Changes apply when saved. Reducing limits may remove older items. Pinned copies stay until you delete them."
        error(state.fault ?? (state.conflict ? "Shortcut in use. Pick another in Preferences, or use the menu bar." : (prefs.isHidden ? privacy : instructions)))
    }
    private func finish() {
        if !prefs.isHidden && !save() { return }
        closeWindow()
    }
    func closeWindow() {
        window.orderOut(nil)
        onClose?()
    }
    func windowDidBecomeKey(_ notification: Notification) { onRefresh?() }
}
