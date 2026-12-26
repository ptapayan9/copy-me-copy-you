import AppKit

enum Action { case paste, plain, copy, pin, delete }

final class Palette: NSObject, NSTableViewDelegate, NSTableViewDataSource, NSTextFieldDelegate {
    static let bounds = NSRect(x: 0, y: 0, width: 824, height: 536)
    let window = PanelWindow(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
    let glass = Glass(frame: bounds)
    let search = NSTextField()
    private let list = NSTableView()
    private let scroll = NSScrollView()
    private let preview = Preview(frame: NSRect(x: 349, y: 107, width: 475, height: 381))
    private let summary = Silver.label(size: 11.5, weight: .medium, color: Silver.secondary)
    private let count = Silver.label(size: 11.5, color: Silver.secondary, align: .right)
    private let empty = Silver.label(size: 13, color: Silver.secondary, align: .center)
    private let close = Silver.label("esc", size: 11, weight: .medium, color: Silver.secondary, align: .center)
    private var tabs: [ActionButton] = []
    private var selection = -1
    private(set) var results = Results()
    private(set) var category = Scope.all
    private var pending = false
    private var selecting = false
    var filter: ((String, Scope) -> Void)?
    var perform: ((Action, Item) -> Void)?
    var detail: ((Item, Int, @escaping (Detail) -> Void) -> Void)?
    var preferences: (() -> Void)?
    var didClose: (() -> Void)?
    var paused = false { didSet { if paused != oldValue { recordingChanged() } } }
    var needsAccess = false { didSet { if needsAccess != oldValue { recordingChanged() } } }
    var canPaste = false { didSet { primary.rename(canPaste ? "Paste    ↵" : "Copy    ↵") } }
    private lazy var primary = ActionButton("Copy    ↵", size: 12, style: .primary) { [weak self] in self?.act(.paste) }
    private var selectedItem: Item? { results.hits.indices.contains(selection) ? results[selection] : nil }

    override init() {
        super.init()
        window.configure()
        window.title = "Copy Me Copy You"
        window.contentView = glass
        window.handle = { [weak self] event in self?.key(event) ?? false }
        window.dismissed = { [weak self] in self?.hide() }
        let magnifier = NSImageView()
        magnifier.image = Silver.icon("magnifyingglass", 19)
        magnifier.contentTintColor = Silver.secondary
        glass.add(magnifier, NSRect(x: 23, y: 21, width: 24, height: 24))
        search.isBordered = false
        search.drawsBackground = false
        search.font = .systemFont(ofSize: 20, weight: .regular)
        search.textColor = Silver.bright
        search.focusRingType = .none
        search.usesSingleLineMode = true
        search.cell?.isScrollable = true
        search.placeholderAttributedString = NSAttributedString(string: "Search clipboard…", attributes: [.foregroundColor: Silver.muted, .font: NSFont.systemFont(ofSize: 20)])
        search.setAccessibilityLabel("Search clipboard")
        search.delegate = self
        glass.add(search, NSRect(x: 56, y: 19, width: 640, height: 29))
        close.round(6, fill: Silver.wash, stroke: Silver.line)
        glass.add(close, NSRect(x: 723, y: 23, width: 34, height: 19))
        let gear = ActionButton("", icon: "gearshape", help: "Open settings  ⌘,", size: 17) { [weak self] in self?.preferences?() }
        glass.add(gear, NSRect(x: 769, y: 15, width: 36, height: 36))
        var x: CGFloat = 18
        for (i, scope) in Scope.allCases.enumerated() {
            let b = ActionButton(scope.name, size: 12.5) { [weak self] in self?.choose(scope) }
            b.chosen = i == 0
            let width: CGFloat = [47, 57, 76, 61, 61, 73][i]
            glass.add(b, NSRect(x: x, y: 65, width: width, height: 28))
            x += width + 4
            tabs.append(b)
        }
        glass.add(count, NSRect(x: 606, y: 72, width: 194, height: 18))
        Silver.hairline(glass, NSRect(x: 0, y: 106, width: 824, height: 1))
        Silver.hairline(glass, NSRect(x: 348, y: 107, width: 1, height: 381))
        Silver.hairline(glass, NSRect(x: 0, y: 488, width: 824, height: 1))
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("History"))
        column.width = 340
        column.resizingMask = .autoresizingMask
        list.addTableColumn(column)
        list.style = .plain
        list.rowHeight = 60
        list.intercellSpacing = .zero
        list.backgroundColor = .clear
        list.headerView = nil
        list.selectionHighlightStyle = .none
        list.focusRingType = .none
        list.allowsEmptySelection = false
        list.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        list.delegate = self
        list.dataSource = self
        list.target = self
        list.action = #selector(clicked)
        list.doubleAction = #selector(doubleClicked)
        list.setAccessibilityLabel("Clipboard results")
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        glass.add(scroll, NSRect(x: 4, y: 115, width: 340, height: 365))
        scroll.documentView = list
        list.frame.size.width = scroll.contentSize.width
        list.sizeLastColumnToFit()
        glass.add(empty, NSRect(x: 12, y: 282, width: 324, height: 21))
        glass.add(preview, preview.frame)
        preview.onPin = { [weak self] in self?.act(.pin) }
        preview.onCopy = { [weak self] in self?.act(.copy) }
        preview.onDelete = { [weak self] in self?.act(.delete) }
        glass.add(summary, NSRect(x: 22, y: 504, width: 392, height: 18))
        let pin = ActionButton("Pin   ⌘P", size: 12) { [weak self] in self?.act(.pin) }
        let copy = ActionButton("Copy   ⌘C", size: 12) { [weak self] in self?.act(.copy) }
        let nav = Silver.label("↑ ↓   Navigate", size: 12, color: Silver.secondary, align: .right)
        glass.add(nav, NSRect(x: 441, y: 504, width: 100, height: 20))
        glass.add(pin, NSRect(x: 555, y: 497, width: 68, height: 30))
        glass.add(copy, NSRect(x: 630, y: 497, width: 77, height: 30))
        glass.add(primary, NSRect(x: 719, y: 497, width: 86, height: 30))
        update(Results())
    }
    func open() {
        search.stringValue = ""
        category = .all
        for (i, b) in tabs.enumerated() { b.chosen = i == 0 }
        window.position()
        request()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(search)
        (search.currentEditor() as? NSTextView)?.insertionPointColor = Silver.bright
    }
    func hide() {
        guard window.isVisible else { return }
        window.orderOut(nil)
        didClose?()
        list.enumerateAvailableRowViews { row, _ in
            (row.view(atColumn: 0) as? ListCell)?.clear()
        }
        search.stringValue = ""
        update(Results())
    }
    func choose(_ scope: Scope) {
        category = scope
        for (i, b) in tabs.enumerated() { b.chosen = Scope.allCases[i] == scope }
        window.makeFirstResponder(search)
        request()
    }
    func controlTextDidChange(_ obj: Notification) { request() }
    func request() {
        pending = true
        primary.isEnabled = false
        filter?(search.stringValue, category)
    }
    func update(_ value: Results, preserve: Bool = false) {
        let keep = preserve ? selectedItem?.id : nil
        let old = selection
        pending = false
        results = value
        primary.isEnabled = results.count > 0
        count.stringValue = results.count == 1 ? "1 result" : "\(results.count.formatted()) results"
        updateStatus()
        selection = keep.flatMap { results.position(of: $0) } ?? (results.count == 0 ? -1 : (preserve ? min(max(0, old), results.count - 1) : 0))
        selecting = true
        list.reloadData()
        selecting = false
        empty.isHidden = results.count > 0
        if selection >= 0 { select(selection) }
        else if results.items.isEmpty {
            updateEmpty()
        } else {
            empty.stringValue = "No matches"
            preview.reset(title: "No matches", hint: "Try another term or choose All.")
        }
    }
    private func recordingChanged() {
        updateStatus()
        if results.items.isEmpty { updateEmpty() }
    }
    private func updateEmpty() {
        if needsAccess {
            empty.stringValue = "Clipboard access needed"
            preview.reset(title: "Allow clipboard access", hint: "Use the gear above to open Setup and check access.")
        } else if paused {
            empty.stringValue = "History paused"
            preview.reset(title: "Recording is paused", hint: "Resume from the menu bar to save new copies.")
        } else {
            empty.stringValue = "No copies yet"
            preview.reset()
        }
    }
    func message(_ text: String) { summary.stringValue = text; summary.toolTip = text }
    private func updateStatus() {
        if needsAccess { message("Clipboard access needed   ·   Open setup ⚙"); return }
        let n = results.items.count
        message("\(paused ? "Paused   ·   " : "")\(n.formatted()) \(n == 1 ? "item" : "items")   ·   \(Silver.bytes(results.totalBytes))")
    }
    func numberOfRows(in tableView: NSTableView) -> Int { results.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard results.hits.indices.contains(row) else { return nil }
        let cell = tableView.makeView(withIdentifier: .init("PointCell"), owner: self) as? ListCell ??
            ListCell(frame: NSRect(x: 0, y: 0, width: 340, height: 60))
        let item = results[row]
        cell.bind(item, selected: row == selection)
        if item.summary.kind == .image {
            let id = item.id
            detail?(item, 76) { [weak cell] detail in
                if case .image(let cg) = detail { cell?.picture(NSImage(cgImage: cg, size: .zero), id: id) }
            }
        }
        return cell
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        if !selecting && list.selectedRow >= 0 { select(list.selectedRow) }
    }
    @objc private func clicked() { window.makeFirstResponder(search) }
    @objc private func doubleClicked() { if list.clickedRow >= 0 { act(.paste) } }
    func select(_ row: Int) {
        guard results.hits.indices.contains(row) else { return }
        let old = selection
        selection = row
        selecting = true
        list.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        list.scrollRowToVisible(row)
        selecting = false
        for i in [old, row] where results.hits.indices.contains(i) {
            (list.view(atColumn: 0, row: i, makeIfNecessary: false) as? ListCell)?.highlight(i == row)
        }
        let item = results[row]
        preview.bind(item)
        if item.summary.kind == .image || item.summary.partial {
            let id = item.id
            detail?(item, 1000) { [weak self] in self?.preview.show($0, for: id) }
        }
    }
    func act(_ command: Action) {
        guard !pending, let item = selectedItem else { return }
        perform?(command, item)
    }
    func key(_ e: NSEvent) -> Bool {
        let flags = e.modifierFlags.intersection([.command, .option, .control, .shift])
        let command = flags == .command
        let char = e.charactersIgnoringModifiers?.lowercased() ?? ""
        if (window.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        if e.keyCode == 53 { hide(); return true }
        if e.keyCode == 51 {
            let plain = flags.isEmpty && !e.modifierFlags.contains(.function)
            guard command || (plain && (search.currentEditor()?.string ?? search.stringValue).isEmpty) else { return false }
            if !e.isARepeat { act(.delete) }
            return true
        }
        if e.keyCode == 36 || e.keyCode == 76 { act(command ? .plain : .paste); return true }
        if e.keyCode == 125 || e.keyCode == 126 {
            let next = point_step(Int32(selection), e.keyCode == 125 ? 1 : -1, Int32(results.count))
            select(Int(next))
            return true
        }
        if e.keyCode == 48 {
            let scopes = Scope.allCases
            let current = scopes.firstIndex(of: category) ?? 0
            choose(scopes[(current + (flags.contains(.shift) ? scopes.count - 1 : 1)) % scopes.count])
            return true
        }
        if command {
            switch char {
            case "p": act(.pin)
            case ",": preferences?()
            case "f": window.makeFirstResponder(search); search.selectText(nil)
            case "c":
                if let editor = window.firstResponder as? NSTextView, editor.selectedRange().length > 0 {
                    editor.copy(nil)
                } else { act(.copy) }
            case "v", "x", "a":
                let select: Selector = char == "v" ? #selector(NSText.paste(_:)) : char == "x" ? #selector(NSText.cut(_:)) : #selector(NSText.selectAll(_:))
                NSApp.sendAction(select, to: window.firstResponder, from: self)
            default:
                if let n = Int(char), (1...9).contains(n), n <= results.count {
                    select(n - 1)
                    act(.paste)
                } else { return false }
            }
            return true
        }
        return false
    }
}
