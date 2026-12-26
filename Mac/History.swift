import Foundation

enum Scope: UInt32, CaseIterable {
    case all = 0, text, images, links, code, pinned = 7
    var name: String { String(describing: self).capitalized }
}

struct Limits {
    var count: UInt64 = 10_000
    var bytes: UInt64 = 2 * 1024 * 1024 * 1024
    var days: UInt64 = 30
    func cutoff(at time: UInt64) -> UInt64 {
        days == 0 ? 0 : time - min(time, days * 86_400)
    }
}

struct Day {
    let today: UInt64
    let yesterday: UInt64
    init(_ now: Date = Date()) {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: now)
        today = UInt64(max(0, start.timeIntervalSince1970))
        yesterday = UInt64(max(0, (calendar.date(byAdding: .day, value: -1, to: start) ?? start).timeIntervalSince1970))
    }
}

struct Results {
    var items: [Item] = []
    var hits: [UInt32] = []
    var totalBytes: UInt64 = 0
    var count: Int { hits.count }
    subscript(_ index: Int) -> Item { items[Int(hits[index])] }
    func position(of id: UInt64) -> Int? { hits.firstIndex { items[Int($0)].id == id } }
}

private let locale = Locale(identifier: "en_US_POSIX")
func fold(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: locale)
}

final class Catalog {
    private(set) var items: [Item] = []
    private(set) var rows: [point_Row] = []
    private(set) var data: [UInt8] = []
    private(set) var totalBytes: UInt64 = 0
    private var discarded = 0
    private struct Page {
        let text: String
        let scope: Scope
        let today: UInt64
        let hits: [UInt32]
    }
    private var pages: [Page] = []
    private var nextPage = 0
    private func invalidate() {
        pages.removeAll(keepingCapacity: true)
        nextPage = 0
    }
    static func descriptor(_ item: Item) -> point_Row {
        point_Row(id: item.id, stamp: item.stamp, cost: item.size, start: 0, body: 0, end: 0, kind: item.summary.kind.rawValue,
                  pinned: item.pinned ? 1 : 0, partial: item.summary.partial ? 1 : 0, bits: .max)
    }
    private static func pack(_ item: Item, _ text: String, into buffer: inout [UInt8], full: Bool = false) -> point_Row {
        var r = descriptor(item)
        r.start = UInt32(buffer.count)
        buffer.append(contentsOf: fold(item.summary.source).utf8)
        r.body = UInt32(buffer.count)
        buffer.append(contentsOf: fold(text).utf8)
        if full { r.partial = 0 }
        if r.partial != 0, let sketch = item.summary.sketch, sketch.count == 128 {
            buffer.append(contentsOf: sketch)
            r.partial = 2
        }
        r.end = UInt32(buffer.count)
        if r.partial == 0 {
            let offset = Int(r.start)
            r.bits = buffer.withUnsafeBufferPointer { point_grams($0.baseAddress?.advanced(by: offset), $0.count - offset) }
            if blood_last_trap_code() != 0 { r.bits = .max }
        }
        return r
    }
    func append(_ item: Item) {
        invalidate()
        items.append(item)
        rows.append(Self.pack(item, item.summary.snippet, into: &data))
        totalBytes += item.size
    }
    func setPin(_ index: Int, value: Bool) {
        invalidate()
        items[index].pinned = value
        rows[index].pinned = value ? 1 : 0
    }
    func remove(_ ids: [UInt64]) {
        if ids.isEmpty { return }
        invalidate()
        if ids.count == 1, let i = rows.firstIndex(where: { $0.id == ids[0] }) {
            let row = rows.remove(at: i)
            items.remove(at: i)
            discarded += Int(row.end - row.start)
            totalBytes -= row.cost
        } else {
            let deleted = Set(ids)
            var write = 0
            for i in rows.indices {
                if deleted.contains(rows[i].id) {
                    discarded += Int(rows[i].end - rows[i].start)
                    totalBytes -= rows[i].cost
                } else {
                    if write != i {
                        rows[write] = rows[i]
                        items[write] = items[i]
                    }
                    write += 1
                }
            }
            rows.removeLast(rows.count - write)
            items.removeLast(items.count - write)
        }
        if discarded > min(data.count / 4, 524_288) {
            var fresh: [UInt8] = []
            fresh.reserveCapacity(data.count - discarded)
            for i in rows.indices {
                let r = rows[i]
                let offset = UInt32(fresh.count)
                fresh.append(contentsOf: data[Int(r.start)..<Int(r.end)])
                rows[i].start = offset
                rows[i].body = offset + (r.body - r.start)
                rows[i].end = UInt32(fresh.count)
            }
            data = fresh
            discarded = 0
        }
    }
    func evictions(at now: UInt64, limits: Limits, inserting: Item? = nil, replacing: UInt64? = nil) throws -> [UInt64] {
        var planned = rows
        if let replacing { planned.removeAll { $0.id == replacing } }
        if let inserting { planned.append(Self.descriptor(inserting)) }
        var discarded = [UInt64](repeating: 0, count: planned.count)
        let n = point_prune(planned, planned.count, limits.cutoff(at: now), limits.count, limits.bytes, &discarded, discarded.count)
        guard blood_last_trap_code() == 0, n >= 0 else { throw PointError.budget }
        discarded.removeLast(discarded.count - Int(n))
        if let inserting, discarded.contains(inserting.id) { throw PointError.budget }
        return discarded
    }
    func search(_ query: String, scope: Scope, day: Day, load: (UInt64) throws -> Data) throws -> Results {
        for page in pages where page.scope == scope && page.today == day.today && page.text == query {
            return Results(items: items, hits: page.hits, totalBytes: totalBytes)
        }
        let result = try scan(query, scope: scope, day: day, load: load)
        if query.utf8.count <= 256 {
            let page = Page(text: query, scope: scope, today: day.today, hits: result.hits)
            if pages.count < 6 {
                pages.append(page)
            } else {
                pages[nextPage] = page
                nextPage = (nextPage + 1) % pages.count
            }
        }
        return result
    }
    func scan(_ query: String, scope: Scope, day: Day, load: (UInt64) throws -> Data) throws -> Results {
        let word = Array(fold(query).utf8)
        var hits = [UInt32](repeating: 0, count: rows.count)
        let n = point_search(rows, rows.count, data, data.count, word, word.count, scope.rawValue, day.today, day.yesterday, &hits, hits.count)
        guard blood_last_trap_code() == 0, n >= 0 else { throw PointError.engine }
        var valid = 0
        for i in 0..<Int(n) {
            var index = hits[i]
            if index & 0x80000000 != 0 {
                index &= 0x7fffffff
                let item = items[Int(index)]
                let full = try load(item.id)
                var bytes: [UInt8] = []
                var r = Self.pack(item, String(decoding: full, as: UTF8.self), into: &bytes, full: true)
                var match: UInt32 = 0
                let count = point_search(&r, 1, bytes, bytes.count, word, word.count, scope.rawValue, day.today, day.yesterday, &match, 1)
                guard blood_last_trap_code() == 0, count >= 0 else { throw PointError.engine }
                if count == 0 { continue }
            }
            hits[valid] = index
            valid += 1
        }
        hits.removeLast(hits.count - valid)
        return Results(items: items, hits: hits, totalBytes: totalBytes)
    }
}

