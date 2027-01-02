import Foundation
import SQLite3

struct SearchEntry: Codable, Identifiable, Sendable {
    let id: UUID
    let date: Date
    var question: String
    let hasPhoto: Bool
    var session: String?
    var provider: String?
    var answer: String?
    var failure: String?
    // Version 0.5.0 kept only the question for temporary results.
    var updatedAt: Date?
    var grounded: Bool?
    var removedAt: Date? // Stored separately from the unmodified SQLite original.

    var canRetry: Bool {
        provider != nil && grounded != true && (failure != nil || answer == nil)
    }

    var example: Bool {
        provider == nil && !hasPhoto && ["什么是Nexus AI？","什么是Nexus AI?","什么是Nexus AI"].contains(question)
    }

    var response: String {
        if let answer { return answer }
        if grounded == true { return "旧版仅临时显示这条回答，未保存到本机。" }
        if let failure { return failure }
        if provider != nil { return "上次请求未完成，请重试。" }
        return example ? "Nexus AI是由岛屿工作室所设计的为Nexus UI打造的智能体。你可以使用此AI进行问答、图片编辑、识图以及转录等智能体验。" : "这条记录仅保存在本机。"
    }
}

/// One local session for this installation. The legacy Review index is never imported.
final class ConversationStore {
    enum StoreError: Error { case database, missingTurn }
    private let db: OpaquePointer
    private(set) var sessionID = ""
    let url: URL

