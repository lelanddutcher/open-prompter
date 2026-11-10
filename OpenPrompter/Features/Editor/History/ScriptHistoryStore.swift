//
//  ScriptHistoryStore.swift
//  OpenPrompter
//
//  Paragraph-level version history for scripts, stored in SQLite.
//
//  Writers revise by paragraph, so the store keeps each script version as a
//  list of paragraphs, not as one blob or as lines. Storage is
//  content-addressed: a paragraph's text is stored once, under its SHA-256
//  hash, and every snapshot that contains it points at that row. Saving a
//  version where one paragraph changed adds one paragraph row, not a copy
//  of the whole script.
//
//  Schema:
//    paragraphs(hash TEXT PRIMARY KEY, text TEXT)
//    snapshots(id INTEGER PRIMARY KEY, script_key TEXT, created REAL,
//              label TEXT, word_count INTEGER)
//    snapshot_paragraphs(snapshot_id, ordinal, hash, separator)
//
//  `separator` (the newline and blank lines after a paragraph) is stored per
//  snapshot row, not in `paragraphs`. That keeps the text exact on restore,
//  and a change in blank lines alone does not create a new paragraph row.
//
//  Script key: callers pass `ScriptHistoryStore.key(for:)`, which is the
//  file's `standardizedFileURL.path`. A rename or move gives the script a new
//  key, so its earlier history no longer shows. That is a known limit.
//
//  Thread safety: every database call runs on one private serial queue, so
//  any thread can call the store. Snapshots are small and calls are fast.
//

import Foundation
import SQLite3

struct ScriptSnapshot: Identifiable, Hashable, Sendable {
    let id: Int64
    let scriptKey: String
    let created: Date
    let label: String?
    let wordCount: Int
}

enum ScriptHistoryError: Error, CustomStringConvertible {
    case sqlite(code: Int32, message: String)

    var description: String {
        switch self {
        case let .sqlite(code, message): return "SQLite error \(code): \(message)"
        }
    }
}

final class ScriptHistoryStore: @unchecked Sendable {
    typealias Snapshot = ScriptSnapshot

    /// The app-wide store at `Application Support/History/history.sqlite`.
    /// Falls back to an in-memory store if the file cannot be opened, so the
    /// editor never crashes because history is unavailable.
    static let shared: ScriptHistoryStore = {
        do {
            let support = try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask,
                appropriateFor: nil, create: true)
            let dir = support.appendingPathComponent("History", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return try ScriptHistoryStore(url: dir.appendingPathComponent("history.sqlite"))
        } catch {
            return try! ScriptHistoryStore.inMemory()
        }
    }()

