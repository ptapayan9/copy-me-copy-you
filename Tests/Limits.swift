import Foundation
import CryptoKit

enum CapacityChecks {
    static func run(path: String) throws {
        var log = ["metric,index,value"]
        func add(_ name: String, _ index: Int, _ v: UInt64) {
            log.append("\(name),\(index),\(v)")
        }
        let history = try History(vault: Vault(path: ":memory:", key: SymmetricKey(size: .bits256)))
        var protectedID: UInt64 = 0
        for i in 0..<10_032 {
            try autoreleasepool {
                let copy = try Capture.text("item-\(i) • \(Bench.fixture(i, seed: 18).summary.snippet)", source: "Editor")
                let start = ticks()
                let item = try history.add(copy)
                let elapsed = ticks() - start
                if i < 64 || (i >= 4900 && i < 4964) || i >= 9968 { add("insert_ns", i, elapsed) }
                if i == 0 {
                    protectedID = item.id
                    try history.pin(item)
                }
                if i == 5000 || i == 9999 { add("process_footprint", i, physicalBytes()) }
            }
        }
        try require(history.index.items.count == 10_000 && history.index.items.first?.id == protectedID, "10k limit or pin")
        try require(history.index.items[1].summary.snippet.hasPrefix("item-33 "), "evicted incorrect item")
        let text = try Capture.text(String(repeating: "a", count: Capture.maxText), source: "Terminal")
        try require(text.bytes.count == Capture.maxText, "8 MiB text")
        do {
            _ = try Capture.text(String(repeating: "a", count: Capture.maxText + 1), source: "Terminal")
            throw CheckFailed(reason: "oversized text accepted")
        } catch PointError.tooLarge {}
        do {
            _ = try Capture.image(Data(count: Int(Capture.maxBytes) + 1), format: "public.png", source: "Preview")
            throw CheckFailed(reason: "oversized image accepted")
        } catch PointError.tooLarge {}
        try history.clear()
        let payload = String(repeating: "if entry.active { print(entry.summary) }\n", count: 200)
        for i in 0..<500 { try history.add(.text(payload + " check-row-\(i)!", source: "Editor")) }
        let day = Day()
        for i in 0..<12 {
            let q = "check-row-\(i * 31)!"
            let start = ticks()
            let response = try history.search(q, day: day)
            add("long_500_ns", i, ticks() - start)
            try require(response.count == 1, "long history miss")
        }
        add("long_footprint", 500, physicalBytes())
        try history.clear()
        for i in 0..<500 {
            var varied = ""
            for j in 0..<55 {
                varied.append(Bench.fixture(i * 55 + j, seed: 71203).summary.snippet)
                varied.append("\n")
            }
            try history.add(.text(varied + " holdout-\(i)!", source: "Editor"))
        }
        for i in 0..<24 {
            let q = "holdout-\(i * 19)!"
            let start = ticks()
            let response = try history.search(q, day: day)
            add("varied_500_ns", i, ticks() - start)
            try require(response.count == 1 && response[0].summary.partial, "mixed long-text miss")
        }
        try history.clear()
        for i in 0..<100 {
            let prefix = String(repeating: "z", count: 1024 - (i % 4))
            let body = prefix + "🧤 e\u{301}cole — Zürich 東京 \(i)"
            let copy = try Capture.text(body, source: "Notes")
            try require(!copy.summary.snippet.contains("�"), "split UTF-8 in preview")
            try history.add(copy)
        }
        try require(history.search("🧤 ECOLE 東京").count == 100, "normalized long text")
        try require(history.search("nonsense").count == 0, "false long match")
        try log.joined(separator: "\n").appending("\n").write(toFile: path, atomically: true, encoding: .utf8)
        print("PASS limits • 10,032 insertions, 10,000 retained, oldest pin protected, 8 MiB text, oversize refusals, 500 long entries")
    }
}
