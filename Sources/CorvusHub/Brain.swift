import CSQLite
import Foundation

struct BrainNode: Codable, Identifiable {
    var id = UUID().uuidString.lowercased()
    var type: String
    var agent: String
    var created_at = Date().timeIntervalSince1970
    var tokens_in = 0
    var tokens_out = 0
    var cost: Double?
    var status = "ready"
    var crow_payload: String?
    var raw_text: String
    var project = ""
}

struct BrainEdge: Codable {
    let source: String
    let target: String
    let kind: String
}

struct Envelope: Codable {
    var id = UUID().uuidString.lowercased()
    var parent_id: String?
    var from: String
    var to: String
    var ctrl: String
    var topic: String
    var codec = "raw"
    var payload: String
    var raw_tokens = 0
    var sent_tokens = 0

    func validate() throws {
        for value in [id, from, to, topic] + [parent_id].compactMap({ $0 }) {
            guard value.range(of: #"^[A-Za-z0-9][A-Za-z0-9_./:-]{0,127}$"#, options: .regularExpression) != nil else {
                throw HubError("Invalid envelope identifier.")
            }
        }
        guard ["REQ", "ACK", "NACK", "INTERRUPT", "BUSY", "DONE"].contains(ctrl),
              ["raw", "crow-v0"].contains(codec), raw_tokens >= 0, sent_tokens >= 0,
              payload.utf8.count <= 48000,
              ctrl == "REQ" || parent_id != nil, id != parent_id else { throw HubError("Invalid envelope.") }
    }
}

final class BrainStore: @unchecked Sendable {
    private let lock = NSRecursiveLock()
    private var db: OpaquePointer?
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    static var path: URL { HubPaths.root.appendingPathComponent("brain.db") }

    init(path: URL = BrainStore.path) throws {
        guard sqlite3_open_v2(path.path, &db, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(db)
            throw HubError("Cannot open brain.db.")
        }
        sqlite3_busy_timeout(db, 4000)
        chmod(path.path, 0o600)
        guard let schema = HubResources.bundle.url(forResource: "schema", withExtension: "sql"),
              let source = try? String(contentsOf: schema, encoding: .utf8),
              sqlite3_exec(db, source, nil, nil, nil) == SQLITE_OK else {
            let error = failure
            sqlite3_close(db)
            db = nil
            throw error
        }
    }

    deinit { sqlite3_close(db) }

    private var failure: HubError { HubError(sqlite3_errmsg(db).map { String(cString: $0) } ?? "SQLite error.") }

    func revision() throws -> String {
        lock.lock()
        defer { lock.unlock() }
        return "\(sqlite3_total_changes64(db)):" + (try query("PRAGMA data_version").first?["data_version"] ?? "")
    }

    func run(_ sql: String, _ params: [Any?] = []) throws {
        _ = try query(sql, params)
    }