final class History {
    let vault: Vault
    private(set) var index = Catalog()
    var limits: Limits
    init(vault: Vault, limits: Limits = Limits(), now: Date = Date()) throws {
        self.vault = vault
        self.limits = limits
        try vault.read { index.append($0) }
        try prune(at: now)
    }
    func prune(at date: Date = Date()) throws {
        let drop = try index.evictions(at: UInt64(date.timeIntervalSince1970), limits: limits)
        if !drop.isEmpty {
            try vault.transaction { try vault.erase(drop) }
            index.remove(drop)
            vault.reclaim()
        }
    }
    @discardableResult func add(_ clip: Capture, at now: Date = Date()) throws -> Item {
        let stamp = UInt64(now.timeIntervalSince1970)
        let indexed = clip.indexed()
        let (item, discard) = try vault.transaction { () -> (Item, [UInt64]) in
            let (item, duplicate) = try vault.insert(indexed, stamp: stamp)
            var prune = try index.evictions(at: stamp, limits: limits, inserting: item, replacing: duplicate)
            try vault.erase(prune)
            if let duplicate { prune.append(duplicate) }
            return (item, prune)
        }
        index.remove(discard)
        index.append(item)
        if item.id.isMultiple(of: 128) { vault.reclaim() }
        return item
    }
    func search(_ text: String = "", scope: Scope = .all, day: Day = Day()) throws -> Results {
        try index.search(text, scope: scope, day: day, load: vault.load)
    }
    func pin(_ item: Item) throws {
        guard let i = index.items.firstIndex(where: { $0.id == item.id }) else { throw PointError.changed }
        let enabled = !index.items[i].pinned
        try vault.pin(item.id, value: enabled)
        index.setPin(i, value: enabled)
    }
    func remove(_ item: Item) throws {
        try vault.erase([item.id])
        index.remove([item.id])
    }
    func clear() throws {
        try vault.clear()
        index = Catalog()
    }
    func restore(_ item: Item) throws -> Capture {
        Capture(summary: item.summary, bytes: try vault.load(item.id))
    }
}
