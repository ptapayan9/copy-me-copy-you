import AppKit

enum Detail {
    case image(CGImage)
    case text(String, truncated: Bool)
    case unavailable
}

final class ListCell: Surface {
    private let backing = NSView()
    private let glyph = NSImageView()
    private let name = Silver.label(size: 13, weight: .medium)
    private let info = Silver.label(size: 11.5, color: Silver.secondary)
    private let pin = NSImageView()
    private(set) var id: UInt64 = 0
    private var kind = Kind.text
    override init(frame: NSRect) {
        super.init(frame: frame)
        let w = frame.width
        identifier = NSUserInterfaceItemIdentifier("PointCell")
        backing.round(11)
        backing.autoresizingMask = [.width]
        add(backing, NSRect(x: 8, y: 2, width: w - 16, height: 56))
        glyph.imageScaling = .scaleProportionallyDown
        add(glyph, NSRect(x: 19, y: 13, width: 34, height: 34))
        name.autoresizingMask = [.width]
        info.autoresizingMask = [.width]
        add(name, NSRect(x: 64, y: 11, width: w - 98, height: 19))
        add(info, NSRect(x: 64, y: 32, width: w - 87, height: 16))
        pin.image = Silver.icon("pin.fill", 11)
        pin.autoresizingMask = [.minXMargin]
        add(pin, NSRect(x: w - 34, y: 21, width: 17, height: 17))
    }
    required init?(coder: NSCoder) { nil }
    func bind(_ item: Item, selected: Bool) {
        id = item.id
        kind = item.summary.kind
        name.stringValue = item.summary.title
        info.stringValue = "\(item.summary.source)  ·  \(Silver.age(item.date))"
        pin.isHidden = !item.pinned
        glyph.imageScaling = .scaleProportionallyDown
        glyph.image = kind == .color ? nil : Silver.icon(kind.symbol, 16)
        glyph.round(8, fill: item.summary.swatch ?? Silver.wash)
        glyph.contentTintColor = Silver.bright
        setAccessibilityLabel("\(kind.name), \(name.stringValue), \(info.stringValue)")
        highlight(selected)
    }
    func clear() {
        id = 0
        name.stringValue = ""
        info.stringValue = ""
        glyph.image = nil
        setAccessibilityLabel(nil)
    }
    func picture(_ image: NSImage, id: UInt64) {
        if self.id == id {
            glyph.imageScaling = .scaleProportionallyUpOrDown
            glyph.image = image
            glyph.contentTintColor = nil
        }
    }
    func highlight(_ selected: Bool) {
        backing.layer?.backgroundColor = (selected ? Silver.tone(0xe2) : .clear).cgColor
        name.textColor = selected ? Silver.background : Silver.bright
        info.textColor = selected ? Silver.tone(0x4b) : Silver.secondary
        pin.contentTintColor = selected ? Silver.dark : Silver.secondary
        if kind != .color {
            glyph.layer?.backgroundColor = (selected ? Silver.tone(0, 0.08) : Silver.wash).cgColor
            if kind != .image || glyph.image?.isTemplate == true {
                glyph.contentTintColor = selected ? Silver.dark : Silver.bright
            }
        }
    }
}

final class Preview: Surface {
    private let icon = NSImageView()
    private let title = Silver.label(size: 13.5, weight: .semibold)
    private let paper = Surface()
    private let image = NSImageView()
    private let text = NSTextView()
    private let scroll = NSScrollView()
    private let source = Silver.label(size: 12, weight: .medium, color: Silver.bright)
    private let date = Silver.label(size: 11.5, color: Silver.secondary)
    private let info = Silver.label(size: 11.5, color: Silver.secondary, align: .right)
    private let origin = NSImageView()
    private let emptyIcon = NSImageView()
    private let emptyTitle = Silver.label(size: 18, weight: .semibold, align: .center)
    private let emptyHint = Silver.label(size: 13, color: Silver.secondary, align: .center)
    private let showMore = Silver.label("Preview shortened · Copy keeps the full text", size: 11, color: Silver.secondary)
    private var selected: UInt64?
    private var icons = NSCache<NSString, NSImage>()
    var onPin: (() -> Void)?
    var onDelete: (() -> Void)?
    var onCopy: (() -> Void)?
    private lazy var pin = ActionButton("", icon: "pin", help: "Pin or unpin  ⌘P", size: 15) { [weak self] in self?.onPin?() }
    private lazy var remove = ActionButton("", icon: "trash", help: "Delete item  ⌘⌫ or ⌫ when search is empty", size: 14) { [weak self] in self?.onDelete?() }
    private lazy var copy = ActionButton("", icon: "doc.on.doc", help: "Copy  ⌘C", size: 15) { [weak self] in self?.onCopy?() }

