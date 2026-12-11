import Foundation
import SQLite3

enum AgentState: Int, Sendable {
    case idle, finished, working, attention, terminal, testing, error, waiting, question

    var label: String {
        switch self {
        case .idle: return "ממתין ל־Codex"
        case .finished: return "הסתיים"
        case .working: return "עובד"
        case .attention: return "מפעיל כלי חיצוני"
        case .terminal: return "מריץ פקודות"
        case .testing: return "מריץ בדיקות"
        case .error: return "שגיאה"
        case .waiting: return "מבקש הרשאה"
        case .question: return "ממתין לתשובה"
        }
    }

    func color(at date: Date = Date()) -> LampRGB {
        if (self == .attention || self == .error) && Int(date.timeIntervalSince1970 / 0.4) % 2 == 1 {
            return LampRGB(red: 0, green: 0, blue: 0)
        }
        // Use the same post-gamma values as USB readback so both modes share
        // a display palette, including mixed colors such as purple and orange.
        switch self {
        case .idle: return LampRGB(red: 0, green: 0, blue: 0)
        case .finished: return LampRGB(red: 0, green: 255, blue: 0)
        case .working, .error: return LampRGB(red: 255, green: 0, blue: 0)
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

    func current() -> AgentState? {
        lock.lock()
        defer { lock.unlock() }
        guard connect() else { return nil }
        let base = " FROM thread_turns h JOIN state.threads t ON t.id=h.thread_id WHERE t.source NOT LIKE '%subagent%' AND t.archived=0"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "SELECT h.turn_id,t.rollout_path,h.rollout_byte_offset" + base + " AND h.status='inProgress'", -1, &statement, nil) == SQLITE_OK else { reset(); return nil }
        var live = Set<String>()
        var states: [AgentState] = []
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            if let idBytes = sqlite3_column_text(statement, 0), let pathBytes = sqlite3_column_text(statement, 1) {
                let id = String(cString: idBytes)
                live.insert(id)
                let turn = turns[id] ?? SessionTurn(path: String(cString: pathBytes), offset: UInt64(max(0, sqlite3_column_int64(statement, 2))))
                turns[id] = turn
                turn.refresh()
                states.append(turn.state)
            }
            result = sqlite3_step(statement)
        }
        sqlite3_finalize(statement)
        guard result == SQLITE_DONE else { reset(); return nil }
        turns = turns.filter { live.contains($0.key) }
        if let active = states.max(by: { $0.rawValue < $1.rawValue }) { return active }
        guard sqlite3_prepare_v2(database, "SELECT h.status" + base + " ORDER BY h.started_at DESC,h.rollout_ordinal DESC LIMIT 1", -1, &statement, nil) == SQLITE_OK else { reset(); return nil }
        defer { sqlite3_finalize(statement) }
        result = sqlite3_step(statement)
        if result == SQLITE_DONE { return .idle }
        guard result == SQLITE_ROW, let bytes = sqlite3_column_text(statement, 0) else { reset(); return nil }
        return String(cString: bytes) == "failed" ? .error : .finished
    }
}
