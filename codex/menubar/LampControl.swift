import Combine
import Darwin
import Foundation

struct LampRGB: Equatable, Sendable {
    let red: Int
    let green: Int
    let blue: Int

    var isOff: Bool { red == 0 && green == 0 && blue == 0 }

    var name: String { name(in: .hebrew) }

    func name(in language: AppLanguage) -> String {
        if isOff { return language.text("כבוי", "Off") }
        if green == 0 && blue == 0 { return language.text("אדום", "Red") }
        if red == 0 && blue == 0 { return language.text("ירוק", "Green") }
        if red == 0 && green == 0 { return language.text("כחול", "Blue") }
        if green == 0 { return language.text("סגול", "Purple") }
        if red == 0 { return language.text("טורקיז", "Cyan") }
        if blue == 0 { return green > red / 4 ? language.text("צהוב", "Yellow") : language.text("כתום", "Orange") }
        return language.text("צבע מותאם", "Custom color")
    }

    static func parse(_ output: String) -> LampRGB? {
        guard let start = output.range(of: "rgb:", options: .caseInsensitive) else { return nil }
        let pieces = output[start.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ",")
        guard pieces.count == 3 else { return nil }
        let values = pieces.compactMap { piece -> Int? in
            let value = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            guard value.lowercased().hasPrefix("0x") else { return nil }
            return Int(value.dropFirst(2), radix: 16)
        }
        guard values.count == 3, values.allSatisfy({ (0...255).contains($0) }) else { return nil }
        return LampRGB(red: values[0], green: values[1], blue: values[2])
    }
}

@MainActor
final class LampControl: ObservableObject {
    @Published private(set) var paused = false
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    @Published private(set) var rgb: LampRGB?
    @Published private(set) var virtualMode = true
    @Published private(set) var agentState: AgentState?
    @Published private(set) var limitResetAt: Date?
    @Published private(set) var conversations: [ConversationStatus] = []

    private let command: URL
    private let directory: URL
    private let usbTool: URL
    private let serial: String?
    private let nativeReader: NativeBlinkReader?
    private let monitor: CodexMonitor
    private let forceVirtual: Bool
    private var readingColor = false

    var symbolName: String {
        guard let rgb else { return "lightbulb" }
        return rgb.isOff ? "lightbulb.slash" : "lightbulb.fill"
    }
    var colorDescription: String { colorDescription(in: .hebrew) }

    func colorDescription(in language: AppLanguage) -> String {
        if paused { return language.manuallyOff }
        if agentState == .limited, let limitResetAt { return language.limitResetDescription(limitResetAt) }
        if virtualMode {
            return agentState?.label(in: language) ?? language.waitingForCodex
        }
        guard let rgb else { return language.unavailable }
        return rgb.name(in: language)
    }

