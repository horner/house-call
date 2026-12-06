import Foundation
import SQLite3

private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

struct StoreError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Used from the monitor's main actor; SQLite also serializes simultaneous writers from other processes.
final class ObservationStore {
    private var db: OpaquePointer?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    static func defaultURL() throws -> URL {
        #if os(tvOS)
        let base = FileManager.SearchPathDirectory.cachesDirectory
        #else
        let base = FileManager.SearchPathDirectory.applicationSupportDirectory
        #endif
        let dir = try FileManager.default.url(for: base, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("House Call", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("observations.sqlite")
    }

    init(url: URL) throws {
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            let reason = error()
            sqlite3_close(db)
            db = nil
            throw reason
        }
        do {
            sqlite3_busy_timeout(db, 3000)
            try execute("PRAGMA journal_mode = WAL")
            try execute("""
                CREATE TABLE IF NOT EXISTS events (
                    seq INTEGER PRIMARY KEY, event_id TEXT NOT NULL UNIQUE,
                    time REAL NOT NULL, run_id TEXT, payload BLOB NOT NULL
                );
                CREATE INDEX IF NOT EXISTS events_run ON events(run_id, seq);
                CREATE INDEX IF NOT EXISTS events_time ON events(time);
                CREATE TABLE IF NOT EXISTS devices (id TEXT PRIMARY KEY, payload BLOB NOT NULL);
                CREATE TABLE IF NOT EXISTS runs (
                    id TEXT PRIMARY KEY, opening_id TEXT NOT NULL, started REAL NOT NULL, ended REAL
                );
                CREATE INDEX IF NOT EXISTS runs_time ON runs(started);
                CREATE TABLE IF NOT EXISTS observation_state (key TEXT PRIMARY KEY, value TEXT NOT NULL);
                """)
        } catch {
            sqlite3_close(db)
            db = nil
            throw error
        }
    }

    deinit { sqlite3_close(db) }

    private func error() -> StoreError {
        StoreError(message: db.map { String(cString: sqlite3_errmsg($0)) } ?? "Could not open observation database")
    }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error() }
    }

    private func statement<T>(_ sql: String, _ body: (OpaquePointer) throws -> T) throws -> T {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw error() }
        defer { sqlite3_finalize(stmt) }
        return try body(stmt)
    }

    private func bind(_ value: String?, to stmt: OpaquePointer, at index: Int32) throws {
        let status = value.map { sqlite3_bind_text(stmt, index, $0, -1, transient) } ?? sqlite3_bind_null(stmt, index)
        guard status == SQLITE_OK else { throw error() }
    }

    private func bind<T: Encodable>(payload: T, to stmt: OpaquePointer, at index: Int32) throws {
        let bytes = try encoder.encode(payload)
        let status = bytes.withUnsafeBytes { sqlite3_bind_blob(stmt, index, $0.baseAddress, Int32($0.count), transient) }
        guard status == SQLITE_OK else { throw error() }
    }

    private func finish(_ stmt: OpaquePointer) throws {
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw error() }
    }

    private func read<T: Decodable>(_ type: T.Type, from stmt: OpaquePointer) throws -> [T] {
        var rows: [T] = []
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_DONE: return rows
            case SQLITE_ROW:
                guard let ptr = sqlite3_column_blob(stmt, 0) else { throw StoreError(message: "Missing observation payload") }
                rows.append(try decoder.decode(T.self, from: Data(bytes: ptr, count: Int(sqlite3_column_bytes(stmt, 0)))))
            default: throw error()
            }
        }
    }

    func save(_ device: ObservedDevice) throws {
        try statement("INSERT INTO devices VALUES (?, ?) ON CONFLICT(id) DO UPDATE SET payload = excluded.payload") { stmt in
            try bind(device.id, to: stmt, at: 1)
            try bind(payload: device, to: stmt, at: 2)
            try finish(stmt)
        }
    }

    func devices() throws -> [ObservedDevice] {
        try statement("SELECT payload FROM devices ORDER BY id") { try read(ObservedDevice.self, from: $0) }
    }

    func add(_ event: HouseEvent) throws {
        try statement("INSERT INTO events (event_id, time, run_id, payload) VALUES (?, ?, ?, ?)") { stmt in
            try bind(event.id.uuidString, to: stmt, at: 1)
            sqlite3_bind_double(stmt, 2, event.time.timeIntervalSince1970)
            try bind(event.runID?.uuidString, to: stmt, at: 3)
            try bind(payload: event, to: stmt, at: 4)
            try finish(stmt)
        }
    }

    func recent(limit: Int = 500, runID: UUID? = nil) throws -> [HouseEvent] {
        let condition = runID == nil ? "" : " WHERE run_id = ?"
        return try statement("SELECT payload FROM events" + condition + " ORDER BY time DESC, seq DESC LIMIT ?") { stmt in
            if let runID { try bind(runID.uuidString, to: stmt, at: 1) }
            sqlite3_bind_int64(stmt, runID == nil ? 1 : 2, Int64(max(0, limit)))
            return try read(HouseEvent.self, from: stmt)
        }
    }

    func recentRuns() throws -> [HouseEvent] {
        try statement("SELECT e.payload FROM runs r JOIN events e ON e.event_id = r.opening_id ORDER BY r.started DESC LIMIT 100") {
            try read(HouseEvent.self, from: $0)
        }
    }

    func run(at time: Date) throws -> UUID? {
        try statement("SELECT id FROM runs WHERE started <= ? AND (ended IS NULL OR ended > ?) ORDER BY started DESC LIMIT 1") { stmt in
            sqlite3_bind_double(stmt, 1, time.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 2, time.timeIntervalSince1970)
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: return UUID(uuidString: String(cString: sqlite3_column_text(stmt, 0)))
            case SQLITE_DONE: return nil
            default: throw error()
            }
        }
    }

    func activeRun() throws -> UUID? {
        try statement("SELECT value FROM observation_state WHERE key = 'active_run'") { stmt in
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: return UUID(uuidString: String(cString: sqlite3_column_text(stmt, 0)))
            case SQLITE_DONE: return nil
            default: throw error()
            }
        }
    }

    func changeRun(to run: UUID?, marker: HouseEvent) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            if let run {
                guard try activeRun() == nil else { throw StoreError(message: "An observation window is already open.") }
                try statement("INSERT INTO runs (id, opening_id, started) VALUES (?, ?, ?)") { stmt in
                    try bind(run.uuidString, to: stmt, at: 1)
                    try bind(marker.id.uuidString, to: stmt, at: 2)
                    sqlite3_bind_double(stmt, 3, marker.time.timeIntervalSince1970)
                    try finish(stmt)
                }
                try statement("INSERT INTO observation_state VALUES ('active_run', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value") { stmt in
                    try bind(run.uuidString, to: stmt, at: 1)
                    try finish(stmt)
                }
            } else {
                guard let expected = marker.runID, try activeRun() == expected else {
                    throw StoreError(message: "The observation window has already changed.")
                }
                try statement("UPDATE runs SET ended = ? WHERE id = ?") { stmt in
                    sqlite3_bind_double(stmt, 1, marker.time.timeIntervalSince1970)
                    try bind(expected.uuidString, to: stmt, at: 2)
                    try finish(stmt)
                }
                try execute("DELETE FROM observation_state WHERE key = 'active_run'")
            }
            try add(marker)
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    func prune(olderThan date: Date) throws {
        // Expire a closed run as a unit, preserving its opening marker and the full story while retained.
        try execute("BEGIN IMMEDIATE")
        do {
            for sql in [
                "DELETE FROM events WHERE time < ? AND run_id IS NULL",
                "DELETE FROM events WHERE run_id IN (SELECT id FROM runs WHERE ended < ?)",
                "DELETE FROM runs WHERE ended < ?"
            ] {
                try statement(sql) { stmt in
                    sqlite3_bind_double(stmt, 1, date.timeIntervalSince1970)
                    try finish(stmt)
                }
            }
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }
}
