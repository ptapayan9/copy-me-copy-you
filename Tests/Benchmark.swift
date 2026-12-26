import Foundation
import CryptoKit
import Darwin

func physicalBytes(peak: Bool = false) -> UInt64 {
    var info = task_vm_info_data_t()
    var n = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
    let code = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n)
        }
    }
    precondition(code == KERN_SUCCESS)
    return peak ? UInt64(info.ledger_phys_footprint_peak) : info.phys_footprint
}

func ticks() -> UInt64 { DispatchTime.now().uptimeNanoseconds }

struct Sample {
    let task: String
    let rows: Int
    let mode: String
    let index: Int
    let ns: UInt64
    let hits: Int
    let signature: UInt64
    var line: String { "\(task),\(rows),\(mode),\(index),\(ns),\(hits),\(signature)" }
}

enum Bench {
    static let header = "task,rows,mode,trial,ns,count,signature"
    static let clock = Date(timeIntervalSince1970: 1_798_000_000)
    static func fixture(_ n: Int, seed: Int) -> Item {
        let i = (n &* 7919 &+ seed) % 1_000_003
        let group = i % 37
        let kind: Kind
        let app: String
        let content: String
        switch i % 10 {
        case 0, 1:
            app = "Preview"; kind = .image
            content = "PNG image · \(640 + i % 3000) × 1024"
        case 2, 3:
            app = "Safari"; kind = .link
            content = "https://example.test/team-\(group)/changes/\(i)?tab=review"
        case 4, 5:
            app = "Terminal"; kind = .code
            content = "git log feature-\(i) --oneline -- services/archive\(group)/src/imports/data.mjs"
        case 6:
            app = "Editor"; kind = .code
            content = "SELECT shipment_id, order_date FROM packages WHERE warehouse_id = \(i) AND team = \(group) ORDER BY order_date DESC;"
        default:
            app = "Notes"; kind = .text
            content = "Design review №\(i) · Café 🍃\n" + String(repeating: "Check the spacing on the navigation bar and test the empty state. ", count: 1 + (i % 7)) + " Batch \(group)."
        }
        return Item(id: UInt64(n + 1), stamp: UInt64(clock.timeIntervalSince1970) - UInt64(n * 21), pinned: i % 29 == 0, size: UInt64(content.utf8.count),
                    summary: Summary(kind: kind, format: "", source: app, bundle: "", snippet: content, partial: false))
    }
    static func searchFile(_ file: String, seed: Int, mode: String = "app") throws {
        var samples: [Sample] = []
        let day = Day(clock)
        for count in [100, 1_000, 10_000, 50_000] {
            let catalog = Catalog()
            let base = physicalBytes()
            let build = ticks()
            for i in 0..<count { catalog.append(fixture(i, seed: seed)) }
            let cost = ticks() - build
            let memory = physicalBytes()
            print("\(count) items • construct \(cost) ns • index bytes \(catalog.data.count) • process footprint \(base) → \(memory)")
            let queries: [(String, Scope)] = [
                ("", .all), ("git", .all), ("cafe", .all), ("type:image", .all), ("app:terminal log", .all),
                ("spacing empty", .text), ("ship", .code), ("pinned:true", .all), ("team-3/", .links),
                ("unmatched-588433", .all), ("a", .all), ("type:code import", .all),
                ("type:link", .pinned), ("🧤", .all), ("navigation", .all), ("archive21", .code),
                ("🍃", .text), ("review", .all), ("team-15/", .links), ("shipment_id 9", .all)
            ]
            @inline(never) func run(_ i: Int) throws -> Results {
                let (q, scope) = queries[i]
                return try catalog.search(q, scope: scope, day: day) { _ in throw CheckFailed(reason: "unexpected disk read") }
            }
            let expected = try queries.indices.map { try run($0).hits }
            for i in queries.indices {
                let q = queries[i]
                let actual = catalog.items.indices.reversed().filter { pos in
                    let item = catalog.items[pos], s = item.summary
                    if q.1 == .pinned && !item.pinned { return false }
                    if q.1 == .text && s.kind == .image { return false }
                    if (q.1 == .links || q.1 == .code) && s.kind.rawValue != q.1.rawValue { return false }
                    if q.0.isEmpty { return true }
                    let haystack = fold(s.source + "\n" + s.snippet)
                    return q.0.split(separator: " ").allSatisfy { value in
                        if value == "pinned:true" { return item.pinned }
                        if value.hasPrefix("type:") { return s.kind.name.lowercased() == value.dropFirst(5) }
                        if value.hasPrefix("app:") { return s.source.lowercased().contains(value.dropFirst(4)) }
                        return haystack.contains(value)
                    }
                }.map { UInt32($0) }
                try require(actual == expected[i], "search oracle \(count) / \(q.0)")
            }
            let checksums = expected.map { list in list.reduce(0 as UInt64) { $0 &* 31 &+ UInt64($1) } }
            if count >= 10000 {
                for (task, sequence) in [("batch_fresh", Array(queries.indices)), ("batch_revisit", [5, 8, 15, 10]), ("batch_blank", [0])] {
                    var signature: UInt64 = 0
                    let pool = (0..<80).map { sequence[($0 * 13) % sequence.count] }
                    for index in pool {
                        let a = expected[index]
                        signature = (signature &* 31) &+ UInt64(a.count) &+ UInt64(a.first ?? 0) &+ UInt64(a.last ?? 0)
                    }
                    for t in -4..<20 {
                        var actual: UInt64 = 0
                        let start = ticks()
                        for index in pool {
                            let a = try run(index).hits
                            actual = (actual &* 31) &+ UInt64(a.count) &+ UInt64(a.first ?? 0) &+ UInt64(a.last ?? 0)
                        }
                        let elapsed = ticks() - start
                        try require(signature == actual, "batch mismatch")
                        if t >= 0 {
                            samples.append(Sample(task: task, rows: count, mode: mode, index: t, ns: elapsed, hits: 80, signature: actual))
                        }
                    }
                    for index in sequence { try require(try run(index).hits == expected[index], "post-batch wrong answer") }
                }
            }
            for task in ["mixed", "revisit", "blank"] {
                var timings = [UInt64]()
                let trials = count > 10000 ? 80 : 200
                for t in -20..<trials {
                    let i = task == "blank" ? 0 : task == "revisit" ? [5, 8, 15, 10][(t+20) % 4] : ((t + 20) * 13) % queries.count
                    let start = ticks()
                    let hits = try run(i).hits
                    let elapsed = ticks() - start
                    try require(hits == expected[i], "wrong result: \(task)/\(t)")
                    if t >= 0 {
                        timings.append(elapsed)
                        samples.append(Sample(task: task, rows: count, mode: mode, index: t, ns: elapsed, hits: hits.count, signature: checksums[i]))
                    }
                }
                timings.sort()
                print("\(task): \(count) rows • median \(timings[(trials-1)/2]) ns • p95 \(timings[(trials*95-1)/100]) ns")
            }
        }
        try ([header] + samples.map(\.line)).joined(separator: "\n").appending("\n").write(toFile: file, atomically: true, encoding: .utf8)
    }
}
