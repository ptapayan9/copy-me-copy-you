import AppKit
import ImageIO
import UniformTypeIdentifiers

enum Kind: UInt32, Codable, CaseIterable {
    case text = 1, image, link, code, file, color
    var name: String {
        switch self {
        case .text: return "Text"
        case .image: return "Image"
        case .link: return "Link"
        case .code: return "Code"
        case .file: return "File"
        case .color: return "Color"
        }
    }
    var symbol: String {
        switch self {
        case .text: return "text.alignleft"
        case .image: return "photo"
        case .link: return "link"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .file: return "doc"
        case .color: return "swatchpalette"
        }
    }
}

struct Summary: Codable {
    let kind: Kind
    let format: String
    let source: String
    let bundle: String
    let snippet: String
    let partial: Bool
    var sketch: Data? = nil
    var width = 0
    var height = 0
    var title: String {
        if kind == .file, let file = URL(string: snippet) { return file.lastPathComponent }
        let line = snippet.prefix(140).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.isEmpty ? "Whitespace" : line
    }
    var swatch: NSColor? {
        guard kind == .color else { return nil }
        var hex = String(snippet.trimmingCharacters(in: .whitespacesAndNewlines).dropFirst())
        if hex.count < 5 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard let v = UInt32(hex.prefix(6), radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat(v >> 16) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
}

struct Item {
    let id: UInt64
    let stamp: UInt64
    var pinned: Bool
    let size: UInt64
    let summary: Summary
    var date: Date { Date(timeIntervalSince1970: TimeInterval(stamp)) }
}

struct Capture {
    static let maxBytes: UInt64 = 64 * 1024 * 1024
    static let maxText = 8 * 1024 * 1024
    static let formats: [NSPasteboard.PasteboardType] = [.png, .init("public.jpeg"), .init("public.heic"), .tiff, .init("com.compuserve.gif")]
    let summary: Summary
    let bytes: Data

    static func text(_ string: String, source: String, bundle: String = "", file: Bool = false) throws -> Capture {
        let size = string.utf8.count
        guard size > 0 else { throw PointError.unsupported }
        guard size <= maxText else { throw PointError.tooLarge }
        let bytes = Data(string.utf8)
        var boundary = min(bytes.count, 1024)
        while boundary < bytes.count && bytes[boundary] & 0xc0 == 0x80 { boundary -= 1 }
        let head = String(decoding: bytes.prefix(boundary), as: UTF8.self)
        let kind = file ? Kind.file : head.utf8.withContiguousStorageIfAvailable {
            Kind(rawValue: point_classify($0.baseAddress, $0.count)) ?? .text
        } ?? .text
        let summary = Summary(kind: kind, format: file ? "public.file-url" : "public.utf8-plain-text", source: source,
                              bundle: bundle, snippet: head, partial: size > 1024)
        return Capture(summary: summary, bytes: bytes)
    }

    func indexed() -> Capture {
        guard summary.partial && bytes.count <= 65_536 else { return self }
        var descriptor = summary
        let normalized = fold(String(decoding: bytes, as: UTF8.self))
        var sketch = [UInt8](repeating: 0, count: 128)
        let success = normalized.utf8.withContiguousStorageIfAvailable {
            point_sketch($0.baseAddress, $0.count, &sketch, sketch.count)
        }
        if success == true { descriptor.sketch = Data(sketch) }
        return Capture(summary: descriptor, bytes: bytes)
    }

    static func image(_ data: Data, format: String, source: String, bundle: String = "") throws -> Capture {
        guard data.count <= maxBytes else { throw PointError.tooLarge }
        guard Self.formats.contains(NSPasteboard.PasteboardType(format)),
              let image = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let detected = CGImageSourceGetType(image), detected as String == format,
              let info = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= 65536, h <= 65536, w * h <= 128_000_000 else { throw PointError.unsupported }
        let name = UTType(format)?.preferredFilenameExtension?.uppercased() ?? "Image"
        let summary = Summary(kind: .image, format: format, source: source, bundle: bundle,
                              snippet: "\(name) image · \(w) × \(h)", partial: false, width: w, height: h)
        return Capture(summary: summary, bytes: data)
    }
    static func thumbnail(_ data: Data, maxPixels: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels
        ]
        guard let image = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(image, 0, options as CFDictionary)
    }
    func put(on board: NSPasteboard, plain: Bool = false) throws -> Int {
        let item = NSPasteboardItem()
        switch summary.kind {
        case .image:
            let type = NSPasteboard.PasteboardType(summary.format)
            guard Self.formats.contains(type), item.setData(bytes, forType: type) else { throw PointError.unsupported }
        case .file where !plain:
            guard let file = String(data: bytes, encoding: .utf8), let url = URL(string: file), url.isFileURL,
                  item.setString(file, forType: .fileURL), item.setString(url.path, forType: .string) else { throw PointError.unsupported }
        default:
            guard var text = String(data: bytes, encoding: .utf8) else { throw PointError.unsupported }
            if summary.kind == .file { text = URL(string: text)?.path ?? text }
            guard item.setString(text, forType: .string) else { throw PointError.unsupported }
            if summary.kind == .link && !plain { item.setString(text, forType: .URL) }
        }
        board.prepareForNewContents(with: .currentHostOnly)
        guard board.writeObjects([item]) else { throw PointError.changed }
        return board.changeCount
    }
}

struct PasteboardReader {
    let board: NSPasteboard
    private(set) var count: Int
    init(_ board: NSPasteboard) {
        self.board = board
        count = board.changeCount
    }
    mutating func skipCurrent() { count = board.changeCount }
    mutating func skipOwn(_ stamp: Int) { count = stamp }
    static func allowed(_ source: String, _ types: [NSPasteboard.PasteboardType], _ excluded: String) -> Bool {
        let source = Array(source.lowercased().utf8)
        let tags = Array(types.map(\.rawValue).joined(separator: "\n").lowercased().utf8)
        let exclusions = Array(excluded.lowercased().utf8)
        return point_recordable(source, source.count, tags, tags.count, exclusions, exclusions.count)
    }
    mutating func poll(source: String, bundle: String, excluding: String) throws -> Capture? {
        let next = board.changeCount
        guard next != count else { return nil }
        count = next
        guard Self.allowed(bundle, [], excluding), Self.allowed(source, [], excluding),
              let types = board.types, Self.allowed(bundle, types, excluding) else { return nil }
        let reported = board.string(forType: .init("org.nspasteboard.source"))
        guard reported == nil || Self.allowed(reported!, types, excluding) else { return nil }
        let identifier = String((reported ?? bundle).prefix(200))
        let label = String(source.prefix(96))
        let clip: Capture?
        if types.contains(.fileURL), let url = board.string(forType: .fileURL), URL(string: url)?.isFileURL == true {
            clip = try Capture.text(url, source: label, bundle: identifier, file: true)
        } else if let type = Capture.formats.first(where: types.contains), let data = board.data(forType: type) {
            clip = try Capture.image(data, format: type.rawValue, source: label, bundle: identifier)
        } else if let text = board.string(forType: .string) ?? board.string(forType: .URL), !text.isEmpty {
            clip = try Capture.text(text, source: label, bundle: identifier)
        } else { clip = nil }
        return board.changeCount == next ? clip : nil
    }
}
