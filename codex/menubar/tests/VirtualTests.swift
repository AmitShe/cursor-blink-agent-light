import Foundation
import SQLite3

final class CodexFixture {
    let home: URL
    private var ordinal = 0

    init(_ home: URL) throws {
        self.home = home
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        sql("thread_history_1.sqlite", "CREATE TABLE thread_turns (thread_id TEXT,turn_id TEXT,status TEXT,started_at INTEGER,rollout_ordinal INTEGER,rollout_byte_offset INTEGER)")
        sql("state_5.sqlite", "CREATE TABLE threads (id TEXT,rollout_path TEXT,source TEXT,archived INTEGER)")
    }

    func sql(_ file: String, _ statement: String) {
        var database: OpaquePointer?
        precondition(sqlite3_open(home.appendingPathComponent(file).path, &database) == SQLITE_OK)
        defer { sqlite3_close(database) }
        precondition(sqlite3_exec(database, statement, nil, nil, nil) == SQLITE_OK, statement)
    }

    func add(_ id: String, status: String = "inProgress", source: String = "vscode", records: [[String: Any]] = []) throws {
        ordinal += 1
        let path = home.appendingPathComponent(id + ".jsonl")
        try Data().write(to: path)
        for record in records { try append(id, record) }
        let escaped = path.path.replacingOccurrences(of: "'", with: "''")
        sql("state_5.sqlite", "INSERT INTO threads VALUES ('\(id)','\(escaped)','\(source)',0)")
        sql("thread_history_1.sqlite", "INSERT INTO thread_turns VALUES ('\(id)','\(id)','\(status)',\(ordinal),\(ordinal),0)")
    }

    func append(_ id: String, _ record: [String: Any]) throws {
        let handle = try FileHandle(forWritingTo: home.appendingPathComponent(id + ".jsonl"))
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: JSONSerialization.data(withJSONObject: record) + Data([10]))
    }

    func status(_ id: String, _ value: String) {
        sql("thread_history_1.sqlite", "UPDATE thread_turns SET status='\(value)' WHERE thread_id='\(id)'")
    }
}

func call(_ id: String, _ name: String, _ input: String = "") -> [String: Any] {
    ["type": "response_item", "payload": ["type": "function_call", "call_id": id, "name": name, "arguments": input]]
}

func reply(_ id: String) -> [String: Any] {
    ["type": "response_item", "payload": ["type": "function_call_output", "call_id": id]]
}

@main
struct VirtualTests {
    @MainActor static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        precondition(CodexMonitor(home: root.appendingPathComponent("missing")).current() == nil)
        let fixture = try CodexFixture(root.appendingPathComponent("codex user's home"))
        let monitor = CodexMonitor(home: fixture.home)
        precondition(monitor.current() == .idle)
        try fixture.add("one", records: [call("tests", "exec_command", "pytest")])
        try fixture.add("guardian", status: "completed", source: "{\"subagent\":{\"other\":\"guardian\"}}")
        precondition(monitor.current() == .testing)
        try fixture.add("two", records: [call("question", "request_user_input_async"), reply("question")])
        precondition(monitor.current() == .question)
        try fixture.append("two", ["type": "response_item", "payload": ["type": "message", "role": "user"]])
        try fixture.append("two", call("shell", "exec_command", "ls"))
        precondition(monitor.current() == .testing)
        fixture.status("one", "completed")
        precondition(monitor.current() == .terminal)
        fixture.status("two", "completed")
        precondition(monitor.current() == .finished)
        fixture.status("two", "failed")
        precondition(monitor.current() == .error)
        print("PASS: native SQLite/JSONL monitor tracks concurrent chats, questions, tools, completion and errors; excludes guardians")

        let partial = try CodexFixture(root.appendingPathComponent("partial"))
        try partial.add("partial")
        let partialMonitor = CodexMonitor(home: partial.home)
        precondition(partialMonitor.current() == .working)
        let data = try JSONSerialization.data(withJSONObject: call("mcp", "mcp__service__read"))
        let path = partial.home.appendingPathComponent("partial.jsonl")
        try data.prefix(25).write(to: path)
        precondition(partialMonitor.current() == .working)
        let handle = try FileHandle(forWritingTo: path)
        try handle.seekToEnd()
        try handle.write(contentsOf: data.dropFirst(25) + Data([10]))
        try handle.close()
        precondition(partialMonitor.current() == .attention)
        try partial.append("partial", reply("mcp"))
        precondition(partialMonitor.current() == .working)
        print("PASS: partial JSONL records retry correctly and tool results clear state")

        let native = try CodexFixture(root.appendingPathComponent("clean/codex"))
        try native.add("active", records: [call("test", "exec_command", "npm test")])
        let directory = root.appendingPathComponent("clean/control")
        let command = root.appendingPathComponent("not-installed/blink-status")
        let tool = root.appendingPathComponent("not-installed/blink1-tool")
        let control = LampControl(command: command, directory: directory, usbTool: tool, codexHome: native.home)
        await control.refreshColor()
        precondition(control.virtualMode && control.agentState == .testing && control.rgb == AgentState.testing.color())
        await control.setEnabled(false)
        precondition(control.paused && control.rgb?.isOff == true && control.error == nil)
        let restarted = LampControl(command: command, directory: directory, usbTool: tool, codexHome: native.home)
        await restarted.refreshColor()
        precondition(restarted.paused && restarted.rgb?.isOff == true)
        await restarted.setEnabled(true)
        precondition(!restarted.paused && restarted.rgb == AgentState.testing.color() && restarted.error == nil)
        print("PASS: clean-machine virtual mode works without hardware, CLI, Python, Homebrew or service; off survives restart and on resumes")
        precondition(AgentState.attention.color(at: Date(timeIntervalSince1970: 0)) != AgentState.attention.color(at: Date(timeIntervalSince1970: 0.5)))
        let states: [AgentState] = [.working, .terminal, .testing, .waiting, .question, .attention]
        precondition(Set(states.map { $0.color(at: Date(timeIntervalSince1970: 0)).name }).count == states.count)
        print("PASS: virtual colors and blinking match the shared display palette")
    }
}
