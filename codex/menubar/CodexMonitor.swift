import Foundation
import SQLite3

enum AgentState: Int, Sendable {
    case idle, finished, working, attention, terminal, testing, error, waiting, question, limited

    var label: String { label(in: .hebrew) }

    func label(in language: AppLanguage) -> String {
        switch self {
        case .idle: return language.text("ממתין ל־Codex", "Waiting for Codex")
        case .finished: return language.text("הסתיים", "Finished")
        case .working: return language.text("עובד", "Working")
        case .attention: return language.text("מפעיל כלי חיצוני", "Using an external tool")
        case .terminal: return language.text("מריץ פקודות", "Running commands")
        case .testing: return language.text("מריץ בדיקות", "Running tests")
        case .error: return language.text("שגיאה", "Error")
        case .waiting: return language.text("מבקש הרשאה", "Requesting approval")
        case .question: return language.text("ממתין לתשובה", "Waiting for an answer")
        case .limited: return language.text("מגבלת שימוש", "Usage limit reached")
        }
    }

    func color(at date: Date = Date()) -> LampRGB {
        if (self == .attention || self == .error || self == .limited) && Int(date.timeIntervalSince1970 / 0.4) % 2 == 1 {
            return LampRGB(red: 0, green: 0, blue: 0)
        }
        // Use the same post-gamma values as USB readback so both modes share
        // a display palette, including mixed colors such as purple and orange.
        switch self {
        case .idle: return LampRGB(red: 0, green: 0, blue: 0)
        case .finished: return LampRGB(red: 0, green: 255, blue: 0)
        case .working, .error, .limited: return LampRGB(red: 255, green: 0, blue: 0)
        case .attention: return LampRGB(red: 255, green: 25, blue: 0)
        case .terminal: return LampRGB(red: 90, green: 0, blue: 255)
        case .testing: return LampRGB(red: 0, green: 0, blue: 255)
        case .waiting: return LampRGB(red: 255, green: 117, blue: 0)
        case .question: return LampRGB(red: 0, green: 255, blue: 255)
        }
    }

