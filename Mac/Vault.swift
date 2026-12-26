import Foundation
import SQLite3
import Security
import CryptoKit
import Darwin

enum PointError: LocalizedError {
    case keychain(OSStatus), locked, storage, database, damaged, budget, engine, tooLarge, unsupported, changed

    var errorDescription: String? {
        switch self {
        case .keychain(let code): return "Couldn’t unlock the login keychain (\(code)). Unlock it, then try again."
        case .locked: return "History exists but its key is missing. Restore the original login keychain to continue."
        case .storage: return "History needs a private folder owned by this account. Check permissions and remove any links to other locations."
        case .database: return "Couldn’t update local history. Check free space and folder permissions."
        case .damaged: return "Couldn’t verify an encrypted entry. The original history was left in place."
        case .budget: return "History is full. Unpin or remove items to make space."
        case .engine: return "The clipboard engine couldn’t finish this request."
        case .tooLarge: return "Skipped a copy over the size limit."
        case .unsupported: return "This clipboard format can’t be restored."
        case .changed: return "The clipboard changed. Try again."
        }
    }
}

enum LoginKey {
    static func get(create: Bool) throws -> SymmetricKey {
        let request: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "dev.copyme.copyyou.history",
            kSecAttrAccount as String: "local-v1",
            kSecAttrSynchronizable as String: false
        ]
        var query = request
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecSuccess, let data = value as? Data, data.count == 32 {
            return SymmetricKey(data: data)
        }
        guard status == errSecItemNotFound else { throw PointError.keychain(status) }
        guard create else { throw PointError.locked }
        let key = SymmetricKey(size: .bits256)
        var entry = request
        entry[kSecAttrLabel as String] = "Copy Me Copy You • Local history"
        entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        entry[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        let added = SecItemAdd(entry as CFDictionary, nil)
        guard added == errSecSuccess else { throw PointError.keychain(added) }
        return key
    }
}