    init(url: URL, reading: Bool = false) throws {
        self.url = url
        var handle: OpaquePointer?
        let flags = reading ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw StoreError.database
        }
        db = handle
        sqlite3_busy_timeout(db, 3000)
        if !reading {
            try run("PRAGMA journal_mode=WAL")
            try run("CREATE TABLE IF NOT EXISTS session (slot INTEGER PRIMARY KEY CHECK(slot=1), uuid TEXT NOT NULL)")
            try run("INSERT OR IGNORE INTO session VALUES (1, ?)", [UUID().uuidString])
            try run("""
                CREATE TABLE IF NOT EXISTS turns (
                  seq INTEGER PRIMARY KEY AUTOINCREMENT, id TEXT UNIQUE NOT NULL,
                  original TEXT NOT NULL, digest TEXT NOT NULL, important INTEGER NOT NULL)
                """)
            if try !run("PRAGMA table_info(turns)").contains(where: { $0[1] == "conversation" }) {
                try transaction {
                    try run("ALTER TABLE turns ADD COLUMN conversation TEXT")
                    try run("UPDATE turns SET conversation=(SELECT uuid FROM session WHERE slot=1)")
                }
            }
            if try !run("PRAGMA table_info(turns)").contains(where: { $0[1] == "removed" }) {
                try run("ALTER TABLE turns ADD COLUMN removed REAL")
            }
            try run("CREATE INDEX IF NOT EXISTS recycled ON turns(removed) WHERE removed IS NOT NULL")
            try run("CREATE INDEX IF NOT EXISTS byConversation ON turns(conversation, seq)")
            try run("CREATE INDEX IF NOT EXISTS salient ON turns(important, seq)")
            try run("CREATE TABLE IF NOT EXISTS terms (term TEXT, seq INTEGER, PRIMARY KEY(term,seq)) WITHOUT ROWID")
            try run("CREATE INDEX IF NOT EXISTS byTurn ON terms(seq)")
            if try run("SELECT name FROM sqlite_master WHERE name='archiveQueue'").isEmpty {
                try transaction {
                    try run("CREATE TABLE archiveQueue (id TEXT PRIMARY KEY)")
                    try run("INSERT INTO archiveQueue SELECT id FROM turns")
                    for op in ["INSERT", "UPDATE", "DELETE"] {
                        let source = op == "DELETE" ? "OLD" : "NEW"
                        try run("CREATE TRIGGER sync\(op) AFTER \(op) ON turns BEGIN INSERT INTO archiveQueue VALUES (\(source).id) ON CONFLICT DO NOTHING; END")
                    }
                }
            }
        }
        guard let id = try run("SELECT uuid FROM session WHERE slot=1").first?.first else { throw StoreError.database }
        sessionID = id
    }

    func newSession() throws {
        try activate(UUID().uuidString)
    }

    func activate(_ next: String) throws {
        try run("UPDATE session SET uuid=? WHERE slot=1", [next])
        sessionID = next
    }

    func syncArchive(write: (String,SearchEntry?,Int) throws -> Void, commit: () throws -> Void) throws {
        while true {
            let batch = try run("SELECT q.id,t.seq,t.original,t.conversation,t.removed FROM archiveQueue q LEFT JOIN turns t ON q.id=t.id LIMIT 100")
            if batch.isEmpty { return }
            for row in batch {
                var entry = try row[2].isEmpty ? nil : Self.decode(row[2])
                entry?.session = row[3]
                if let date = Double(row[4]) { entry?.removedAt = Date(timeIntervalSince1970: date) }
                try write(row[0], entry, Int(row[1]) ?? 0)
            }
            try commit()
            try transaction {
                for row in batch { try run("DELETE FROM archiveQueue WHERE id=?", [row[0]]) }
            }
        }
    }

    func recent(_ owner: String, before: UUID? = nil, limit: Int) throws -> [SearchEntry] {
        let bound = try before.map { try sequence($0) } ?? String(Int64.max)
        return try run("SELECT original FROM turns WHERE conversation=? AND seq < ? AND removed IS NULL ORDER BY seq DESC LIMIT ?", [owner,bound,String(limit)]).map {
            var entry = try Self.decode($0[0])
            entry.session = owner
            return entry
        }
    }

    deinit { sqlite3_close(db) }

    @discardableResult
    private func run(_ sql: String, _ args: [String] = []) throws -> [[String]] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw StoreError.database }
        defer { sqlite3_finalize(stmt) }
        for (index, value) in args.enumerated() {
            guard sqlite3_bind_text(stmt, Int32(index + 1), value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK else {
                throw StoreError.database
            }
        }
        var result: [[String]] = []
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW:
                result.append((0..<sqlite3_column_count(stmt)).map { col in
                    guard let value = sqlite3_column_text(stmt, col) else { return "" }
                    return String(cString: value)
                })
            case SQLITE_DONE: return result
            default: throw StoreError.database
            }
        }
    }

    private func transaction(_ work: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try work()
            try run("COMMIT")
        } catch {
            _ = try? run("ROLLBACK")
            throw error
        }
    }


    private func sequence(_ id: UUID) throws -> String {
        guard let seq = try run("SELECT seq FROM turns WHERE id=?", [id.uuidString]).first?.first else {
            throw StoreError.missingTurn
        }
        return seq
    }

    func page(before id: UUID? = nil, count: Int) throws -> [SearchEntry] {
        let bound = try id.map { try sequence($0) } ?? String(Int64.max)
        return try run("SELECT original,conversation FROM turns WHERE removed IS NULL AND seq < ? ORDER BY seq DESC LIMIT ?", [bound, String(count)])
            .map { row in
                var entry = try Self.decode(row[0])
                entry.session = row[1]
                return entry
            }
    }

    private static func decode(_ raw: String) throws -> SearchEntry {
        try JSONDecoder().decode(SearchEntry.self, from: Data(raw.utf8))
    }

    /// Write the original and derived data atomically. Streaming checkpoints do not reindex.
    func save(_ entry: SearchEntry, checkpoint: Bool = false) throws {
        let raw = String(decoding: try JSONEncoder().encode(entry), as: UTF8.self)
        let id = entry.id.uuidString
        if checkpoint {
            try run("UPDATE turns SET original=? WHERE id=?", [raw, id])
            return
        }
        let memory = ConversationMemory.digest(entry)
        let words = ConversationMemory.terms(entry.question + "\n" + (entry.answer ?? ""))
        try transaction {
            try run("""
                INSERT INTO turns(id,original,digest,important,conversation) VALUES (?,?,?,?,?)
                ON CONFLICT(id) DO UPDATE SET original=excluded.original,
                  digest=excluded.digest,important=excluded.important
                """, [id, raw, memory, ConversationMemory.important(entry.question) ? "1" : "0", entry.session ?? sessionID])
            let seq = try sequence(entry.id)
            try run("DELETE FROM terms WHERE seq=?", [seq])
            // Bound the number of parameters per statement, independent of turn length.
            let tokens = Array(words)
            for start in stride(from: 0, to: tokens.count, by: 250) {
                let batch = Array(tokens[start..<min(start + 250, tokens.count)])
                let values = Array(repeating: "(?,?)", count: batch.count).joined(separator: ",")
                try run("INSERT INTO terms(term,seq) VALUES " + values, batch.flatMap { [$0, seq] })
            }
        }
    }

    func recycled() throws -> [SearchEntry] {
        // The bin only needs titles. Long answers stay on disk until restored.
        try run("SELECT json_remove(original,'$.answer','$.failure'),conversation,removed FROM turns WHERE removed IS NOT NULL ORDER BY removed DESC")
            .map { row in
                var entry = try Self.decode(row[0])
                entry.session = row[1]
                entry.removedAt = Date(timeIntervalSince1970: Double(row[2]) ?? 0)
                return entry
            }
    }

    func setRemoved(_ id: UUID, at date: Date?) throws {
        if let date {
            try run("UPDATE turns SET removed=? WHERE id=? AND removed IS NULL",
                    [String(date.timeIntervalSince1970), id.uuidString])
        } else {
            try run("UPDATE turns SET removed=NULL WHERE id=? AND removed IS NOT NULL", [id.uuidString])
        }
        guard sqlite3_changes(db) == 1 else { throw StoreError.missingTurn }
    }

    func delete(_ id: UUID) throws {
        try transaction {
            guard let seq = try run("SELECT seq FROM turns WHERE id=? AND removed IS NOT NULL",
                                    [id.uuidString]).first?.first else { throw StoreError.missingTurn }
            try run("DELETE FROM terms WHERE seq=?", [seq])
            try run("DELETE FROM turns WHERE seq=?", [seq])
        }
    }

    /// Separate read connection, using one snapshot. Retries never see later turns.
    func context(for item: SearchEntry) throws -> String {
        try run("BEGIN")
        defer { _ = try? run("ROLLBACK") }
        let before = try sequence(item.id)
        guard let owner = try run("SELECT conversation FROM turns WHERE removed IS NULL AND seq=?", [before]).first?.first else {
            throw StoreError.missingTurn
        }
        let rows = try run("SELECT seq,original FROM turns WHERE removed IS NULL AND conversation=? AND seq < ? ORDER BY seq DESC LIMIT 8", [owner, before])
        var boundary = before
        var recent = ""
        for row in rows {
            let turn = try Self.decode(row[1])
            let line = ConversationMemory.exchange(turn)
            if recent.utf8.count + line.utf8.count > 16000 {
                if recent.isEmpty {
                    recent = ConversationMemory.edges(line, limit: 15000)
                }
                break
            }
            recent = line + recent
            boundary = row[0]
        }
        var memory = try run("""
            SELECT seq,digest FROM turns WHERE removed IS NULL AND conversation=? AND seq < ? AND important=1 ORDER BY seq DESC LIMIT 6
            """, [owner, boundary])
        memory += try run("SELECT seq,digest FROM turns WHERE removed IS NULL AND conversation=? AND seq < ? ORDER BY seq DESC LIMIT 10", [owner, boundary])
        memory += try run("SELECT seq,digest FROM turns WHERE removed IS NULL AND conversation=? AND seq < ? ORDER BY seq LIMIT 2", [owner, boundary])
        var summary = ""
        var used = Set<String>()
        for row in memory where used.insert(row[0]).inserted {
            if summary.utf8.count + row[1].utf8.count + 24 <= 4000 {
                summary += "#\(row[0]) " + row[1] + "\n"
            }
        }

        let keys = Array(ConversationMemory.terms(String(item.question.prefix(600))).sorted().prefix(48))
        var matches = ""
        if !keys.isEmpty {
            let slots = Array(repeating: "?", count: keys.count).joined(separator: ",")
            let hits = try run("""
                SELECT seq,original FROM turns WHERE seq IN (
                  SELECT terms.seq FROM terms JOIN turns USING(seq) WHERE removed IS NULL AND conversation=? AND term IN (\(slots)) AND seq < ?
                  GROUP BY seq ORDER BY COUNT(*) DESC,seq DESC LIMIT 3
                ) ORDER BY seq
                """, [owner] + keys + [boundary])
            for row in hits {
                let turn = try Self.decode(row[1])
                matches += "#\(row[0]) " + ConversationMemory.edges(ConversationMemory.excerpt(turn, keys: Set(keys)), limit: 1300) + "\n"
            }
        }
        var parts: [String] = []
        if !summary.isEmpty { parts.append("较早摘要（编号越大越新）\n" + summary) }
        if !matches.isEmpty { parts.append("相关原文摘录\n" + matches) }
        if !recent.isEmpty { parts.append("近期对话（由旧到新）\n" + recent) }
        return ConversationMemory.edges(parts.joined(separator: "\n"), limit: 24576)
    }
}

