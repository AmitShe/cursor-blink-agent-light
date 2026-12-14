import Foundation
import SQLite3
import Combine
import Darwin

@MainActor
final class HardwareToastRecorder: ToastPresenting {
    var shown: [ToastStatus] = []
    func show(_ status: ToastStatus) { shown.append(status) }
    func cancelPending() {}
}

final class CodexFixture {
    let home: URL
    private var ordinal = 0

    init(_ home: URL) throws {
        self.home = home
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        sql("thread_history_1.sqlite", "CREATE TABLE thread_turns (thread_id TEXT,turn_id TEXT,status TEXT,started_at INTEGER,completed_at INTEGER,rollout_ordinal INTEGER,rollout_byte_offset INTEGER,error_json TEXT)")
        sql("state_5.sqlite", "CREATE TABLE threads (id TEXT,rollout_path TEXT,source TEXT,archived INTEGER,name TEXT,title TEXT,agent_nickname TEXT,agent_role TEXT)")
    }

    func sql(_ file: String, _ statement: String) {
        var database: OpaquePointer?
        precondition(sqlite3_open(home.appendingPathComponent(file).path, &database) == SQLITE_OK)
        defer { sqlite3_close(database) }
        precondition(sqlite3_exec(database, statement, nil, nil, nil) == SQLITE_OK, statement)
    }

    func add(_ id: String, status: String = "inProgress", source: String = "vscode", name: String? = nil,
             nickname: String? = nil, records: [[String: Any]] = []) throws {
        ordinal += 1
        let path = home.appendingPathComponent(id + ".jsonl")
        try Data().write(to: path)
        for record in records { try append(id, record) }
        let escaped = path.path.replacingOccurrences(of: "'", with: "''")
        let escapedName = (name ?? "").replacingOccurrences(of: "'", with: "''")
        let escapedNick = (nickname ?? "").replacingOccurrences(of: "'", with: "''")
        sql("state_5.sqlite", "INSERT INTO threads VALUES ('\(id)','\(escaped)','\(source)',0,'\(escapedName)','', '\(escapedNick)','')")
        let now = Int(Date().timeIntervalSince1970)
        let completed = status == "inProgress" ? "NULL" : String(now)
        sql("thread_history_1.sqlite", "INSERT INTO thread_turns VALUES ('\(id)','\(id)','\(status)',\(now),\(completed),\(ordinal),0,NULL)")
    }

