import AppKit
import Carbon.HIToolbox
import ServiceManagement

final class HotKey {
    private var handler: EventHandlerRef?
    private var registration: EventHotKeyRef?
    private(set) var choice: Int?
    var action: (() -> Void)?
    private static let signature: OSType = 0x504E5456
    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard result == noErr, key.signature == HotKey.signature, key.id == 1 else { return OSStatus(eventNotHandledErr) }
            let hotkey = Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue()
            hotkey.action?()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
    @discardableResult func register(_ selection: Int) -> Bool {
        if choice == selection { return true }
        let masks = [cmdKey | shiftKey, cmdKey | optionKey, controlKey | optionKey]
        var next: EventHotKeyRef?
        if masks.indices.contains(selection) {
            let id = EventHotKeyID(signature: Self.signature, id: 1)
            guard handler != nil, RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(masks[selection]), id,
                                                      GetApplicationEventTarget(), 0, &next) == noErr else { return false }
        }
        if let registration { UnregisterEventHotKey(registration) }
        registration = next
        choice = selection
        return true
    }
    deinit {
        if let registration { UnregisterEventHotKey(registration) }
        if let handler { RemoveEventHandler(handler) }
    }
}

enum MacSystem {
    static func needsInstallation(_ location: URL) -> Bool {
        (try? location.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) == true
    }
    static func explainInstallation() {
        let dialog = NSAlert()
        dialog.messageText = "Install Copy Me Copy You first"
        dialog.informativeText = "This copy is on a read-only disk. Drag the app into Applications, eject the installer, then open the app from Applications. If you already copied it, just eject the installer and open the installed app."
        dialog.addButton(withTitle: "Show Applications")
        dialog.addButton(withTitle: "Quit")
        NSApp.activate(ignoringOtherApps: true)
        if dialog.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications", isDirectory: true))
        }
    }
    static func settings(accessibility: Bool) {
        let page = accessibility ? "com.apple.preference.security?Privacy_Accessibility" : "com.apple.settings.PrivacySecurity.extension"
        if let link = URL(string: "x-apple.systempreferences:" + page), NSWorkspace.shared.open(link) { return }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") {
            NSWorkspace.shared.open(url)
        }
    }
    static func requestPaste() {
        if !CGPreflightPostEventAccess() {
            if !CGRequestPostEventAccess() { settings(accessibility: true) }
        }
    }
    static var activePID: pid_t { NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1 }
    static func paste(into pid: pid_t, board: NSPasteboard, stamp: Int) -> Bool {
        guard pid != ProcessInfo.processInfo.processIdentifier,
              point_restore(point_Focus(target: pid, active: activePID, requested: true, trusted: CGPreflightPostEventAccess(), unchanged: board.changeCount == stamp)) == 2,
              let source = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    }
    static func toggleLogin() throws {
        let service = SMAppService.mainApp
        switch service.status {
        case .enabled: try service.unregister()
        case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
        default:
            try service.register()
            if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        }
    }
    static func editMenu() {
        let menu = NSMenu()
        let root = NSMenuItem()
        let main = NSMenu()
        main.addItem(withTitle: "Quit Copy Me Copy You", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        root.submenu = main
        menu.addItem(root)
        let edit = NSMenu(title: "Edit")
        for (name, selector, key) in [("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
                                      ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            edit.addItem(withTitle: name, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        let editItem = NSMenuItem()
        editItem.submenu = edit
        menu.addItem(editItem)
        NSApp.mainMenu = menu
    }
}

final class EngineQueue {
    private let queue = DispatchQueue(label: "dev.copyme.copyyou.history", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let history: History
    init(_ history: History) { self.history = history }

    func submit<T>(_ operation: @escaping (History) throws -> T,
                   done: @escaping (Result<T, Error>) -> Void) {
        queue.async { [history] in
            let output = Result { try operation(history) }
            DispatchQueue.main.async { done(output) }
        }
    }
    func finish() { queue.sync {} }
}

final class Cancellation {
    private var stopped = false
    private let lock = NSLock()
    func cancel() { lock.withLock { stopped = true } }
    func check() throws {
        if lock.withLock({ stopped }) { throw CancellationError() }
    }
}