    /// The history key for a script file. A renamed file gets a new key.
    static func key(for url: URL) -> String {
        url.standardizedFileURL.path
    }

    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "app.openprompter.script-history")

    /// Opens (or creates) the database file at `url`.
    convenience init(url: URL) throws {
        try self.init(path: url.path)
    }

    /// A private in-memory database. For tests and the fallback store.
    static func inMemory() throws -> ScriptHistoryStore {
        try ScriptHistoryStore(path: ":memory:")
    }

    private init(path: String) throws {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(path, &handle, flags, nil)
        guard rc == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            sqlite3_close(handle)
            throw ScriptHistoryError.sqlite(code: rc, message: message)
        }
        db = handle
        try exec("""
            PRAGMA journal_mode = WAL;
            PRAGMA foreign_keys = ON;
            CREATE TABLE IF NOT EXISTS paragraphs(
                hash TEXT PRIMARY KEY,
                text TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS snapshots(
                id INTEGER PRIMARY KEY,
                script_key TEXT NOT NULL,
                created REAL NOT NULL,
                label TEXT,
                word_count INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS snapshots_by_key ON snapshots(script_key, id);
            CREATE TABLE IF NOT EXISTS snapshot_paragraphs(
                snapshot_id INTEGER NOT NULL REFERENCES snapshots(id) ON DELETE CASCADE,
                ordinal INTEGER NOT NULL,
                hash TEXT NOT NULL REFERENCES paragraphs(hash),
                separator TEXT NOT NULL,
                PRIMARY KEY(snapshot_id, ordinal)
            );
            CREATE INDEX IF NOT EXISTS snapshot_paragraphs_by_hash ON snapshot_paragraphs(hash);
            """)
    }

    deinit {
        sqlite3_close(db)
    }

    // MARK: - Public API

    /// Saves `text` as a new snapshot of `scriptKey`. Returns nil, and writes
    /// nothing, when `text` equals the newest snapshot of that script.
    @discardableResult
    func saveSnapshot(scriptKey: String, text: String, label: String? = nil, date: Date = Date()) throws -> Snapshot? {
        try queue.sync {
            if let latest = try latestSnapshotID(scriptKey: scriptKey),
               try textLocked(of: latest) == text {
                return nil
            }
            let paragraphs = ParagraphSplitter.split(text)
            let wordCount = ParagraphSplitter.words(in: text).count

            try exec("BEGIN IMMEDIATE")
            do {
                let insertSnapshot = try prepare(
                    "INSERT INTO snapshots(script_key, created, label, word_count) VALUES(?, ?, ?, ?)")
                defer { sqlite3_finalize(insertSnapshot) }
                bind(insertSnapshot, 1, scriptKey)
                sqlite3_bind_double(insertSnapshot, 2, date.timeIntervalSince1970)
                bind(insertSnapshot, 3, label)
                sqlite3_bind_int64(insertSnapshot, 4, Int64(wordCount))
                try step(insertSnapshot, expect: SQLITE_DONE)
                let snapshotID = sqlite3_last_insert_rowid(db)

                let insertParagraph = try prepare(
                    "INSERT OR IGNORE INTO paragraphs(hash, text) VALUES(?, ?)")
                defer { sqlite3_finalize(insertParagraph) }
                let insertLink = try prepare(
                    "INSERT INTO snapshot_paragraphs(snapshot_id, ordinal, hash, separator) VALUES(?, ?, ?, ?)")
                defer { sqlite3_finalize(insertLink) }

                for (ordinal, paragraph) in paragraphs.enumerated() {
                    let hash = paragraph.hash
                    sqlite3_reset(insertParagraph)
                    bind(insertParagraph, 1, hash)
                    bind(insertParagraph, 2, paragraph.text)
                    try step(insertParagraph, expect: SQLITE_DONE)

                    sqlite3_reset(insertLink)
                    sqlite3_bind_int64(insertLink, 1, snapshotID)
                    sqlite3_bind_int64(insertLink, 2, Int64(ordinal))
                    bind(insertLink, 3, hash)
                    bind(insertLink, 4, paragraph.separator)
                    try step(insertLink, expect: SQLITE_DONE)
                }
                try exec("COMMIT")
                return Snapshot(id: snapshotID, scriptKey: scriptKey, created: date,
                                label: label, wordCount: wordCount)
            } catch {
                try? exec("ROLLBACK")
                throw error
            }
        }
    }

    /// Every snapshot of `scriptKey`, newest first.
    func snapshots(scriptKey: String) -> [Snapshot] {
        queue.sync {
            guard let stmt = try? prepare("""
                SELECT id, created, label, word_count FROM snapshots
                WHERE script_key = ? ORDER BY id DESC
                """) else { return [] }
            defer { sqlite3_finalize(stmt) }
            bind(stmt, 1, scriptKey)
            var result: [Snapshot] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                result.append(Snapshot(
                    id: sqlite3_column_int64(stmt, 0),
                    scriptKey: scriptKey,
                    created: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1)),
                    label: columnText(stmt, 2),
                    wordCount: Int(sqlite3_column_int64(stmt, 3))))
            }
            return result
        }
    }

    /// The exact script text of a snapshot. Nil if the snapshot does not exist.
    func text(of snapshotID: Int64) -> String? {
        queue.sync { try? textLocked(of: snapshotID) }
    }

    /// The snapshot's paragraphs, with sections, as the splitter returns them.
    func paragraphs(of snapshotID: Int64) -> [ScriptParagraph] {
        guard let text = text(of: snapshotID) else { return [] }
        return ParagraphSplitter.split(text)
    }

    /// Keeps the newest `keep` snapshots of `scriptKey` and deletes the rest.
    /// Paragraph rows that no snapshot uses any more are deleted too.
    func prune(scriptKey: String, keep: Int) throws {
        try queue.sync {
            try exec("BEGIN IMMEDIATE")
            do {
                let stmt = try prepare("""
                    DELETE FROM snapshots WHERE script_key = ?1 AND id NOT IN (
                        SELECT id FROM snapshots WHERE script_key = ?1
                        ORDER BY id DESC LIMIT ?2)
                    """)
                defer { sqlite3_finalize(stmt) }
                bind(stmt, 1, scriptKey)
                sqlite3_bind_int64(stmt, 2, Int64(max(0, keep)))
                try step(stmt, expect: SQLITE_DONE)
                try exec("""
                    DELETE FROM paragraphs
                    WHERE hash NOT IN (SELECT DISTINCT hash FROM snapshot_paragraphs)
                    """)
                try exec("COMMIT")
            } catch {
                try? exec("ROLLBACK")
                throw error
            }
        }
    }

    /// Number of stored paragraph rows. For tests of the dedupe.
    func paragraphRowCount() -> Int {
        queue.sync {
            guard let stmt = try? prepare("SELECT COUNT(*) FROM paragraphs") else { return 0 }
            defer { sqlite3_finalize(stmt) }
            return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
        }
    }

    // MARK: - Queue-confined helpers

    private func latestSnapshotID(scriptKey: String) throws -> Int64? {
        let stmt = try prepare("SELECT MAX(id) FROM snapshots WHERE script_key = ?")
        defer { sqlite3_finalize(stmt) }
        bind(stmt, 1, scriptKey)
        guard sqlite3_step(stmt) == SQLITE_ROW,
              sqlite3_column_type(stmt, 0) != SQLITE_NULL else { return nil }
        return sqlite3_column_int64(stmt, 0)
    }

    private func textLocked(of snapshotID: Int64) throws -> String? {
        let exists = try prepare("SELECT 1 FROM snapshots WHERE id = ?")
        defer { sqlite3_finalize(exists) }
        sqlite3_bind_int64(exists, 1, snapshotID)
        guard sqlite3_step(exists) == SQLITE_ROW else { return nil }

        let stmt = try prepare("""
            SELECT p.text, sp.separator FROM snapshot_paragraphs sp
            JOIN paragraphs p ON p.hash = sp.hash
            WHERE sp.snapshot_id = ? ORDER BY sp.ordinal
            """)
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, snapshotID)
        var text = ""
        while sqlite3_step(stmt) == SQLITE_ROW {
            text += (columnText(stmt, 0) ?? "") + (columnText(stmt, 1) ?? "")
        }
        return text
    }

    // MARK: - SQLite plumbing

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func error(_ code: Int32) -> ScriptHistoryError {
        .sqlite(code: code, message: String(cString: sqlite3_errmsg(db)))
    }

    private func exec(_ sql: String) throws {
        let rc = sqlite3_exec(db, sql, nil, nil, nil)
        guard rc == SQLITE_OK else { throw error(rc) }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer? {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK else { throw error(rc) }
        return stmt
    }

    private func step(_ stmt: OpaquePointer?, expect: Int32) throws {
        let rc = sqlite3_step(stmt)
        guard rc == expect else { throw error(rc) }
    }

    private func bind(_ stmt: OpaquePointer?, _ index: Int32, _ value: String?) {
        if let value {
            sqlite3_bind_text(stmt, index, value, -1, Self.transient)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func columnText(_ stmt: OpaquePointer?, _ index: Int32) -> String? {
        guard let cString = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cString)
    }
}