    func append(_ id: String, _ record: [String: Any]) throws {
        let handle = try FileHandle(forWritingTo: home.appendingPathComponent(id + ".jsonl"))
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: JSONSerialization.data(withJSONObject: record) + Data([10]))
    }

    func status(_ id: String, _ value: String, errorJSON: String? = nil) {
        let completed = value == "inProgress" ? "NULL" : String(Int(Date().timeIntervalSince1970))
        let error = errorJSON.map { "'" + $0.replacingOccurrences(of: "'", with: "''") + "'" } ?? "NULL"
        sql("thread_history_1.sqlite", "UPDATE thread_turns SET status='\(value)',completed_at=\(completed),error_json=\(error) WHERE thread_id='\(id)'")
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
        try fixture.add("one", name: "API work", records: [call("tests", "exec_command", "pytest")])
        try fixture.add("guardian", status: "completed", source: "{\"subagent\":{\"other\":\"guardian\"}}")
        precondition(monitor.current() == .testing)
        try fixture.add("two", name: "UI work", records: [call("question", "request_user_input_async"), reply("question")])
        precondition(monitor.current() == .question)
        let chats = monitor.conversations()
        precondition(chats.count == 2)
        precondition(chats.first { $0.id == "one" }?.name == "API work")
        precondition(chats.first { $0.id == "one" }?.state == .testing)
        precondition(chats.first { $0.id == "two" }?.state == .question)
        try fixture.append("two", ["type": "response_item", "payload": ["type": "message", "role": "user"]])
        try fixture.append("two", call("shell", "exec_command", "ls"))
        precondition(monitor.current() == .testing)
        fixture.status("one", "completed")
        precondition(monitor.current() == .terminal)
        fixture.status("two", "completed")
        precondition(monitor.current() == .finished)
        precondition(monitor.conversations().first { $0.id == "two" }?.state == .finished)
        fixture.status("two", "failed")
        precondition(monitor.current() == .error)
        precondition(monitor.conversations().first { $0.id == "two" }?.state == .error)
        fixture.status("two", "failed", errorJSON: "{\"codexErrorInfo\":\"usageLimitExceeded\"}")
        precondition(monitor.current() == .limited)
        precondition(monitor.conversations().first { $0.id == "two" }?.state == .limited)
        precondition(monitor.current(at: Date().addingTimeInterval(31)) == .idle)
        precondition(AgentState.limited.label(in: .english) == "Usage limit reached")
        precondition(AgentState.limited.color(at: Date(timeIntervalSince1970: 0)) == AgentState.error.color(at: Date(timeIntervalSince1970: 0)))
        precondition(AgentState.limited.color(at: Date(timeIntervalSince1970: 0.5)) == AgentState.error.color(at: Date(timeIntervalSince1970: 0.5)))
        let nextAttempt = Date().addingTimeInterval(3600)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "h:mm a"
        let message = "You've hit your usage limit. Try again at " + formatter.string(from: nextAttempt) + "."
        let error = try JSONSerialization.data(withJSONObject: ["codexErrorInfo": "usageLimitExceeded", "message": message])
        fixture.status("two", "failed", errorJSON: String(decoding: error, as: UTF8.self))
        let reset = monitor.currentReading()?.resetAt
        precondition(monitor.current() == .limited && reset != nil)
        precondition(abs(reset!.timeIntervalSince(nextAttempt)) < 60)
        precondition(monitor.current(at: Date().addingTimeInterval(180)) == .limited)
        precondition(monitor.conversations(at: Date().addingTimeInterval(180)).first { $0.id == "two" }?.resetAt == reset)
        precondition(monitor.current(at: reset!.addingTimeInterval(1)) == .idle)
        precondition(monitor.conversations(at: reset!.addingTimeInterval(1)).allSatisfy { $0.id != "two" })
        precondition(AppLanguage.english.limitResetDescription(reset!).contains("try again at"))
        let day = Calendar.current.component(.day, from: nextAttempt)
        let year = Calendar.current.component(.year, from: nextAttempt)
        let suffix = (11...13).contains(day % 100) ? "th" :
            (day % 10 == 1 ? "st" : day % 10 == 2 ? "nd" : day % 10 == 3 ? "rd" : "th")
        let month = DateFormatter()
        month.locale = Locale(identifier: "en_US_POSIX")
        month.dateFormat = "MMM"
        let datedMessage = "You’ve hit your usage limit. Try again at " +
            "\(month.string(from: nextAttempt)) \(day)\(suffix), \(year) " + formatter.string(from: nextAttempt) + "."
        let datedError = try JSONSerialization.data(withJSONObject: ["codexErrorInfo": "usageLimitExceeded",
                                                                      "message": datedMessage])
        fixture.status("two", "failed", errorJSON: String(decoding: datedError, as: UTF8.self))
        let datedReset = monitor.currentReading()?.resetAt
        precondition(datedReset != nil && abs(datedReset!.timeIntervalSince(nextAttempt)) < 60)
        precondition(monitor.conversations().first { $0.id == "two" }?.resetAt == datedReset)
        print("PASS: usage limits stay visible with reset time, then clear at reset; missing time has a short fallback")
        print("PASS: native SQLite/JSONL monitor tracks concurrent chats, questions, tools, completion and errors; excludes guardians")

        try fixture.add("agent", source: "{\"subagent\":{\"other\":\"worker\"}}", nickname: "Reviewer")
        precondition(monitor.conversations().first { $0.id == "agent" }?.name == "Reviewer")
        precondition(!monitor.conversations().contains { $0.id == "guardian" })
        try fixture.add("three", name: "API work")
        let sameNames = monitor.conversations().filter { $0.id == "one" || $0.id == "three" }.map(\.name)
        precondition(sameNames.count == 2 && Set(sameNames).count == 2)
        print("PASS: visible subagents are named, duplicate conversation names are distinct, guardians stay hidden")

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

        // A physical color must not disable any conversation features.
        let combined = try CodexFixture(root.appendingPathComponent("combined/codex"))
        try combined.add("alpha", name: "API tests", records: [call("test", "exec_command", "npm test")])
        let hardwareDirectory = root.appendingPathComponent("combined/control")
        let fakeUSB = root.appendingPathComponent("combined/usb")
        try "#!/bin/bash\necho 'reading led 0 rgb: 0x00,0xff,0x00'\n".write(to: fakeUSB, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeUSB.path)
        let hardware = LampControl(command: fakeUSB, directory: hardwareDirectory, usbTool: fakeUSB,
                                   codexHome: combined.home)
        await hardware.refreshColor()
        let physicalGreen = LampRGB(red: 0, green: 255, blue: 0)
        precondition(!hardware.virtualMode && hardware.rgb == physicalGreen)
        precondition(hardware.agentState == .testing && hardware.conversations.first?.name == "API tests")

        let suite = "HardwareConversationTests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let toastSettings = ToastSettings(defaults: defaults)
        let notices = HardwareToastRecorder()
        let toasts = StatusToasts(settings: toastSettings, presenter: notices, settleDelay: 20_000_000)
        defer { toasts.stop() }
        toasts.observe(control: hardware, in: .english)
        try combined.add("beta", name: "Reviewer", records: [call("read", "mcp__service__read")])
        await hardware.refreshColor()
        toasts.observe(control: hardware, in: .english)
        try await Task.sleep(nanoseconds: 55_000_000)
        precondition(notices.shown.count == 1 && notices.shown[0].subjectID == "beta")
        precondition(notices.shown[0].subjectName == "Reviewer" && hardware.rgb == physicalGreen)
        print("PASS: connected USB keeps physical RGB while named conversations and notifications stay active")

        let descriptor = open(hardwareDirectory.appendingPathComponent("control.lock").path, O_RDWR)
        precondition(descriptor >= 0 && flock(descriptor, LOCK_EX) == 0)
        let resetError = try JSONSerialization.data(withJSONObject: ["codexErrorInfo": "usageLimitExceeded",
                                                                     "message": "Usage limit reached. Try again at " + formatter.string(from: nextAttempt) + "."])
        combined.status("beta", "failed", errorJSON: String(decoding: resetError, as: UTF8.self))
        combined.status("alpha", "completed")
        await hardware.refreshColor()
        precondition(!hardware.virtualMode && hardware.rgb == physicalGreen)
        precondition(hardware.agentState == .limited && hardware.limitResetAt != nil)
        precondition(hardware.colorDescription(in: .english).contains("try again at"))
        precondition(hardware.conversations.first { $0.id == "beta" }?.state == .limited)
        flock(descriptor, LOCK_UN)
        close(descriptor)
        print("PASS: busy USB writer preserves color without delaying conversation changes or reset-time display")

        var publications = 0
        let subscription = hardware.objectWillChange.sink { publications += 1 }
        for _ in 0..<8 { await hardware.refreshColor() }
        precondition(publications == 0, "Unchanged hardware and conversation values must not republish")
        subscription.cancel()
        print("PASS: combined hardware/conversation monitoring suppresses unchanged UI publications")

        try Data().write(to: hardwareDirectory.appendingPathComponent("manual-off"))
        await hardware.refreshColor()
        precondition(hardware.paused && hardware.rgb?.isOff == true)
        try FileManager.default.removeItem(at: hardwareDirectory.appendingPathComponent("manual-off"))
        await hardware.refreshColor()
        precondition(!hardware.paused && !hardware.virtualMode && hardware.rgb == physicalGreen)
        precondition(hardware.conversations.count == 2)
        print("PASS: manual off remains persistent; resume restores USB and conversation monitoring together")
    }
}