    init(command: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("bin/blink-status"),
         directory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/CodexBlink"),
         usbTool: URL? = nil, serial: String? = nil,
         codexHome: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex"),
         forceVirtual: Bool = false) {
        self.command = command
        self.directory = directory
        self.monitor = CodexMonitor(home: codexHome)
        self.forceVirtual = forceVirtual
        let agent = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/com.amitsheffer.codex-blink.plist")
        let config = (try? Data(contentsOf: agent)).flatMap {
            try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
        }
        let arguments = config?["ProgramArguments"] as? [String] ?? []
        func argument(_ name: String) -> String? {
            guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        self.usbTool = usbTool ?? URL(fileURLWithPath: argument("--tool") ?? "/opt/homebrew/bin/blink1-tool")
        let selectedSerial = serial ?? argument("--serial")
        self.serial = selectedSerial
        self.nativeReader = usbTool == nil && !forceVirtual ? NativeBlinkReader(serial: selectedSerial) : nil
        refresh()
    }

    func refreshColor() async {
        guard !readingColor else { return }
        refresh()
        if paused {
            let off = LampRGB(red: 0, green: 0, blue: 0)
            if rgb != off { rgb = off }
            return
        }
        readingColor = true
        defer { readingColor = false }
        let tool = usbTool, serial = serial, directory = directory, monitor = monitor, nativeReader = nativeReader
        let useHardware = !forceVirtual && FileManager.default.isExecutableFile(atPath: command.path)
        let result: (skip: Bool, color: LampRGB?, virtual: Bool, state: AgentState?, resetAt: Date?, conversations: [ConversationStatus]) = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                if FileManager.default.fileExists(atPath: directory.appendingPathComponent("manual-off").path) {
                    continuation.resume(returning: (true, nil, false, nil, nil, [])); return
                }
                // Conversation monitoring is independent of the USB transport. Keep
                // names, usage-limit reset times and per-conversation notifications
                // available even when the device supplies the displayed RGB.
                let reading = monitor.currentReading()
                let conversations = monitor.conversations()
                func complete(color: LampRGB?, virtual: Bool, skipUSB: Bool = false) {
                    continuation.resume(returning: (skipUSB, color, virtual, reading?.state, reading?.resetAt, conversations))
                }
                do {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    if useHardware && FileManager.default.isExecutableFile(atPath: tool.path) {
                        let descriptor = open(directory.appendingPathComponent("control.lock").path, O_CREAT | O_RDWR, 0o600)
                        if descriptor >= 0 {
                            defer { close(descriptor) }
                            // Skip a busy sample instead of competing with USB writes.
                            guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
                                complete(color: nil, virtual: false, skipUSB: true); return
                            }
                            defer { flock(descriptor, LOCK_UN) }
                            if let color = nativeReader?.read() {
                                complete(color: color, virtual: false); return
                            }
                            let process = Process()
                            process.executableURL = tool
                            process.arguments = (serial.map { ["--id", $0] } ?? []) + ["--rgbread"]
                            let output = Pipe()
                            process.standardOutput = output
                            process.standardError = FileHandle.nullDevice
                            try process.run()
                            let bytes = output.fileHandleForReading.readDataToEndOfFile()
                            process.waitUntilExit()
                            if process.terminationStatus == 0, let color = LampRGB.parse(String(decoding: bytes, as: UTF8.self)) {
                                complete(color: color, virtual: false); return
                            }
                        }
                    }
                } catch { /* A missing USB tool falls through to the native monitor. */ }
                complete(color: reading?.state.color(), virtual: true)
            }
        }
        refresh()
        if paused {
            let off = LampRGB(red: 0, green: 0, blue: 0)
            if rgb != off { rgb = off }
        } else {
            if !result.skip {
                if rgb != result.color { rgb = result.color }
                if virtualMode != result.virtual { virtualMode = result.virtual }
            }
            if agentState != result.state { agentState = result.state }
            if limitResetAt != result.resetAt { limitResetAt = result.resetAt }
            if conversations != result.conversations { conversations = result.conversations }
        }
    }

    func refresh() {
        let value = FileManager.default.fileExists(atPath: directory.appendingPathComponent("manual-off").path)
        if paused != value { paused = value }
    }

    func setEnabled(_ enabled: Bool) async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false; refresh() }

        let command = self.command
        let directory = self.directory
        let useCLI = !virtualMode && FileManager.default.isExecutableFile(atPath: command.path)
        let result: (Int32, String) = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                if !useCLI {
                    do {
                        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                        let descriptor = open(directory.appendingPathComponent("control.lock").path, O_CREAT | O_RDWR, 0o600)
                        guard descriptor >= 0 else { throw CocoaError(.fileWriteNoPermission) }
                        defer { close(descriptor) }
                        guard flock(descriptor, LOCK_EX) == 0 else { throw CocoaError(.fileWriteNoPermission) }
                        defer { flock(descriptor, LOCK_UN) }
                        let paused = directory.appendingPathComponent("manual-off")
                        if enabled {
                            if FileManager.default.fileExists(atPath: paused.path) { try FileManager.default.removeItem(at: paused) }
                        } else {
                            try Data().write(to: paused)
                        }
                        continuation.resume(returning: (0, ""))
                    } catch { continuation.resume(returning: (-1, error.localizedDescription)) }
                    return
                }
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/bash")
                process.arguments = [command.path, enabled ? "on" : "off"]
                var environment = ProcessInfo.processInfo.environment
                environment["BLINK_CONTROL_DIR"] = directory.path
                process.environment = environment
                process.standardOutput = FileHandle.nullDevice
                let errors = Pipe()
                process.standardError = errors
                do {
                    try process.run()
                    let data = errors.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    continuation.resume(returning: (process.terminationStatus, String(decoding: data, as: UTF8.self)))
                } catch {
                    continuation.resume(returning: (-1, error.localizedDescription))
                }
            }
        }
        if result.0 != 0 {
            let details = result.1.trimmingCharacters(in: .whitespacesAndNewlines)
            error = details.isEmpty ? "USB_ERROR" : String(details.prefix(240))
        }
        await refreshColor()
    }
}