    func query(_ sql: String, _ params: [Any?] = []) throws -> [[String: String]] {
        lock.lock()
        defer { lock.unlock() }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw failure }
        defer { sqlite3_finalize(stmt) }
        for (index, value) in params.enumerated() {
            let key = Int32(index + 1)
            let result: Int32
            switch value {
            case let string as String: result = sqlite3_bind_text(stmt, key, string, Int32(string.utf8.count), transient)
            case let int as Int: result = sqlite3_bind_int64(stmt, key, Int64(int))
            case let double as Double: result = sqlite3_bind_double(stmt, key, double)
            default: result = sqlite3_bind_null(stmt, key)
            }
            guard result == SQLITE_OK else { throw failure }
        }
        var rows: [[String: String]] = []
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_DONE: return rows
            case SQLITE_ROW:
                var row: [String: String] = [:]
                for index in 0..<sqlite3_column_count(stmt) {
                    if let key = sqlite3_column_name(stmt, index), let value = sqlite3_column_text(stmt, index) {
                        let bytes = UnsafeBufferPointer(start: value, count: Int(sqlite3_column_bytes(stmt, index)))
                        row[String(cString: key)] = String(decoding: bytes, as: UTF8.self)
                    }
                }
                rows.append(row)
            default: throw failure
            }
        }
    }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        if sqlite3_get_autocommit(db)==0 { return try body() }
        try run("BEGIN IMMEDIATE")
        do {
            let value = try body()
            try run("COMMIT")
            return value
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    func put(_ n: BrainNode) throws {
        try run("""
        INSERT INTO nodes VALUES(?,?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET status=excluded.status, raw_text=excluded.raw_text,
          tokens_in=excluded.tokens_in, tokens_out=excluded.tokens_out, cost=excluded.cost,
          crow_payload=excluded.crow_payload, project=excluded.project
        """, [n.id,n.type,n.agent,n.created_at,n.tokens_in,n.tokens_out,n.cost,n.status,n.crow_payload,n.raw_text,n.project])
    }

    func link(_ a: String, _ b: String, _ kind: String) throws {
        try run("INSERT OR IGNORE INTO edges VALUES(?,?,?)", [a,b,kind])
    }

    func transcript(root: String, limit: Int = 250) throws -> [BrainNode] {
        try query("""
            SELECT n.* FROM edges e JOIN nodes n ON n.id=e.target
            WHERE e.source=? AND e.kind='parent_of' AND n.type='message'
            ORDER BY n.created_at DESC LIMIT ?
            """,[root,limit]).compactMap(decodeNode)
    }

    private func decodeNode(_ row: [String:String]) -> BrainNode? {
        guard let id = row["id"], let type = row["type"], let agent = row["agent"] else { return nil }
        return BrainNode(id:id,type:type,agent:agent,created_at:Double(row["created_at"] ?? "") ?? 0,
                         tokens_in:Int(row["tokens_in"] ?? "") ?? 0,tokens_out:Int(row["tokens_out"] ?? "") ?? 0,
                         cost:Double(row["cost"] ?? ""),status:row["status"] ?? "",crow_payload:row["crow_payload"],
                         raw_text:row["raw_text"] ?? "",project:row["project"] ?? "")
    }

    func nodes(search: String = "", agent: String = "", project: String = "", status: String = "", since: Double = 0) throws -> [BrainNode] {
        try query("""
        SELECT * FROM nodes WHERE instr(lower(raw_text), lower(?)) > 0
          AND instr(lower(agent),lower(?)) > 0 AND instr(lower(project),lower(?)) > 0
          AND instr(lower(status),lower(?)) > 0 AND created_at>=?
        ORDER BY created_at DESC LIMIT 400
        """, [search,agent,project,status,since]).compactMap(decodeNode)
    }

    func edges(for nodes: [BrainNode]) throws -> [BrainEdge] {
        guard !nodes.isEmpty else { return [] }
        let params = nodes.map(\.id)
        let list = Array(repeating: "?", count: params.count).joined(separator: ",")
        return try query("SELECT * FROM edges WHERE source IN (\(list)) AND target IN (\(list))", params + params).compactMap {
            guard let a = $0["source"], let b = $0["target"], let kind = $0["kind"] else { return nil }
            return BrainEdge(source: a, target: b, kind: kind)
        }
    }

    func ingest(_ e: Envelope, internalSender: Bool = false) throws {
        try e.validate()
        if !internalSender && e.from == "hub" { throw HubError("The hub sender is reserved.") }
        let body = String(decoding: try JSONEncoder().encode(e), as: UTF8.self)
        try transaction {
            if let existing = try query("SELECT body FROM envelopes WHERE id=?", [e.id]).first?["body"] {
                guard try JSONDecoder().decode(Envelope.self, from: Data(existing.utf8)).same(as: e) else { throw HubError("Envelope ID already used.") }
                return
            }
            if e.ctrl != "REQ" {
                guard let req = try query("""
                    SELECT e.sender,e.recipient,e.topic,n.status FROM envelopes e
                    JOIN nodes n ON n.id='bus:'||e.id WHERE e.id=? AND e.ctrl='REQ'
                    """,[e.parent_id]).first,
                    req["sender"] == e.to, req["recipient"] == e.from, req["topic"] == e.topic,
                    internalSender || req["sender"] != "hub",
                    ["REQ","ACK"].contains(req["status"] ?? ""),
                    e.ctrl != "ACK" || req["status"] == "REQ" else {
                    throw HubError("Response does not match an active request route.")
                }
            } else if !internalSender, let parent = e.parent_id {
                guard try !query("SELECT id FROM envelopes WHERE id=? AND ctrl='REQ'",[parent]).isEmpty else {
                    throw HubError("External request parents must be bus requests.")
                }
            }
            let now = Date().timeIntervalSince1970
            try run("INSERT INTO envelopes(id,parent_id,sender,recipient,ctrl,topic,body,created_at) VALUES(?,?,?,?,?,?,?,?)",
                    [e.id,e.parent_id,e.from,e.to,e.ctrl,e.topic,body,now])
            if e.ctrl == "REQ", e.from != "hub", e.to != "hub" {
                try run("INSERT INTO deliveries VALUES(?,1,?)", [e.id,now+15])
            }
            let decoded = e.codec == "crow-v0" ? Crow.decode(e.payload, agent: e.to) : e.payload
            try put(BrainNode(id: "bus:" + e.id, type: "message", agent: e.from, created_at: now,
                              tokens_in: 0, tokens_out: 0, status: e.ctrl,
                              crow_payload: e.codec == "crow-v0" ? e.payload : nil, raw_text: decoded, project: e.topic))
            if let parent = e.parent_id, let target = try query("SELECT id FROM nodes WHERE id IN (?,?) ORDER BY id LIMIT 1", ["bus:"+parent,parent]).first?["id"] {
                try link(target, "bus:" + e.id, e.ctrl == "REQ" ? "parent_of" : "replied_to")
            }
            if ["ACK","NACK","DONE"].contains(e.ctrl), let parent = e.parent_id {
                if e.ctrl == "ACK" {
                    try run("UPDATE deliveries SET attempt=-1,next_at=? WHERE id=?", [now+300,parent])
                } else {
                    try run("DELETE FROM deliveries WHERE id=?", [parent])
                }
                let state = e.ctrl == "NACK" ? "failed" : e.ctrl
                try run("UPDATE nodes SET status=? WHERE id=? AND status IN ('REQ','ACK')", [state,"bus:"+parent])
            }
        }
    }

    func receive(_ envelope: Envelope) throws {
        try transaction {
            try ingest(envelope)
            if envelope.ctrl == "REQ", envelope.to == "hub" {
                if try !query("SELECT id FROM envelopes WHERE parent_id=? AND sender='hub' AND ctrl='ACK'",[envelope.id]).isEmpty { return }
                let ack = Envelope(parent_id: envelope.id,from:"hub",to:envelope.from,ctrl:"ACK",topic:envelope.topic,payload:"Stored in brain.db.")
                try ingest(ack,internalSender:true)
            }
        }
    }

    func expireRequests() throws {
        try transaction {
            let now = Date().timeIntervalSince1970
            let due = try query("SELECT id,attempt FROM deliveries WHERE next_at<=?", [now])
            for row in due {
                guard let id = row["id"], let attempt = Int(row["attempt"] ?? "") else { continue }
                if attempt >= 3 || attempt == -1 {
                    try run("UPDATE nodes SET status='timeout' WHERE id=? AND status IN ('REQ','ACK')", ["bus:"+id])
                    try run("DELETE FROM deliveries WHERE id=?", [id])
                } else {
                    try run("UPDATE deliveries SET attempt=attempt+1,next_at=? WHERE id=?", [now+15,id])
                }
            }
        }
    }

    func inbox(_ agent: String, after: Int) throws -> [[String: String]] {
        try query("""
        SELECT e.sequence,e.body,coalesce(d.attempt,1) AS attempt
        FROM envelopes e LEFT JOIN deliveries d ON e.id=d.id
        WHERE e.recipient=? AND (e.sequence>? OR d.attempt>1)
          AND (e.ctrl!='REQ' OR (e.sender!='hub' AND d.attempt>0))
        ORDER BY e.sequence LIMIT 50
        """, [agent,after])
    }

}

extension Envelope {
    func same(as other: Self) -> Bool {
        id == other.id && parent_id == other.parent_id && from == other.from && to == other.to && ctrl == other.ctrl &&
        topic == other.topic && codec == other.codec && payload == other.payload && raw_tokens == other.raw_tokens && sent_tokens == other.sent_tokens
    }
}
