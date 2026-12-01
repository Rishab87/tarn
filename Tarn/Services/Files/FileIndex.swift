// Switched off since 1 December 2026: macOS's own search covers finding files, so nothing in Tarn
// opens, builds or searches this index (an index left on disk by an earlier version stays
// untouched). Kept, with its unit tests, so Find can come back.
import Foundation
import SQLite3

/// What a search asks for: words to look for in names and text, and optional filters.
struct FileQuery: Equatable, Sendable {
    var words: [String] = []
    var kinds: Set<FileKind> = []
    var after: Date?
    var before: Date?

    var isEmpty: Bool { words.isEmpty && kinds.isEmpty && after == nil && before == nil }
}

/// One file the index knows about.
struct FileHit: Identifiable, Equatable, Sendable {
    var id: String { path }
    var path: String
    var name: String
    var kind: FileKind
    var size: Int64
    var date: Date?
    /// The part of the file's text that matched, with matches between « and ».
    var snippet: String
    /// Filled when the model picked this file: why, in one line.
    var why: String?

    var url: URL { URL(fileURLWithPath: path) }
    var folder: String { url.deletingLastPathComponent().path }
}

/// Size and modification time, enough to tell whether a file changed since it was indexed.
struct FileStamp: Equatable, Sendable {
    var size: Int64
    var modified: Double
}