    override init(frame: NSRect) {
        super.init(frame: frame)
        let w = frame.width, h = frame.height
        icons.countLimit = 20
        icon.contentTintColor = Silver.secondary
        add(icon, NSRect(x: 22, y: 18, width: 20, height: 20))
        add(title, NSRect(x: 49, y: 19, width: w - 200, height: 20))
        for (i, button) in [pin, copy, remove].enumerated() {
            add(button, NSRect(x: w - 125 + CGFloat(i * 36), y: 11, width: 32, height: 32))
        }
        paper.round(13, fill: Silver.tone(0, 0.21), stroke: Silver.tone(255, 0.07))
        add(paper, NSRect(x: 20, y: 52, width: w - 40, height: h - 123))
        image.imageScaling = .scaleProportionallyUpOrDown
        paper.add(image, paper.bounds.insetBy(dx: 8, dy: 8))
        image.round(7)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        paper.add(scroll, paper.bounds.insetBy(dx: 2, dy: 2))
        text.frame = scroll.bounds
        text.isEditable = false
        text.isSelectable = true
        text.isRichText = false
        text.drawsBackground = false
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainerInset = NSSize(width: 12, height: 15)
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.lineBreakMode = .byCharWrapping
        text.maxSize = NSSize(width: scroll.frame.width, height: CGFloat.greatestFiniteMagnitude)
        text.textColor = Silver.bright
        text.isAutomaticLinkDetectionEnabled = false
        scroll.documentView = text
        add(showMore, NSRect(x: 24, y: h - 69, width: w - 45, height: 15))
        add(origin, NSRect(x: 21, y: h - 49, width: 32, height: 32))
        add(source, NSRect(x: 61, y: h - 49, width: w * 0.52, height: 17))
        add(date, NSRect(x: 61, y: h - 31, width: w - 80, height: 17))
        add(info, NSRect(x: w - 200, y: h - 49, width: 180, height: 17))
        emptyIcon.image = Silver.icon("doc.on.clipboard", 38, weight: .light)
        emptyIcon.contentTintColor = Silver.secondary
        add(emptyIcon, NSRect(x: (w-64)/2, y: h/2-67, width: 64, height: 58))
        add(emptyTitle, NSRect(x: 8, y: h/2+3, width: w-16, height: 26))
        add(emptyHint, NSRect(x: 8, y: h/2+35, width: w-16, height: 20))
        reset()
    }
    required init?(coder: NSCoder) { nil }
    func reset(title: String = "Your history starts here", hint: String = "Copy some text or an image to see it here.") {
        selected = nil
        for child in subviews { child.isHidden = true }
        image.image = nil
        text.string = ""
        self.title.stringValue = ""
        source.stringValue = ""
        date.stringValue = ""
        info.stringValue = ""
        origin.image = nil
        emptyTitle.stringValue = title
        emptyHint.stringValue = hint
        emptyIcon.isHidden = false
        emptyTitle.isHidden = false
        emptyHint.isHidden = false
    }
    func bind(_ item: Item) {
        pin.setIcon(item.pinned ? "pin.fill" : "pin")
        guard selected != item.id else { return }
        selected = item.id
        for child in subviews { child.isHidden = false }
        emptyTitle.isHidden = true
        emptyHint.isHidden = true
        emptyIcon.isHidden = true
        showMore.isHidden = true
        let summary = item.summary
        icon.image = Silver.icon(summary.kind.symbol)
        title.stringValue = summary.kind.name
        source.stringValue = summary.source
        date.stringValue = item.date.formatted(date: .abbreviated, time: .shortened)
        info.stringValue = Silver.bytes(item.size)
        if summary.kind == .image {
            info.stringValue = "\(summary.width) × \(summary.height)  ·  \(Silver.bytes(item.size))"
        }
        origin.image = Silver.icon("app.dashed", 24)
        origin.contentTintColor = Silver.secondary
        if !summary.bundle.isEmpty {
            let key = summary.bundle as NSString
            if let cached = icons.object(forKey: key) { origin.image = cached; origin.contentTintColor = nil }
            else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: summary.bundle) {
                let appIcon = NSWorkspace.shared.icon(forFile: url.path)
                appIcon.size = NSSize(width: 32, height: 32)
                icons.setObject(appIcon, forKey: key)
                origin.image = appIcon
                origin.contentTintColor = nil
            }
        }
        paper.layer?.backgroundColor = (summary.swatch ?? Silver.tone(0, 0.21)).cgColor
        scroll.isHidden = summary.kind == .image
        image.isHidden = summary.kind != .image
        image.image = nil
        text.string = ""
        if summary.kind != .image {
            text.font = summary.kind == .code || summary.kind == .color ? .monospacedSystemFont(ofSize: 13, weight: .regular) : .systemFont(ofSize: 15)
            text.textColor = (summary.swatch?.brightnessComponent ?? 0) > 0.62 ? Silver.dark : Silver.bright
            show(.text(summary.snippet, truncated: summary.partial), for: item.id)
        }
    }
    func show(_ detail: Detail, for id: UInt64) {
        guard selected == id else { return }
        switch detail {
        case .image(let cg):
            image.image = NSImage(cgImage: cg, size: .zero)
        case .text(let s, let truncated):
            text.string = s
            text.scrollToBeginningOfDocument(nil)
            showMore.isHidden = !truncated
        case .unavailable:
            image.isHidden = true
            scroll.isHidden = false
            text.string = "Preview unavailable"
        }
    }
}