/// Extractive local memory. All budgets are UTF-8 bytes, not estimates of model billing.
enum ConversationMemory {
    static func terms(_ text: String) -> Set<String> {
        var result = Set<String>()
        var word = ""
        var previous: Character?
        func flush() {
            if !word.isEmpty { result.insert(word); word = "" }
        }
        for c in text.lowercased() {
            if c.isASCII && (c.isLetter || c.isNumber) {
                previous = nil
                word.append(c)
                if word.count == 48 { flush() }
            } else {
                flush()
                if c.isLetter || c.isNumber {
                    if let last = previous { result.insert(String(last) + String(c)) }
                    previous = c
                } else { previous = nil }
            }
        }
        flush()
        return result.subtracting(["什么","可以","这个","怎么","之前","一下","一个","the","and","is","it","a","to","of"])
    }

    static func important(_ text: String) -> Bool {
        let lower = text.lowercased()
        return ["记住","我叫","我的","偏好","喜欢","不要","约定","决定","必须","以后","remember","prefer","my name","always","never"]
            .contains { lower.contains($0) }
    }

    static func edges(_ text: String, limit: Int) -> String {
        guard text.utf8.count > limit else { return text }
        let n = (limit - 12) / 2
        return String(decoding: text.utf8.prefix(n), as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "�"))
            + " … " + String(decoding: text.utf8.suffix(n), as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "�"))
    }

    private static func sections(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: "。！？\n；!?"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    static func digest(_ item: SearchEntry) -> String {
        let parts = sections(item.question)
        let question = parts.first(where: important) ?? parts.first ?? "图片"
        let answer = item.failure == nil ? item.answer ?? "" : ""
        let candidates = sections(answer)
        let best = candidates.first(where: { important($0) || $0.contains("结论") }) ?? candidates.first ?? ""
        return "问 " + edges(question, limit: 160) + (best.isEmpty ? "" : " / 答 " + edges(best, limit: 190))
    }

    static func exchange(_ item: SearchEntry) -> String {
        let question = item.question + (item.hasPhoto ? " [图片未重传]" : "")
        let answer = (item.answer ?? "") + (item.failure == nil && item.answer != nil ? "" : " [未完成]")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let q = try? encoder.encode(question), let a = try? encoder.encode(answer) else { return "" }
        return "用户：" + String(decoding: q, as: UTF8.self) + "\n助手：" + String(decoding: a, as: UTF8.self) + "\n"
    }

    static func excerpt(_ item: SearchEntry, keys: Set<String>) -> String {
        let original = item.question + "\n" + (item.answer ?? "")
        if original.utf8.count <= 1200 { return exchange(item) }
        var best = ""
        var score = -1
        for section in sections(original) {
            var window = section[...]
            while !window.isEmpty {
                let part = String(window.prefix(300))
                let hits = terms(part).intersection(keys).count
                if hits > score { best = part; score = hits }
                window = window.dropFirst(250)
            }
        }
        return "问题：" + edges(item.question, limit: 220) + "；片段：" + edges(best, limit: 1000)
    }
}