/// The local index behind "find a file in plain words": one row per file in the watched
/// folders (path, name, kind, dates, size) and up to `maxText` characters of its text, searched
/// with SQLite's FTS5 full-text engine from the system library. It lives in Tarn's data folder.
/// Nothing in it comes from the model, so building it is cheap enough to run in the background.
actor FileIndex {
    static let maxText = 6000
    private var db: OpaquePointer?
    let url: URL

    init(url: URL) throws {
        self.url = url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(handle)
            throw ToolFailure("Tarn couldn’t open its file index.")
        }
        db = handle
        let schema = """
        PRAGMA journal_mode=WAL;
        PRAGMA synchronous=NORMAL;
        CREATE TABLE IF NOT EXISTS files(
            id INTEGER PRIMARY KEY, path TEXT NOT NULL UNIQUE, root TEXT NOT NULL, name TEXT NOT NULL,
            kind TEXT NOT NULL, size INTEGER NOT NULL, created REAL, modified REAL NOT NULL, content_date REAL, indexed REAL NOT NULL);
        CREATE INDEX IF NOT EXISTS files_root ON files(root);
        CREATE VIRTUAL TABLE IF NOT EXISTS search USING fts5(name, folder, text, tokenize='unicode61 remove_diacritics 2', prefix='2 3');
        CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT);
        """
        guard sqlite3_exec(handle, schema, nil, nil, nil) == SQLITE_OK else {
            sqlite3_close(handle)
            db = nil
            throw ToolFailure("Tarn couldn’t set up its file index.")
        }
    }

    deinit { sqlite3_close(db) }

    /// FTS5 ships in the macOS system SQLite; checked once so a future change fails loudly.
    static var hasFTS5: Bool { sqlite3_compileoption_used("ENABLE_FTS5") == 1 }

    // MARK: Writing

    func upsert(_ facts: FileFacts, root: String) {
        let path = facts.url.path
        let name = facts.url.lastPathComponent
        exec("BEGIN")
        run("""
            INSERT INTO files(path, root, name, kind, size, created, modified, content_date, indexed) VALUES(?,?,?,?,?,?,?,?,?)
            ON CONFLICT(path) DO UPDATE SET root=excluded.root, name=excluded.name, kind=excluded.kind, size=excluded.size,
              created=excluded.created, modified=excluded.modified, content_date=excluded.content_date, indexed=excluded.indexed
            """, [path, root, name, facts.kind.rawValue, facts.size, facts.created?.timeIntervalSince1970,
                  facts.modified?.timeIntervalSince1970 ?? 0, facts.contentDate?.timeIntervalSince1970, Date().timeIntervalSince1970])
        if let id = scalarInt("SELECT id FROM files WHERE path=?", [path]) {
            run("DELETE FROM search WHERE rowid=?", [id])
            let folder = URL(fileURLWithPath: path).deletingLastPathComponent().path
            let relFolder = folder.hasPrefix(root) ? String(folder.dropFirst(root.count)) : folder
            run("INSERT INTO search(rowid, name, folder, text) VALUES(?,?,?,?)",
                [id, Self.words(inName: name), relFolder.replacingOccurrences(of: "/", with: " "), String(facts.text.prefix(Self.maxText))])
        }
        exec("COMMIT")
        setMeta("updated", String(Date().timeIntervalSince1970))
    }

    func remove(path: String) {
        guard let id = scalarInt("SELECT id FROM files WHERE path=?", [path]) else { return }
        exec("BEGIN")
        run("DELETE FROM search WHERE rowid=?", [id])
        run("DELETE FROM files WHERE id=?", [id])
        exec("COMMIT")
        setMeta("updated", String(Date().timeIntervalSince1970))
    }

    /// Forgets every file under a watched folder.
    func removeRoot(_ root: String) {
        exec("BEGIN")
        run("DELETE FROM search WHERE rowid IN (SELECT id FROM files WHERE root=?)", [root])
        run("DELETE FROM files WHERE root=?", [root])
        exec("COMMIT")
        setMeta("updated", String(Date().timeIntervalSince1970))
    }

    func removeAll() {
        exec("DELETE FROM search; DELETE FROM files; DELETE FROM meta;")
        exec("VACUUM")
    }

    /// Folds the write-ahead log back into the database file, so the index's size on disk is
    /// what it holds rather than every write since launch.
    func checkpoint() { exec("PRAGMA wal_checkpoint(TRUNCATE)") }

    /// Gives the disk space of deleted rows back.
    func compact() { exec("INSERT INTO search(search) VALUES('optimize')"); exec("VACUUM") }

    // MARK: Reading

    func stamps(root: String) -> [String: FileStamp] {
        var out: [String: FileStamp] = [:]
        query("SELECT path, size, modified FROM files WHERE root=?", [root]) { st in
            out[Self.text(st, 0)] = FileStamp(size: sqlite3_column_int64(st, 1), modified: sqlite3_column_double(st, 2))
        }
        return out
    }

    func stamp(path: String) -> FileStamp? {
        var out: FileStamp?
        query("SELECT size, modified FROM files WHERE path=?", [path]) { st in
            out = FileStamp(size: sqlite3_column_int64(st, 0), modified: sqlite3_column_double(st, 1))
        }
        return out
    }

    func count(root: String? = nil) -> Int {
        if let root { return scalarInt("SELECT count(*) FROM files WHERE root=?", [root]) ?? 0 }
        return scalarInt("SELECT count(*) FROM files", []) ?? 0
    }

    var lastUpdate: Date? {
        var out: Date?
        query("SELECT value FROM meta WHERE key='updated'", []) { st in out = Double(Self.text(st, 0)).map(Date.init(timeIntervalSince1970:)) }
        return out
    }

    /// Files matching the query, best first. Words are matched as word starts anywhere in the
    /// name, folder or text, any of them (names count most). A file that matches more words, or
    /// matches in its name, ranks higher. With no words, the newest files that pass the filters.
    func search(_ q: FileQuery, limit: Int = 30) -> [FileHit] {
        var conditions: [String] = []
        var args: [Any?] = []
        let match = Self.matchExpression(q.words)
        if let match {
            conditions.append("search MATCH ?")
            args.append(match)
        }
        if !q.kinds.isEmpty {
            conditions.append("f.kind IN (\(q.kinds.map { _ in "?" }.joined(separator: ",")))")
            args += q.kinds.map(\.rawValue).sorted()
        }
        if q.after != nil || q.before != nil {
            let lo = q.after?.timeIntervalSince1970 ?? 0
            let hi = q.before?.timeIntervalSince1970 ?? 1e12
            // A file belongs to a time if it was made, changed, or taken then.
            conditions.append("((f.created BETWEEN ? AND ?) OR (f.modified BETWEEN ? AND ?) OR (f.content_date BETWEEN ? AND ?))")
            args += [lo, hi, lo, hi, lo, hi]
        }
        let whereSQL = conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND ")
        let order = match == nil ? "ORDER BY COALESCE(f.content_date, f.modified) DESC" : "ORDER BY bm25(search, 10.0, 3.0, 1.0), f.modified DESC"
        let snippet = match == nil ? "substr(search.text, 1, 160)" : "snippet(search, 2, '«', '»', '…', 14)"
        let sql = """
            SELECT f.path, f.name, f.kind, f.size, COALESCE(f.content_date, f.modified), \(snippet)
            FROM search JOIN files f ON f.id = search.rowid \(whereSQL) \(order) LIMIT \(max(1, min(limit, 200)))
            """
        var hits: [FileHit] = []
        query(sql, args) { st in
            hits.append(FileHit(path: Self.text(st, 0), name: Self.text(st, 1), kind: FileKind(rawValue: Self.text(st, 2)) ?? .other,
                                size: sqlite3_column_int64(st, 3), date: Date(timeIntervalSince1970: sqlite3_column_double(st, 4)),
                                snippet: FileReader.tidyWhitespace(Self.text(st, 5)).replacingOccurrences(of: "\n", with: " ")))
        }
        return hits
    }

    // MARK: Helpers

    /// "Invoice_Acme-2026.pdf" → "Invoice Acme 2026 pdf", and camelCase split, so names match words.
    static func words(inName name: String) -> String {
        name.replacing(/([a-z])([A-Z])/, with: { "\($0.1) \($0.2)" }).replacing(/[_\-.]+/, with: " ")
    }

    /// An FTS5 expression: each word as a quoted prefix ("ticket"*), joined with OR. Quoting
    /// keeps the person's words from being read as FTS5 syntax.
    static func matchExpression(_ words: [String]) -> String? {
        let terms = words.flatMap { $0.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }) }
            .map(String.init).filter { !$0.isEmpty }
        var seen = Set<String>()
        let unique = terms.filter { seen.insert($0).inserted }.prefix(24)
        guard !unique.isEmpty else { return nil }
        return unique.map { "\"\($0)\"*" }.joined(separator: " OR ")
    }

    private func setMeta(_ key: String, _ value: String) {
        run("INSERT INTO meta(key, value) VALUES(?, ?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", [key, value])
    }

    @discardableResult
    private func exec(_ sql: String) -> Bool { sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK }

    private func run(_ sql: String, _ args: [Any?]) {
        query(sql, args) { _ in }
    }

    private func scalarInt(_ sql: String, _ args: [Any?]) -> Int? {
        var out: Int?
        query(sql, args) { st in out = Int(sqlite3_column_int64(st, 0)) }
        return out
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func query(_ sql: String, _ args: [Any?], row: (OpaquePointer) -> Void) {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, let st else { return }
        defer { sqlite3_finalize(st) }
        for (i, a) in args.enumerated() {
            let n = Int32(i + 1)
            switch a {
            case let v as String: sqlite3_bind_text(st, n, v, -1, Self.transient)
            case let v as Int: sqlite3_bind_int64(st, n, Int64(v))
            case let v as Int64: sqlite3_bind_int64(st, n, v)
            case let v as Double: sqlite3_bind_double(st, n, v)
            default: sqlite3_bind_null(st, n)
            }
        }
        while sqlite3_step(st) == SQLITE_ROW { row(st) }
    }

    private static func text(_ st: OpaquePointer, _ col: Int32) -> String {
        sqlite3_column_text(st, col).map { String(cString: $0) } ?? ""
    }
}
