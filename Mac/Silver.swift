import AppKit

enum Silver {
    static func tone(_ value: Int, _ alpha: CGFloat = 1) -> NSColor {
        let v = CGFloat(value) / 255
        return NSColor(srgbRed: v, green: v, blue: v, alpha: alpha)
    }
    static let background = tone(0x13)
    static let dark = tone(0x1a)
    static let secondary = tone(0xb4)
    static let bright = tone(0xf4)
    static let muted = tone(0x9f)
    static let line = tone(255, 0.105)
    static let wash = tone(255, 0.066)
    static let clear = NSColor.clear
    static func icon(_ name: String, _ size: CGFloat = 15, weight: NSFont.Weight = .medium) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
    }
    static func label(_ value: String = "", size: CGFloat = 13, weight: NSFont.Weight = .regular,
                      color: NSColor = bright, align: NSTextAlignment = .left) -> NSTextField {
        let field = NSTextField(labelWithString: value)
        field.font = NSFont.systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.alignment = align
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        return field
    }
    static func hairline(_ parent: NSView, _ rect: NSRect) {
        let line = NSView()
        line.round(0, fill: Silver.line)
        parent.add(line, rect)
    }
    static func age(_ date: Date) -> String {
        let n = max(0, Int(-date.timeIntervalSinceNow))
        if n < 60 { return "Just now" }
        if n < 3600 { return "\(n / 60)m ago" }
        if n < 86400 && Calendar.current.isDateInToday(date) { return "\(n / 3600)h ago" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
    static func bytes(_ size: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
}

extension NSView {
    func add(_ child: NSView, _ rect: NSRect) {
        child.frame = rect
        addSubview(child)
    }
    func round(_ radius: CGFloat, fill: NSColor = .clear, stroke: NSColor = .clear) {
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = fill.cgColor
        layer?.borderColor = stroke.cgColor
        layer?.borderWidth = stroke == NSColor.clear ? 0 : 1
        layer?.masksToBounds = true
    }
}

class Surface: NSView {
    override var isFlipped: Bool { true }
}

final class Glass: Surface {
    private let frost = NSVisualEffectView()
    private let tint = CAGradientLayer()
    private let overlay = NSView()
    override init(frame: NSRect) {
        super.init(frame: frame)
        appearance = NSAppearance(named: .darkAqua)
        round(24, stroke: Silver.tone(255, 0.24))
        frost.material = .hudWindow
        frost.blendingMode = .behindWindow
        frost.state = .active
        frost.autoresizingMask = [.width, .height]
        add(frost, bounds)
        overlay.wantsLayer = true
        overlay.layer = tint
        overlay.autoresizingMask = [.width, .height]
        add(overlay, bounds)
        tint.startPoint = CGPoint(x: 0.12, y: 1)
        tint.endPoint = CGPoint(x: 0.75, y: 0)
        updateContrast()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(updateContrast),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }
    @objc private func updateContrast() {
        let fixed = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ||
                    NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        frost.isHidden = fixed
        tint.colors = [Silver.tone(0x25, fixed ? 1 : 0.62).cgColor, Silver.tone(0x13, fixed ? 1 : 0.72).cgColor,
                       Silver.tone(0x1d, fixed ? 1 : 0.68).cgColor]
        layer?.borderColor = Silver.tone(255, fixed ? 0.5 : 0.23).cgColor
    }
    required init?(coder: NSCoder) { nil }
    deinit { NSWorkspace.shared.notificationCenter.removeObserver(self) }
}

final class ActionButton: NSButton {
    enum Style { case plain, subtle, primary }
    private var handler: () -> Void
    private var style: Style
    private let pointSize: CGFloat
    private var caption: String
    private var over = false
    private var tracking: NSTrackingArea?
    var chosen = false { didSet { update() } }
    init(_ text: String, icon: String? = nil, help: String? = nil, size: CGFloat = 13, style: Style = .plain, action: @escaping () -> Void) {
        self.style = style
        self.pointSize = size
        caption = text
        handler = action
        super.init(frame: .zero)
        isBordered = false
        focusRingType = .exterior
        bezelStyle = .regularSquare
        setButtonType(.momentaryChange)
        target = self
        self.action = #selector(performAction)
        round(9)
        if let icon { setIcon(icon) }
        toolTip = help
        setAccessibilityLabel(help ?? text)
        update()
    }
    required init?(coder: NSCoder) { nil }
    func setIcon(_ name: String) {
        image = Silver.icon(name, pointSize)
        imagePosition = caption.isEmpty ? .imageOnly : .imageLeading
    }
    func rename(_ text: String) {
        caption = text
        setAccessibilityLabel(text)
        update()
    }
    func apply(_ style: Style) { self.style = style; update() }
    private func update() {
        let filled = chosen || style == .primary
        let fg = filled ? Silver.dark : (over ? Silver.bright : Silver.tone(0xd5))
        let bg = filled ? (over ? NSColor.white : Silver.bright) : (over ? Silver.tone(255, 0.14) : (style == .subtle ? Silver.wash : .clear))
        layer?.backgroundColor = bg.cgColor
        contentTintColor = fg
        attributedTitle = NSAttributedString(string: caption, attributes: [
            .font: NSFont.systemFont(ofSize: pointSize, weight: filled ? .semibold : .medium),
            .foregroundColor: fg
        ])
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { over = true; update() }
    override func mouseExited(with event: NSEvent) { over = false; update() }
    @objc private func performAction() { handler() }
}

class PanelWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var handle: ((NSEvent) -> Bool)?
    var dismissed: (() -> Void)?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, event.modifierFlags.contains(.command), handle?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown && handle?(event) == true { return }
        super.sendEvent(event)
    }
    override func resignKey() {
        super.resignKey()
        if isVisible { dismissed?() }
    }
    func configure() {
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        appearance = NSAppearance(named: .darkAqua)
    }
    func position() {
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main else { return }
        let f = screen.visibleFrame
        setFrameOrigin(NSPoint(x: round(f.midX - frame.width / 2), y: round(f.midY - frame.height / 2 + min(40, max(0, (f.height - frame.height) / 4)))))
    }
}
