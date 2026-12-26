import AppKit
import ServiceManagement

#if !CHECKS
@main
enum CopyMeCopyYou {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if MacSystem.needsInstallation(Bundle.main.bundleURL) {
            MacSystem.explainInstallation()
            return
        }
        let delegate = Application()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
#endif

final class Application: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let defaults: UserDefaults
    private let boardProvider: () -> NSPasteboard
    private let boardAccess: (NSPasteboard) -> NSPasteboard.AccessBehavior
    private let vaultProvider: () throws -> Vault
    private let testing: Bool
    private var options: Options
    private var status: NSStatusItem?
    private var worker: EngineQueue?
    private var reader: PasteboardReader?
    private var hotkey: HotKey?
    private var memory: DispatchSourceMemoryPressure?
    private var timer: Timer?
    private var burstUntil: TimeInterval = 0
    private var expiry: Timer?
    private var loading = false
    private var suspensions = Set<Notification.Name>()
    private var suspended: Bool { !suspensions.isEmpty }
    private var fault: String?
    private var blocked = false
    private var recent: Results?
    private var query: Cancellation?
    private var visibleSession = Cancellation()
    private var detailRequest: Cancellation?
    private let thumbs = NSCache<NSNumber, NSImage>()
    private var lastPreview: (id: UInt64, image: CGImage)?
    private var inFlightBytes = 0
    private var target: pid_t = -1
    private var activeRestore = false
    private var version = 0
    private var controls: Setup?
    private(set) var palette: Palette?
    private(set) var ready = false
    private(set) var count = 0
    private var started: Bool {
        get { defaults.bool(forKey: "historyStarted") }
        set { defaults.set(newValue, forKey: "historyStarted") }
    }
    private var paused: Bool {
        get { defaults.bool(forKey: "paused") }
        set { defaults.set(newValue, forKey: "paused") }
    }
    private var automatic: Bool {
        get { defaults.bool(forKey: "automaticPaste") }
        set { defaults.set(newValue, forKey: "automaticPaste") }
    }
    private var permitted: Bool { !testing && automatic && CGPreflightPostEventAccess() }
    private var isRecording: Bool { started && ready && !paused && !blocked && !suspended }
    private var conflict: Bool { !testing && started && ready && hotkey?.choice != options.hotkey }

