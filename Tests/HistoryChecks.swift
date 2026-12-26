import AppKit
import CryptoKit
import SQLite3

func require(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    if try !condition() { throw CheckFailed(reason: message) }
}
struct CheckFailed: Error, CustomStringConvertible {
    let reason: String
    var description: String { reason }
}

enum HistoryChecks {
    static func run(root: URL, artwork: Data) throws {
        let key = SymmetricKey(size: .bits256)
        let path = root.appendingPathComponent("history.sqlite").path
        let secret = "History fixture: 26751E Élan 🧤"
        let original = try Capture.text(secret, source: "Notes")
        let picture = try Capture.image(artwork, format: "public.png", source: "Preview")
        do {
            _ = try Capture.image(artwork, format: "public.jpeg", source: "Test")
            throw CheckFailed(reason: "accepted mismatched image type")
        } catch PointError.unsupported {}
        do {
            _ = try Capture.image(Data("not an image".utf8), format: "public.png", source: "Test")
            throw CheckFailed(reason: "accepted invalid image data")
        } catch PointError.unsupported {}
        let long = String(repeating: "x", count: 1022) + "ABCDEF" + String(repeating: "語", count: 8000) + " Yarrow"
        let now = Date()
        do {
            let history = try History(vault: Vault(path: path, key: key))
            try require(history.search().count == 0, "fresh history")
            let a = try history.add(original)
            try history.pin(a)
            try history.add(picture)
            try history.add(.text(long, source: "Editor"))
            try history.add(original)
            let result = try history.search()
            try require(result.count == 3 && result[0].pinned && result[0].summary.snippet == secret, "deduplicate, move and keep pin")
            try require(history.search("elan", scope: .pinned).count == 1, "case and diacritic folding")
            try require(history.search("app:edit YARROW").count == 1, "search past preview")
            try require(history.search("xabcdef").count == 1, "match across snippet boundary")
            try require(history.search("yarrow", scope: .images).count == 0, "scope enforced")
            try require(history.search("absent").count == 0, "cold candidate rejected")
            try require(history.search("type:image app:prev").count == 1, "image and source")
            try require(history.search("🧤").count == 1, "emoji")
            try require(history.restore(result[1]).bytes == Data(long.utf8), "complete text")
        }
        for name in try FileManager.default.contentsOfDirectory(atPath: root.path) {
            let bytes = try Data(contentsOf: root.appendingPathComponent(name))
            try require(bytes.range(of: Data(secret.utf8)) == nil && bytes.range(of: Data("Yarrow".utf8)) == nil, "plaintext leak")
            try require(bytes.range(of: artwork[200..<712]) == nil, "image leak")
        }
        do {
            _ = try History(vault: Vault(path: path, key: SymmetricKey(size: .bits256)))
            throw CheckFailed(reason: "accepted wrong key")
        } catch PointError.damaged {}
        do {
            let history = try History(vault: Vault(path: path, key: key))
            let result = try history.search()
            try require(result.count == 3 && result[0].pinned, "state after restart")
            try require(history.restore(result[2]).bytes == artwork, "image exactly restored")
            try require(Capture.thumbnail(artwork, maxPixels: 64).map { max($0.width, $0.height) == 64 } == true, "bounded thumbnail")
            try history.remove(result[1])
            try require(history.search("yarrow").count == 0, "delete")
            history.limits.count = 1
            try history.prune()
            try require(history.search().count == 1, "retain pinned item")
            do {
                try history.add(picture)
                throw CheckFailed(reason: "pin eviction")
            } catch PointError.budget {}
            try require(history.search()[0].summary.snippet == secret, "rollback kept original")
        }
        do {
            let history = try History(vault: Vault(path: path, key: key))
            try require(history.search().count == 1, "transaction rollback on disk")
            let pinned = try history.search()[0]
            try history.pin(pinned)
            try history.prune(at: now.addingTimeInterval(32 * 86400))
            try require(history.search().count == 0, "expiration")
            for i in 0..<70 { try history.add(.text("line \(i)", source: "Notes")) }
            history.limits.count = 12
            try history.prune()
            try require(history.search("line 69").count == 1 && history.search().count == 12, "compacted index")
            try history.clear()
        }
        let clean = try History(vault: Vault(path: path, key: key))
        try require(clean.search().count == 0, "clear survived reopen")
        func disposition(_ requested: Bool, _ trusted: Bool, _ target: Int32, _ active: Int32, _ unchanged: Bool) -> UInt32 {
            point_restore(point_Focus(target: target, active: active, requested: requested, trusted: trusted, unchanged: unchanged))
        }
        try require(disposition(true, true, 5, 6, true) == 1 && disposition(true, true, 5, 5, true) == 2, "wrong destination guard")
        try require(disposition(true, false, 5, 5, true) == 1 && disposition(true, true, 5, 5, false) == 0, "permission and overwrite guards")
        print("PASS storage • encrypted reopen, wrong key, pins, Unicode and long text, full image, pruning, rollback, delete, clear, paste policy")
        try largePayloads(root: root)
        try privateStorage(root: root)
    }