    static func tool(_ name: String, _ arguments: Any?) -> AgentState {
        let text = arguments as? String ?? String(describing: arguments ?? "")
        func matches(_ expression: String) -> Bool { text.range(of: expression, options: .regularExpression) != nil }
        if name.contains("request_user_input") || matches(#"tools\.request_user_input(?:_async)?\s*\("#) { return .question }
        if matches(#"["']?sandbox_permissions["']?\s*:\s*["']require_escalated"#) { return .waiting }
        let shell = ["exec_command", "write_stdin", "shell", "terminal"].contains { name.contains($0) }
            || matches(#"tools\.(?:exec_command|write_stdin)\s*\("#)
        if shell {
            return matches(#"\b(?:pytest|unittest|vitest|jest)\b|\b(?:npm|pnpm|yarn|cargo|go|bun)\s+(?:run\s+)?test\b"#) ? .testing : .terminal
        }
        return name.contains("mcp") || matches(#"tools\.(?:mcp__|web__|image_gen__)"#) ? .attention : .working
    }
}

struct ConversationStatus: Identifiable, Equatable {
    let id: String
    let name: String
    let state: AgentState
    let active: Bool
    let resetAt: Date?

    init(id: String, name: String, state: AgentState, active: Bool, resetAt: Date? = nil) {
        self.id = id
        self.name = name
        self.state = state
        self.active = active
        self.resetAt = resetAt
    }

    func statusText(in language: AppLanguage) -> String {
        if state == .limited, let resetAt { return language.limitResetDescription(resetAt) }
        return state.label(in: language)
    }
}

struct MonitorReading: Equatable {
    let state: AgentState
    let resetAt: Date?
}

private final class SessionTurn {
    let path: URL
    var offset: UInt64
    var pending: [String: AgentState] = [:]
    var question = false
    var errorUntil = Date.distantPast

    init(path: String, offset: UInt64) {
        self.path = URL(fileURLWithPath: path)
        self.offset = offset
    }

    func refresh() {
        guard let file = try? FileHandle(forReadingFrom: path) else { return }
        defer { try? file.close() }
        do {
            if try file.seekToEnd() < offset { offset = 0; pending.removeAll(); question = false }
            try file.seek(toOffset: offset)
            let data = try file.readToEnd() ?? Data()
            var lines = data.split(separator: 10, omittingEmptySubsequences: false)
            if !lines.isEmpty { lines.removeLast() }
            for line in lines {
                offset += UInt64(line.count + 1)
                guard let row = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                      let payload = row["payload"] as? [String: Any], let type = payload["type"] as? String else { continue }
                if row["type"] as? String == "event_msg" {
                    if type == "task_started" || type == "user_message" { pending.removeAll(); question = false }
                    if type == "item_completed", let item = payload["item"] as? [String: Any] {
                        if item["type"] as? String == "UserMessage" { question = false }
                        if item["status"] as? String == "failed" || (item["exit_code"] as? Int ?? 0) != 0,
                           let timestamp = row["timestamp"] as? String {
                            let format = ISO8601DateFormatter()
                            format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                            if let date = format.date(from: timestamp) { errorUntil = date.addingTimeInterval(2) }
                        }
                    }
                } else if row["type"] as? String == "response_item" {
                    if type == "message" && payload["role"] as? String == "user" { question = false }
                    if type == "custom_tool_call" || type == "function_call" {
                        let state = AgentState.tool(payload["name"] as? String ?? "", payload["input"] ?? payload["arguments"])
                        pending[payload["call_id"] as? String ?? ""] = state
                        if state == .question { question = true }
                    } else if type == "custom_tool_call_output" || type == "function_call_output" {
                        pending.removeValue(forKey: payload["call_id"] as? String ?? "")
                    }
                }
            }
        } catch { return }
    }

    var state: AgentState {
        if question { return .question }
        if errorUntil > Date() { return .error }
        return pending.values.max(by: { $0.rawValue < $1.rawValue }) ?? .working
    }
}

// SQLite handles and the incremental rollout cache are protected by lock.
final class CodexMonitor: @unchecked Sendable {
    private static let failureDisplaySeconds: TimeInterval = 30
    private let lock = NSLock()
    private let home: URL
    private var database: OpaquePointer?
    private var turns: [String: SessionTurn] = [:]

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")) { self.home = home }
    deinit { sqlite3_close(database) }

    private func connect() -> Bool {
        if database != nil { return true }
        let history = home.appendingPathComponent("thread_history_1.sqlite")
        let state = home.appendingPathComponent("state_5.sqlite")
        guard FileManager.default.fileExists(atPath: history.path), FileManager.default.fileExists(atPath: state.path) else { return false }
        guard sqlite3_open_v2(history.path, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            sqlite3_close(database); database = nil; return false
        }
        sqlite3_busy_timeout(database, 200)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, "ATTACH DATABASE ? AS state", -1, &statement, nil) == SQLITE_OK else { return reset() }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, state.absoluteString + "?mode=ro", -1, transient)
        guard sqlite3_step(statement) == SQLITE_DONE else { return reset() }
        return true
    }

    @discardableResult private func reset() -> Bool {
        sqlite3_close_v2(database); database = nil; return false
    }

    private static func limitResetDate(in message: String, after completed: Date) -> Date? {
        let month = #"(Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:tember)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)"#
        let pattern = #"(?i)try again at\s+(?:"# + month + #"\s+(\d{1,2})(?:st|nd|rd|th)?,\s*(\d{4})\s+)?(\d{1,2}):(\d{2})\s*(AM|PM)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: message, range: NSRange(message.startIndex..., in: message)),
              let hourRange = Range(match.range(at: 4), in: message),
              let minuteRange = Range(match.range(at: 5), in: message),
              let rawHour = Int(message[hourRange]), let minute = Int(message[minuteRange]),
              (0...59).contains(minute) else { return nil }
        let marker = Range(match.range(at: 6), in: message).map { message[$0].uppercased() }
        let hour: Int
        if let marker {
            guard (1...12).contains(rawHour) else { return nil }
            hour = rawHour % 12 + (marker == "PM" ? 12 : 0)
        } else {
            guard (0...23).contains(rawHour) else { return nil }
            hour = rawHour
        }
        let calendar = Calendar.current
        var parts = calendar.dateComponents([.year, .month, .day], from: completed)
        let hasDate = Range(match.range(at: 1), in: message) != nil
        if hasDate {
            guard let monthRange = Range(match.range(at: 1), in: message),
                  let dayRange = Range(match.range(at: 2), in: message),
                  let yearRange = Range(match.range(at: 3), in: message),
                  let day = Int(message[dayRange]), let year = Int(message[yearRange]),
                  (1...31).contains(day),
                  let monthNumber = ["jan", "feb", "mar", "apr", "may", "jun",
                                     "jul", "aug", "sep", "oct", "nov", "dec"]
                      .firstIndex(of: String(message[monthRange].lowercased().prefix(3))) else { return nil }
            parts.year = year
            parts.month = monthNumber + 1
            parts.day = day
        }
        parts.hour = hour
        parts.minute = minute
        parts.second = 0
        guard let sameDay = calendar.date(from: parts) else { return nil }
        if hasDate { return sameDay > completed ? sameDay : nil }
        return sameDay > completed ? sameDay : calendar.date(byAdding: .day, value: 1, to: sameDay)
    }

    private static func failureInfo(_ raw: String?, completedAt: Date) -> MonitorReading {
        guard let raw, let data = raw.data(using: .utf8),
              let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              value["codexErrorInfo"] as? String == "usageLimitExceeded" else {
            return MonitorReading(state: .error, resetAt: nil)
        }
        let reset = (value["message"] as? String).flatMap { limitResetDate(in: $0, after: completedAt) }
        return MonitorReading(state: .limited, resetAt: reset)
    }

    func current(at date: Date = Date()) -> AgentState? { currentReading(at: date)?.state }

    func currentReading(at date: Date = Date()) -> MonitorReading? {
        lock.lock()
        defer { lock.unlock() }
        guard connect() else { return nil }
        let base = " FROM thread_turns h JOIN state.threads t ON t.id=h.thread_id WHERE t.source NOT LIKE '%subagent%' AND t.archived=0"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "SELECT h.turn_id,t.rollout_path,h.rollout_byte_offset" + base + " AND h.status='inProgress'", -1, &statement, nil) == SQLITE_OK else { reset(); return nil }
        var states: [AgentState] = []
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            if let idBytes = sqlite3_column_text(statement, 0), let pathBytes = sqlite3_column_text(statement, 1) {
                let id = String(cString: idBytes)
                let turn = turns[id] ?? SessionTurn(path: String(cString: pathBytes), offset: UInt64(max(0, sqlite3_column_int64(statement, 2))))
                turns[id] = turn
                turn.refresh()
                states.append(turn.state)
            }
            result = sqlite3_step(statement)
        }
        sqlite3_finalize(statement)
        guard result == SQLITE_DONE else { reset(); return nil }
        if let active = states.max(by: { $0.rawValue < $1.rawValue }) {
            return MonitorReading(state: active, resetAt: nil)
        }
        guard sqlite3_prepare_v2(database, "SELECT h.status,COALESCE(h.completed_at,h.started_at),h.error_json" + base + " ORDER BY h.started_at DESC,h.rollout_ordinal DESC LIMIT 1", -1, &statement, nil) == SQLITE_OK else { reset(); return nil }
        defer { sqlite3_finalize(statement) }
        result = sqlite3_step(statement)
        if result == SQLITE_DONE { return MonitorReading(state: .idle, resetAt: nil) }
        guard result == SQLITE_ROW, let bytes = sqlite3_column_text(statement, 0) else { reset(); return nil }
        guard String(cString: bytes) == "failed" else { return MonitorReading(state: .finished, resetAt: nil) }
        let completed = TimeInterval(sqlite3_column_int64(statement, 1))
        let raw = sqlite3_column_text(statement, 2).map { String(cString: $0) }
        let failure = Self.failureInfo(raw, completedAt: Date(timeIntervalSince1970: completed))
        if let resetAt = failure.resetAt {
            return date < resetAt ? failure : MonitorReading(state: .idle, resetAt: nil)
        }
        let age = date.timeIntervalSince1970 - completed
        return age >= 0 && age < Self.failureDisplaySeconds ? failure : MonitorReading(state: .idle, resetAt: nil)
    }

    /// Active conversations and those that finished in the last two minutes.
    /// Names stay in memory for UI display and are never written to logs.
    func conversations(at date: Date = Date()) -> [ConversationStatus] {
        lock.lock()
        defer { lock.unlock() }
        guard connect() else { return [] }
        let query = """
            SELECT t.id,t.rollout_path,t.name,t.title,t.agent_nickname,t.agent_role,
                   h.turn_id,h.status,h.rollout_byte_offset,h.error_json,h.completed_at
            FROM thread_turns h JOIN state.threads t ON t.id=h.thread_id
            WHERE t.archived=0 AND COALESCE(t.source,'') NOT LIKE '%guardian%'
              AND h.rollout_ordinal=(SELECT MAX(latest.rollout_ordinal)
                                     FROM thread_turns latest WHERE latest.thread_id=h.thread_id)
              AND (h.status='inProgress' OR h.completed_at>=?
                   OR h.error_json LIKE '%usageLimitExceeded%')
            ORDER BY CASE WHEN h.status='inProgress' THEN 0 ELSE 1 END,
                     h.started_at DESC LIMIT 12
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else { reset(); return [] }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, Int64(date.timeIntervalSince1970) - 120)
        func column(_ index: Int32) -> String? {
            guard let bytes = sqlite3_column_text(statement, index) else { return nil }
            return String(cString: bytes)
        }
        var result: [ConversationStatus] = []
        var activeTurnIDs = Set<String>()
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW {
            if let id = column(0), let path = column(1), let turnID = column(6), let status = column(7) {
                let candidates = [column(4), column(2), column(3), column(5)]
                let name = candidates.compactMap { $0 }
                    .map { $0.components(separatedBy: .newlines).first ?? "" }
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first { !$0.isEmpty }
                let display = String((name ?? "").prefix(60))
                let state: AgentState
                var resetAt: Date?
                if status == "inProgress" {
                    activeTurnIDs.insert(turnID)
                    let turn = turns[turnID] ?? SessionTurn(path: path, offset: UInt64(max(0, sqlite3_column_int64(statement, 8))))
                    turns[turnID] = turn
                    turn.refresh()
                    state = turn.state
                } else {
                    if status == "failed" {
                        let completed = Date(timeIntervalSince1970: TimeInterval(sqlite3_column_int64(statement, 10)))
                        let failure = Self.failureInfo(column(9), completedAt: completed)
                        let visibleUntil = failure.resetAt ?? completed.addingTimeInterval(Self.failureDisplaySeconds)
                        if date >= visibleUntil { step = sqlite3_step(statement); continue }
                        state = failure.state
                        resetAt = failure.resetAt
                    } else {
                        state = .finished
                    }
                }
                result.append(ConversationStatus(id: id, name: display, state: state,
                                                 active: status == "inProgress", resetAt: resetAt))
            }
            step = sqlite3_step(statement)
        }
        guard step == SQLITE_DONE else { reset(); return [] }
        turns = turns.filter { activeTurnIDs.contains($0.key) }
        let counts = Dictionary(result.map { ($0.name, 1) }, uniquingKeysWith: +)
        return result.map { conversation in
            let name = conversation.name.isEmpty ? String(conversation.id.prefix(8)) : conversation.name
            let unique = !conversation.name.isEmpty && counts[conversation.name, default: 0] > 1
                ? name + " · " + String(conversation.id.prefix(6)) : name
            return ConversationStatus(id: conversation.id, name: unique, state: conversation.state,
                                      active: conversation.active, resetAt: conversation.resetAt)
        }
    }
}