private final class Statement {
    private let handle: OpaquePointer
    init(_ db: OpaquePointer, _ sql: String) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw PointError.database }
        handle = stmt
    }
    deinit { sqlite3_finalize(handle) }
    func number(_ position: Int32, _ value: UInt64) throws {
        guard let n = Int64(exactly: value), sqlite3_bind_int64(handle, position, n) == SQLITE_OK else { throw PointError.database }
    }
    func bytes(_ position: Int32, _ value: Data) throws {
        let result = value.withUnsafeBytes {
            sqlite3_bind_blob(handle, position, $0.baseAddress, Int32($0.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        guard result == SQLITE_OK else { throw PointError.database }
    }
    @discardableResult func next() throws -> Bool {
        switch sqlite3_step(handle) {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: throw PointError.database
        }
    }
    func reset() throws {
        guard sqlite3_reset(handle) == SQLITE_OK else { throw PointError.database }
    }
    func integer(_ index: Int32) throws -> UInt64 {
        guard let n = UInt64(exactly: sqlite3_column_int64(handle, index)) else { throw PointError.damaged }
        return n
    }
    func blob(_ index: Int32, limit: Int = 32_768) throws -> Data {
        let n = Int(sqlite3_column_bytes(handle, index))
        guard n > 0, n <= limit, let p = sqlite3_column_blob(handle, index) else { throw PointError.damaged }
        return Data(bytes: p, count: n)
    }
}

final class Vault {
    private static let chunkSize = 1_048_576
    private let db: OpaquePointer
    private let aes: SymmetricKey
    private let identity: SymmetricKey
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    static func canonicalParent(_ url: URL) throws -> URL {
        guard let path = realpath(url.path, nil) else { throw PointError.storage }
        defer { free(path) }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }
    static func open() throws -> Vault {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let dir = try canonicalParent(support).appendingPathComponent("Copy Me Copy You", isDirectory: true)
        return try open(in: dir, keySource: LoginKey.get)
    }

    static func open(in location: URL, keySource: (Bool) throws -> SymmetricKey) throws -> Vault {
        var dir = location
        guard mkdir(dir.path, 0o700) == 0 || errno == EEXIST else { throw PointError.storage }
        let folder = Darwin.open(dir.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folder >= 0 else { throw PointError.storage }
        defer { Darwin.close(folder) }
        var info = stat()
        guard fstat(folder, &info) == 0, info.st_uid == geteuid(), fchmod(folder, 0o700) == 0 else {
            throw PointError.storage
        }
        func protect(_ name: String) throws -> Bool {
            let fd = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else {
                if errno == ENOENT { return false }
                throw PointError.storage
            }
            defer { Darwin.close(fd) }
            var file = stat()
            guard fstat(fd, &file) == 0, file.st_uid == geteuid(),
                  file.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), file.st_nlink == 1,
                  fchmod(fd, 0o600) == 0 else { throw PointError.storage }
            return true
        }
        let name = "History.sqlite"
        let exists = try protect(name)
        for suffix in ["-wal", "-shm", "-journal"] {
            if try protect(name + suffix), !exists { throw PointError.storage }
        }
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try dir.setResourceValues(attributes)
        let key = try keySource(!exists)
        if !exists {
            let fd = openat(folder, name, O_CREAT | O_EXCL | O_NOFOLLOW | O_RDWR | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw PointError.storage }
            Darwin.close(fd)
        }
        return try Vault(path: dir.appendingPathComponent(name).path, key: key)
    }

    init(path: String, key: SymmetricKey) throws {
        aes = HKDF<SHA256>.deriveKey(inputKeyMaterial: key, info: Data("point.v1.sealed".utf8), outputByteCount: 32)
        identity = HKDF<SHA256>.deriveKey(inputKeyMaterial: key, info: Data("point.v1.identity".utf8), outputByteCount: 32)
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_NOFOLLOW
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw PointError.database
        }
        db = handle
        sqlite3_busy_timeout(db, 1500)
        try execute("""
        PRAGMA auto_vacuum=INCREMENTAL;
        PRAGMA journal_mode=WAL;
        PRAGMA wal_autocheckpoint=256;
        PRAGMA journal_size_limit=4194304;
        PRAGMA synchronous=FULL;
        PRAGMA secure_delete=ON;
        PRAGMA cache_size=-1024;
        PRAGMA temp_store=MEMORY;
        PRAGMA trusted_schema=OFF;
        PRAGMA foreign_keys=ON;
        CREATE TABLE IF NOT EXISTS clips(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            sequence INTEGER UNIQUE NOT NULL,
            fingerprint BLOB UNIQUE NOT NULL,
            stamp INTEGER NOT NULL,
            pin INTEGER NOT NULL,
            size INTEGER NOT NULL,
            summary BLOB NOT NULL,
            content BLOB NOT NULL
        );
        CREATE TABLE IF NOT EXISTS parts(
            clip INTEGER NOT NULL REFERENCES clips(id) ON DELETE CASCADE,
            part INTEGER NOT NULL,
            payload BLOB NOT NULL,
            PRIMARY KEY(clip, part)
        ) WITHOUT ROWID;
        """)
    }
    deinit { sqlite3_close(db) }
    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw PointError.database }
    }
    func transaction<T>(_ block: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let output = try block()
            try execute("COMMIT")
            return output
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }
    private func seal(_ data: Data, _ fingerprint: Data, _ field: UInt8) throws -> Data {
        guard let sealed = try AES.GCM.seal(data, using: aes, authenticating: fingerprint + Data([field])).combined else {
            throw PointError.damaged
        }
        return sealed
    }
    private func open(_ data: Data, _ fingerprint: Data, _ field: UInt8) throws -> Data {
        do {
            return try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: aes, authenticating: fingerprint + Data([field]))
        } catch { throw PointError.damaged }
    }
    func read(_ consume: (Item) throws -> Void) throws {
        let q = try Statement(db, "SELECT id, fingerprint, stamp, pin, size, summary FROM clips ORDER BY sequence")
        while try q.next() {
            let raw = try open(q.blob(5), q.blob(1, limit: 32), 1)
            let summary = try decoder.decode(Summary.self, from: raw)
            let size = try q.integer(4)
            let stamp = try q.integer(2)
            guard size <= Capture.maxBytes, stamp < 253402300800 else { throw PointError.damaged }
            try consume(Item(id: q.integer(0), stamp: stamp, pinned: q.integer(3) != 0, size: size, summary: summary))
        }
    }
    private func context(_ fingerprint: Data, _ size: Int, _ index: Int) -> Data {
        var tag = fingerprint
        withUnsafeBytes(of: UInt64(size).bigEndian) { tag.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt64(index).bigEndian) { tag.append(contentsOf: $0) }
        return tag
    }
    private func storeParts(_ bytes: Data, id: UInt64, fingerprint: Data) throws {
        let q = try Statement(db, "INSERT INTO parts(clip, part, payload) VALUES(?,?,?)")
        try q.number(1, id)
        for (index, offset) in stride(from: 0, to: bytes.count, by: Self.chunkSize).enumerated() {
            let start = bytes.startIndex + offset
            let part = bytes[start..<min(bytes.endIndex, start + Self.chunkSize)]
            try q.number(2, UInt64(index))
            try q.bytes(3, seal(part, context(fingerprint, bytes.count, index), 3))
            try q.next()
            try q.reset()
        }
    }
    private func readParts(_ id: UInt64, size: Int, fingerprint: Data) throws -> Data {
        let q = try Statement(db, "SELECT part, payload FROM parts WHERE clip=? ORDER BY part")
        try q.number(1, id)
        var result = Data()
        result.reserveCapacity(size)
        var index = 0
        while try q.next() {
            guard result.count < size, try q.integer(0) == UInt64(index) else { throw PointError.damaged }
            let part = try open(q.blob(1, limit: Self.chunkSize + 64), context(fingerprint, size, index), 3)
            guard part.count == min(Self.chunkSize, size - result.count) else { throw PointError.damaged }
            result.append(part)
            index += 1
        }
        guard result.count == size else { throw PointError.damaged }
        return result
    }
    func load(_ id: UInt64) throws -> Data {
        let q = try Statement(db, "SELECT fingerprint, size, length(content), content FROM clips WHERE id=?")
        try q.number(1, id)
        guard try q.next() else { throw PointError.changed }
        let fingerprint = try q.blob(0, limit: 32)
        let size = try q.integer(1)
        guard size > 0, size <= Capture.maxBytes else { throw PointError.damaged }
        if try q.integer(2) == 0 { return try readParts(id, size: Int(size), fingerprint: fingerprint) }
        let data = try open(q.blob(3, limit: Int(size) + 64), fingerprint, 2)
        guard data.count == size else { throw PointError.damaged }
        return data
    }
    func insert(_ clip: Capture, stamp: UInt64) throws -> (item: Item, duplicate: UInt64?) {
        var hasher = HMAC<SHA256>(key: identity)
        hasher.update(data: Data(clip.summary.format.utf8))
        hasher.update(data: Data([0]))
        hasher.update(data: clip.bytes)
        let fingerprint = Data(hasher.finalize())
        let lookup = try Statement(db, "SELECT id, pin FROM clips WHERE fingerprint=?")
        try lookup.bytes(1, fingerprint)
        let found = try lookup.next()
        let previous = found ? try lookup.integer(0) : nil
        let pinned = found ? try lookup.integer(1) : 0
        try lookup.reset()
        let summary = try seal(encoder.encode(clip.summary), fingerprint, 1)
        let size = UInt64(clip.bytes.count)
        if let previous {
            let move = try Statement(db, "UPDATE clips SET sequence=(SELECT MAX(sequence)+1 FROM clips), stamp=?, summary=? WHERE id=?")
            try move.number(1, stamp)
            try move.bytes(2, summary)
            try move.number(3, previous)
            try move.next()
            return (Item(id: previous, stamp: stamp, pinned: pinned != 0, size: size, summary: clip.summary), previous)
        }
        let split = clip.bytes.count > Self.chunkSize && sqlite3_get_autocommit(db) == 0
        let body = split ? "zeroblob(0)" : "?"
        let q = try Statement(db, "INSERT INTO clips(sequence,fingerprint,stamp,pin,size,summary,content) VALUES((SELECT IFNULL(MAX(sequence),0)+1 FROM clips),?,?,0,?,?,\(body))")
        try q.bytes(1, fingerprint)
        try q.number(2, stamp)
        try q.number(3, size)
        try q.bytes(4, summary)
        if !split { try q.bytes(5, seal(clip.bytes, fingerprint, 2)) }
        try q.next()
        let id = UInt64(sqlite3_last_insert_rowid(db))
        if split { try storeParts(clip.bytes, id: id, fingerprint: fingerprint) }
        return (Item(id: id, stamp: stamp, pinned: false, size: size, summary: clip.summary), nil)
    }
    func pin(_ id: UInt64, value: Bool) throws {
        let q = try Statement(db, "UPDATE clips SET pin=? WHERE id=?")
        try q.number(1, value ? 1 : 0)
        try q.number(2, id)
        try q.next()
    }
    func erase(_ ids: [UInt64]) throws {
        guard !ids.isEmpty else { return }
        let q = try Statement(db, "DELETE FROM clips WHERE id=?")
        for id in ids {
            try q.number(1, id)
            try q.next()
            try q.reset()
        }
    }
    func reclaim() {
        try? execute("PRAGMA incremental_vacuum(2048); PRAGMA wal_checkpoint(TRUNCATE)")
    }
    func clear() throws {
        try execute("DELETE FROM clips")
        try? execute("PRAGMA incremental_vacuum; PRAGMA wal_checkpoint(TRUNCATE)")
    }
}