    static func privateStorage(root: URL) throws {
        let folder = root.appendingPathComponent("Private", isDirectory: true)
        let file = folder.appendingPathComponent("History.sqlite")
        let key = SymmetricKey(size: .bits256)
        let manager = FileManager.default
        func permissions(_ url: URL) throws -> Int {
            try manager.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int ?? -1
        }
        do {
            let vault = try Vault.open(in: folder) { create in
                try require(create, "key needed for new database")
                return key
            }
            let history = try History(vault: vault)
            try history.add(.text("Private fixture", source: "Editor"))
            try require(permissions(folder) == 0o700 && permissions(file) == 0o600, "database permissions")
            for suffix in ["-wal", "-shm"] {
                let side = URL(fileURLWithPath: file.path + suffix)
                if manager.fileExists(atPath: side.path) {
                    try require(permissions(side) & 0o077 == 0, "shared SQLite sidecar")
                }
            }
        }
        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try manager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        do {
            let vault = try Vault.open(in: folder) { create in
                try require(!create, "refuse replacement key")
                return key
            }
            try require(History(vault: vault).search().count == 1, "private history reopen")
            try require(permissions(folder) == 0o700 && permissions(file) == 0o600, "repair loose permissions")
        }
        func refuse(_ url: URL) throws {
            do {
                _ = try Vault.open(in: url) { _ in throw CheckFailed(reason: "linked storage requested a key") }
                throw CheckFailed(reason: "accepted linked storage")
            } catch PointError.storage {}
        }
        let link = root.appendingPathComponent("DirLink")
        try manager.createSymbolicLink(at: link, withDestinationURL: folder)
        try refuse(link)
        for (i, suffix) in ["", "-wal", "-shm", "-journal"].enumerated() {
            let dir = root.appendingPathComponent("FileLink\(i)", isDirectory: true)
            try manager.createDirectory(at: dir, withIntermediateDirectories: false)
            try manager.createSymbolicLink(at: dir.appendingPathComponent("History.sqlite" + suffix), withDestinationURL: file)
            try refuse(dir)
        }
        let hard = root.appendingPathComponent("HardLink", isDirectory: true)
        try manager.createDirectory(at: hard, withIntermediateDirectories: false)
        try manager.linkItem(at: file, to: hard.appendingPathComponent("History.sqlite"))
        try refuse(hard)
        print("PASS privacy • owner-only files and directory, reopen, permission repair, symlink and hard link refusal")
    }

    static func largePayloads(root: URL) throws {
        let path = root.appendingPathComponent("large.sqlite").path
        let key = SymmetricKey(size: .bits256)
        let unit = 1_048_576
        var largest: Item?
        do {
            let history = try History(vault: Vault(path: path, key: key))
            for n in [unit - 1, unit, unit + 1, 2 * unit, 2 * unit + 13, Capture.maxText] {
                try autoreleasepool {
                    let text = String(repeating: "z", count: n - 4) + "tail"
                    let clip = try Capture.text(text, source: "Editor")
                    let item = try history.add(clip)
                    try require(history.restore(item).bytes == clip.bytes, "body mismatch at \(n)")
                    try require(history.add(clip).id == item.id, "large duplicate")
                    largest = item
                }
            }
        }
        let history = try History(vault: Vault(path: path, key: key))
        guard let item = largest else { throw CheckFailed(reason: "no large saved text") }
        try require(history.restore(item).bytes.count == Capture.maxText, "large restart")
        var connection: OpaquePointer?
        guard sqlite3_open_v2(path, &connection, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let connection else {
            throw CheckFailed(reason: "large test database")
        }
        defer { sqlite3_close(connection) }
        func execute(_ sql: String) throws {
            try require(sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK, "test fixture update")
        }
        try execute("DELETE FROM parts WHERE clip=\(item.id) AND part=1")
        try require(sqlite3_changes(connection) == 1, "missing test part")
        do {
            _ = try history.restore(item)
            throw CheckFailed(reason: "accepted incomplete content")
        } catch PointError.damaged {}
        try history.remove(item)
        try execute("DELETE FROM parts WHERE clip=\(item.id)")
        try require(sqlite3_changes(connection) == 0, "orphaned body after delete")
        try history.clear()
        try execute("DELETE FROM parts")
        try require(sqlite3_changes(connection) == 0, "orphaned body after clear")
        print("PASS large copies • 1 MiB boundaries, 8 MiB text round trip, duplicate, reopen, incomplete content refusal, cascading deletion")
    }

    static func privateBoard(artwork: Data) throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        var reader = PasteboardReader(board)
        func poll(_ label: String = "Notes", _ id: String = "com.apple.Notes", _ skip: String = "") throws -> Capture? {
            try reader.poll(source: label, bundle: id, excluding: skip)
        }
        try require(poll() == nil, "ignore stale copy")
        for tag in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType"] {
            board.clearContents()
            board.setString("sensitive", forType: .string)
            board.setData(Data([1]), forType: .init(tag))
            try require(poll() == nil, "secret type \(tag)")
        }
        board.clearContents()
        board.setString("sensitive", forType: .string)
        try require(poll("Passwords", "com.apple.Passwords") == nil, "excluded password manager")
        board.clearContents()
        board.setString("sensitive", forType: .string)
        try require(poll("Notes", "com.apple.Notes", "notes") == nil, "custom exclusion")
        board.clearContents()
        board.setString("https://example.com", forType: .string)
        try require(poll()?.summary.kind == .link && poll() == nil, "one observation")
        board.clearContents()
        board.setData(artwork, forType: .png)
        board.setString("https://example.com/image", forType: .string)
        guard let clip = try poll(), clip.bytes == artwork else { throw CheckFailed(reason: "image before URL") }
        let written = try clip.put(on: board)
        reader.skipOwn(written)
        try require(board.data(forType: .png) == artwork && poll() == nil, "own copy suppression")
        let code = try Capture.text("git status", source: "Editor")
        _ = try code.put(on: board)
        try require(poll()?.summary.kind == .code, "code classification")
        board.clearContents()
        board.setString("private pause", forType: .string)
        reader.skipCurrent()
        try require(poll() == nil, "paused copy suppression")
        print("PASS private pasteboard • copy, type priority, exact PNG, own write, exclusions, pause")
    }
}