    init(defaults: UserDefaults = .standard, testing: Bool = false,
         board: @escaping () -> NSPasteboard = { .general },
         access: @escaping (NSPasteboard) -> NSPasteboard.AccessBehavior = { $0.accessBehavior },
         vault: @escaping () throws -> Vault = Vault.open) {
        self.defaults = defaults
        self.testing = testing
        options = Options(defaults)
        boardProvider = board
        boardAccess = access
        vaultProvider = vault
        super.init()
        thumbs.totalCostLimit = 1_048_576
        thumbs.countLimit = 32
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        MacSystem.editMenu()
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        pressure.setEventHandler { [weak self] in self?.releaseViews() }
        pressure.resume()
        memory = pressure
        let bar = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status = bar
        let menu = NSMenu()
        menu.delegate = self
        bar.menu = menu
        reflect()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sleeping), name: NSWorkspace.willSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(waking), name: NSWorkspace.didWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sleeping), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(waking), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sleeping), name: NSWorkspace.screensDidSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(waking), name: NSWorkspace.screensDidWakeNotification, object: nil)
        if started { start() } else { setup() }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if ready { openHistory() } else { setup() }
        return true
    }
    func applicationWillTerminate(_ notification: Notification) {
        stop()
        if let status { NSStatusBar.system.removeStatusItem(status) }
    }
    func stop() {
        memory?.cancel()
        memory = nil
        timer?.invalidate()
        expiry?.invalidate()
        hotkey = nil
        palette?.hide()
        query?.cancel()
        visibleSession.cancel()
        worker?.finish()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
    @objc func sleeping(_ event: Notification) {
        guard suspensions.insert(event.name).inserted, suspensions.count == 1 else { return }
        version += 1
        recent = nil
        timer?.invalidate()
        timer = nil
        palette?.hide()
        controls?.closeWindow()
        releaseViews()
    }
    @objc func waking(_ event: Notification) {
        let previous: Notification.Name
        switch event.name {
        case NSWorkspace.didWakeNotification: previous = NSWorkspace.willSleepNotification
        case NSWorkspace.screensDidWakeNotification: previous = NSWorkspace.screensDidSleepNotification
        case NSWorkspace.sessionDidBecomeActiveNotification: previous = NSWorkspace.sessionDidResignActiveNotification
        default: return
        }
        guard suspensions.remove(previous) != nil, !suspended else { return }
        reader?.skipCurrent()
        prune()
        refresh()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, _ key: String = "") {
            let row = NSMenuItem(title: title, action: action, keyEquivalent: key)
            row.target = self
            menu.addItem(row)
        }
        let message = fault ?? (blocked ? "Clipboard permission needed" :
            (conflict ? "Shortcut unavailable" : (ready ? "\(paused ? "Paused" : "Recording")  ·  \(count.formatted()) saved" : (loading ? "Opening history…" : "Finish setup"))))
        add(message, nil)
        menu.addItem(.separator())
        if ready {
            let hint = conflict || options.hotkey == 3 ? "" : "     \(Options.shortcuts[options.hotkey])"
            add("Open History" + hint, #selector(openHistory))
            add(paused ? "Resume Recording" : "Pause Recording", #selector(toggle))
            add("Clear History…", #selector(confirmClear))
            menu.addItem(.separator())
        }
        add("Setup & Preferences…", #selector(setup), ",")
        add("Quit Copy Me Copy You", #selector(quit), "q")
    }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc func setup() {
        palette?.hide()
        if controls == nil {
            let screen = Setup()
            screen.onToggle = { [weak self] in self?.toggle() }
            screen.onRefresh = { [weak self] in self?.refresh() }
            screen.onPrivacy = { MacSystem.settings(accessibility: false) }
            screen.onLogin = { [weak self] in
                do { try MacSystem.toggleLogin(); self?.refresh() }
                catch { self?.controls?.error("Move the app to Applications, then check General → Login Items & Extensions.") }
            }
            screen.onPaste = { [weak self] enabled in
                guard let self else { return }
                let retry = automatic
                automatic = enabled
                if enabled && !permitted {
                    if retry { MacSystem.settings(accessibility: true) }
                    else { MacSystem.requestPaste() }
                }
                refresh()
            }
            screen.onSave = { [weak self] in self?.save($0) ?? false }
            screen.onClear = { [weak self] in self?.confirmClear() }
            screen.onQuit = { [weak self] in self?.quit() }
            screen.onClose = { [weak self] in self?.controls = nil }
            controls = screen
        }
        controls?.open(options, state: state())
    }
    private func state() -> SetupState {
        let login = testing ? SMAppService.Status.notRegistered : SMAppService.mainApp.status
        return SetupState(started: started && ready, paused: paused, blocked: blocked, permitted: permitted, automatic: automatic,
                          login: login == .enabled, loginPending: login == .requiresApproval, conflict: conflict, fault: loading ? "Opening encrypted history…" : fault)
    }
    private func reflect() {
        let symbol = blocked || fault != nil || conflict ? "exclamationmark.circle" : (isRecording ? "hand.point.up.left.fill" : "hand.point.up.left")
        let image = Silver.icon(symbol, 16) ?? Silver.icon("doc.on.clipboard")
        image?.isTemplate = true
        status?.button?.image = image
        status?.button?.toolTip = "Copy Me Copy You"
        status?.button?.setAccessibilityLabel("Copy Me Copy You")
        if let controls { controls.update(state()) }
        palette?.paused = paused
        palette?.needsAccess = blocked
    }
    private func report(_ error: Error) {
        if error is CancellationError { return }
        fault = error.localizedDescription
        reflect()
        if let fault { palette?.message(fault) }
    }
    @discardableResult private func save(_ next: Options) -> Bool {
        if let hotkey, !hotkey.register(next.hotkey) {
            controls?.error("This shortcut is in use. Choose a different one, or select Menu only.")
            return false
        }
        let old = options
        options = next
        next.save(defaults)
        recent = nil
        worker?.submit({ history in
            history.limits = next.limits
            do { try history.prune() } catch { history.limits = old.limits; throw error }
            return history.index.items.count
        }, done: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let size): count = size; refresh()
            case .failure(let error):
                options.storage = old.storage
                options.age = old.age
                options.save(defaults)
                controls?.load(options)
                report(error)
            }
        })
        return true
    }
    func start() {
        guard !ready, !loading else { return }
        loading = true
        fault = nil
        reflect()
        let limits = options.limits
        DispatchQueue.global(qos: .userInitiated).async { [weak self, vaultProvider] in
            let result = Result { try History(vault: vaultProvider(), limits: limits) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                loading = false
                switch result {
                case .failure(let error):
                    report(error)
                    if controls == nil { setup() }
                case .success(let history):
                    count = history.index.items.count
                    worker = EngineQueue(history)
                    ready = true
                    started = true
                    reader = PasteboardReader(boardProvider())
                    if !testing {
                        let shortcut = HotKey()
                        shortcut.action = { [weak self] in self?.openHistory() }
                        shortcut.register(options.hotkey)
                        hotkey = shortcut
                    }
                    expiry = .scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in self?.prune() }
                    expiry?.tolerance = 30
                    refresh()
                }
            }
        }
    }
    private func prune() {
        recent = nil
        worker?.submit({ history in try history.prune(); return history.index.items.count }, done: { [weak self] result in
            guard let self else { return }
            do { count = try result.get(); reload() } catch { report(error) }
        })
    }
    @objc func toggle() {
        guard ready else { start(); return }
        paused.toggle()
        reader?.skipCurrent()
        fault = nil
        refresh()
    }
    private func needsPermission(_ board: NSPasteboard) -> Bool {
        let behavior = boardAccess(board)
        return behavior == .alwaysDeny || behavior == .ask
    }
    private func refresh() {
        let previouslyBlocked = blocked
        blocked = reader.map { needsPermission($0.board) } ?? false
        if previouslyBlocked && !blocked { reader?.skipCurrent() }
        if ready && !testing && conflict { hotkey?.register(options.hotkey) }
        if isRecording && timer == nil {
            watch(burst: false)
        } else if !isRecording {
            timer?.invalidate()
            timer = nil
        }
        reflect()
    }
    private func watch(burst: Bool) {
        timer?.invalidate()
        let interval: TimeInterval = burst ? 0.010 : 0.065
        let next = Timer(fire: Date(timeIntervalSinceNow: interval), interval: interval, repeats: true) { [weak self] _ in
            guard let self, isRecording else { return }
            let prior = reader?.count
            poll()
            let now = ProcessInfo.processInfo.systemUptime
            if prior != reader?.count {
                burstUntil = now + 0.35
                if !burst && isRecording { watch(burst: true) }
            } else if burst && now >= burstUntil {
                watch(burst: false)
            }
        }
        next.tolerance = burst ? 0.001 : 0.008
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }
    func poll() {
        guard isRecording, let board = reader?.board, board.changeCount != reader?.count else { return }
        if needsPermission(board) {
            refresh()
            return
        }
        defer { if needsPermission(board) { refresh() } }
        let app = testing ? nil : NSWorkspace.shared.frontmostApplication
        do {
            guard let clip = try reader?.poll(source: app?.localizedName ?? "Clipboard", bundle: app?.bundleIdentifier ?? "", excluding: options.exclusions) else { return }
            let size = clip.bytes.count
            guard inFlightBytes + size <= Capture.maxBytes else { report(PointError.tooLarge); return }
            inFlightBytes += size
            recent = nil
            worker?.submit({ history in
                try history.add(clip)
                return history.index.items.count
            }, done: { [weak self] result in
                guard let self else { return }
                inFlightBytes -= size
                do {
                    count = try result.get()
                    if fault != nil { fault = nil; reflect() }
                    reload()
                } catch { report(error) }
            })
        } catch { report(error) }
    }
    @objc func confirmClear() {
        palette?.hide()
        let dialog = NSAlert()
        dialog.messageText = "Clear all saved copies?"
        dialog.informativeText = "This removes all local history, including pinned items. The current system clipboard stays unchanged."
        dialog.addButton(withTitle: "Cancel")
        dialog.addButton(withTitle: "Clear History")
        dialog.buttons.last?.hasDestructiveAction = true
        if dialog.runModal() == .alertSecondButtonReturn { clearHistory() }
    }
    func clearHistory() {
        reader?.skipCurrent()
        recent = nil
        worker?.submit({ history in try history.clear() }, done: { [weak self] result in
            guard let self else { return }
            do {
                try result.get()
                count = 0
                thumbs.removeAllObjects()
                lastPreview = nil
                fault = nil
                reflect()
                reload()
            } catch { report(error) }
        })
    }

    @objc func openHistory() {
        guard !suspended else { return }
        if palette?.window.isVisible == true { palette?.hide(); return }
        guard ready else { setup(); return }
        controls?.closeWindow()
        if blocked { refresh() }
        poll()
        target = testing ? -1 : MacSystem.activePID
        if palette == nil {
            let p = Palette()
            p.filter = { [weak self] text, category in self?.filter(text, category: category) }
            p.perform = { [weak self] operation, item in self?.act(operation, item: item) }
            p.detail = { [weak self] item, pixels, completion in self?.detail(item, size: pixels, completion: completion) }
            p.preferences = { [weak self] in self?.setup() }
            p.didClose = { [weak self] in self?.closed() }
            palette = p
        }
        visibleSession = Cancellation()
        version += 1
        palette?.paused = paused
        palette?.needsAccess = blocked
        palette?.canPaste = permitted && target > 0 && target != ProcessInfo.processInfo.processIdentifier
        palette?.open()
    }
    private func closed() {
        version += 1
        activeRestore = false
        query?.cancel()
        visibleSession.cancel()
        detailRequest?.cancel()
        let last = version
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            guard let self, version == last, palette?.window.isVisible == false else { return }
            thumbs.removeAllObjects()
            lastPreview = nil
        }
    }
    func releaseViews() {
        if palette?.window.isVisible == false { palette = nil }
        recent = nil
        thumbs.removeAllObjects()
        lastPreview = nil
    }
    private func reload() {
        recent = nil
        guard let palette, palette.window.isVisible else { return }
        filter(palette.search.stringValue, category: palette.category, preserve: true)
    }
    private func filter(_ text: String, category: Scope, preserve: Bool = false) {
        query?.cancel()
        query = nil
        if text.isEmpty, category == .all, let recent {
            palette?.update(recent, preserve: preserve)
            return
        }
        let request = Cancellation()
        query = request
        worker?.submit({ history in
            try request.check()
            return try history.index.search(text, scope: category, day: Day()) { id in
                try request.check()
                return try history.vault.load(id)
            }
        }, done: { [weak self] result in
            guard let self, query === request, let palette, palette.window.isVisible else { return }
            do {
                let value = try result.get()
                if text.isEmpty && category == .all { recent = value }
                palette.update(value, preserve: preserve)
            }
            catch { palette.update(Results()); report(error) }
        })
    }
    private func detail(_ item: Item, size: Int, completion: @escaping (Detail) -> Void) {
        let key = NSNumber(value: item.id)
        let thumb = size <= 100
        if !thumb, let cached = lastPreview, cached.id == item.id {
            detailRequest?.cancel()
            completion(.image(cached.image))
            return
        }
        if thumb, let image = thumbs.object(forKey: key)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            completion(.image(image))
            return
        }
        let request = thumb ? visibleSession : Cancellation()
        if !thumb { detailRequest?.cancel(); detailRequest = request }
        worker?.submit({ history -> Detail in
            try request.check()
            let data = try history.vault.load(item.id)
            try request.check()
            if item.summary.kind == .image {
                guard let image = Capture.thumbnail(data, maxPixels: size) else { return .unavailable }
                return .image(image)
            }
            return .text(String(decoding: data.prefix(65536), as: UTF8.self), truncated: data.count > 65536)
        }, done: { [weak self] result in
            guard let self, (try? request.check()) != nil else { return }
            let detail = (try? result.get()) ?? .unavailable
            if !thumb, case .image(let image) = detail, image.bytesPerRow * image.height <= 4_194_304 {
                lastPreview = (item.id, image)
            }
            if thumb, case .image(let image) = detail {
                thumbs.setObject(NSImage(cgImage: image, size: .zero), forKey: key, cost: image.bytesPerRow * image.height)
            }
            completion(detail)
        })
    }
    private func act(_ operation: Action, item: Item) {
        guard !activeRestore else { return }
        if operation == .pin || operation == .delete {
            recent = nil
            worker?.submit({ history in
                if operation == .pin { try history.pin(item) } else { try history.remove(item) }
                return history.index.items.count
            }, done: { [weak self] result in
                guard let self else { return }
                do {
                    count = try result.get()
                    thumbs.removeObject(forKey: NSNumber(value: item.id))
                    if lastPreview?.id == item.id { lastPreview = nil }
                    reload()
                } catch { report(error) }
            })
            return
        }
        guard let board = reader?.board else { return }
        activeRestore = true
        let prior = board.changeCount, session = version, destination = target
        let paste = operation != .copy && permitted && palette?.canPaste == true
        worker?.submit({ history in try history.restore(item) }, done: { [weak self] result in
            guard let self, session == version, palette?.window.isVisible == true else { return }
            activeRestore = false
            do {
                let clip = try result.get()
                guard board.changeCount == prior else { throw PointError.changed }
                let written = try clip.put(on: board, plain: operation == .plain)
                reader?.skipOwn(written)
                palette?.hide()
                if paste && !testing {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.045) { [weak self] in
                        guard let self, !suspended, permitted, version == session + 1, board.changeCount == written else { return }
                        if !MacSystem.paste(into: destination, board: board, stamp: written) {
                            fault = "Copied. Press ⌘V to paste."
                            reflect()
                        }
                    }
                }
            } catch { report(error) }
        })
    }
}
