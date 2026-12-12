import Foundation
import Darwin

@main
struct ControlTests {
    @MainActor static func main() async throws {
        let arguments = CommandLine.arguments
        guard arguments.count == 2 else { fatalError("Pass the actual blink-status CLI path") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let usb = directory.appendingPathComponent("fake-usb")
        try "#!/bin/bash\nif [[ \"$*\" == *--rgbread* ]]; then echo 'reading led 0 rgb: 0xff,0x00,0x00'; fi\nexit 0\n".write(to: usb, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: usb.path)
        setenv("BLINK1_TOOL", usb.path, 1)
        setenv("BLINK_QUESTION_PID_FILE", directory.appendingPathComponent("question.pid").path, 1)
        let command = URL(fileURLWithPath: arguments[1])
        let emptyCodex = directory.appendingPathComponent("no-codex")
        let control = LampControl(command: command, directory: directory, usbTool: usb, serial: "test-device", codexHome: emptyCodex)
        await control.refreshColor()
        precondition(!control.virtualMode && !control.paused)
        await control.setEnabled(false)
        precondition(control.paused && !control.busy && control.error == nil)
        precondition(FileManager.default.fileExists(atPath: directory.appendingPathComponent("manual-off").path))
        print("PASS: UI action off persists manual-off using the real CLI")
        await control.setEnabled(true)
        precondition(!control.paused && !control.busy && control.error == nil)
        print("PASS: UI action on resumes using the real CLI")
        try Data().write(to: directory.appendingPathComponent("manual-off"))
        control.refresh()
        precondition(control.paused)
        print("PASS: external manual-off is reflected by refresh")
        try "#!/bin/bash\necho 'USB unavailable' >&2\nexit 4\n".write(to: usb, atomically: true, encoding: .utf8)
        await control.setEnabled(false)
        precondition(control.error != nil && !control.busy && control.paused)
        print("PASS: failed command reports error and preserves manual-off")
        let missing = LampControl(command: directory.appendingPathComponent("missing"), directory: directory.appendingPathComponent("virtual"), usbTool: directory.appendingPathComponent("missing-usb"), codexHome: emptyCodex)
        await missing.setEnabled(false)
        precondition(missing.paused && missing.virtualMode && missing.error == nil)
        await missing.setEnabled(true)
        precondition(!missing.paused && missing.error == nil)
        print("PASS: native on/off works without CLI, USB tool, hardware, or Codex")

        let response = directory.appendingPathComponent("rgb.txt")
        let recordedArguments = directory.appendingPathComponent("arguments.txt")
        setenv("BLINK_TEST_RGB", response.path, 1)
        setenv("BLINK_TEST_ARGUMENTS", recordedArguments.path, 1)
        try FileManager.default.removeItem(at: directory.appendingPathComponent("manual-off"))
        control.refresh()
        try "#!/bin/bash\nprintf '%s\\n' \"$@\" > \"$BLINK_TEST_ARGUMENTS\"\ncat \"$BLINK_TEST_RGB\"\n".write(to: usb, atomically: true, encoding: .utf8)
        let cases: [(String, LampRGB)] = [
            ("0xff,0x00,0x00", LampRGB(red: 255, green: 0, blue: 0)),
            ("0x00,0xff,0x00", LampRGB(red: 0, green: 255, blue: 0)),
            ("0x00,0x00,0xff", LampRGB(red: 0, green: 0, blue: 255)),
            ("0x5a,0x00,0xff", LampRGB(red: 90, green: 0, blue: 255)),
            ("0xff,0x75,0x00", LampRGB(red: 255, green: 117, blue: 0)),
            ("0x00,0xff,0xff", LampRGB(red: 0, green: 255, blue: 255)),
            ("0xff,0x19,0x00", LampRGB(red: 255, green: 25, blue: 0)),
            ("0x00,0x00,0x00", LampRGB(red: 0, green: 0, blue: 0)),
            ("0xff,0x19,0x00", LampRGB(red: 255, green: 25, blue: 0)),
        ]
        for (text, expected) in cases {
            try ("reading led 0 rgb: " + text + "\n").write(to: response, atomically: true, encoding: .utf8)
            await control.refreshColor()
            precondition(control.rgb == expected)
            precondition(control.symbolName == (expected.isOff ? "lightbulb.slash" : "lightbulb.fill"))
        }
        let usedArguments = try String(contentsOf: recordedArguments, encoding: .utf8)
        precondition(usedArguments.contains("--id\ntest-device\n--rgbread"))
        print("PASS: all colors and blink on/off samples match device readback, using the configured serial")
        let descriptor = open(directory.appendingPathComponent("control.lock").path, O_RDWR)
        precondition(descriptor >= 0 && flock(descriptor, LOCK_EX) == 0)
        let prior = control.rgb
        await control.refreshColor()
        precondition(control.rgb == prior)
        flock(descriptor, LOCK_UN)
        close(descriptor)
        print("PASS: busy USB writer preserves previous color without blocking")
        try "invalid device output".write(to: response, atomically: true, encoding: .utf8)
        await control.refreshColor()
        precondition(control.virtualMode && control.agentState == nil && control.rgb == nil)
        try "#!/bin/bash\nexit 1\n".write(to: usb, atomically: true, encoding: .utf8)
        await control.refreshColor()
        precondition(control.virtualMode && control.agentState == nil)
        print("PASS: malformed readback and disconnected device fall back to virtual mode")
    }
}
