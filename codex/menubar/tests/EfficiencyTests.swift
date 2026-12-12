import Foundation
import Combine

@main
struct EfficiencyTests {
    @MainActor static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let trace = root.appendingPathComponent("reads")
        let usb = root.appendingPathComponent("fake-usb")
        let cli = root.appendingPathComponent("fake-cli")
        try "#!/bin/bash\nprintf 'read\\n' >> \"$BLINK_EFFICIENCY_TRACE\"\necho 'reading led 0 rgb: 0x00,0x00,0x00'\n".write(to: usb, atomically: true, encoding: .utf8)
        try "#!/bin/bash\nexit 0\n".write(to: cli, atomically: true, encoding: .utf8)
        for path in [usb, cli] { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path) }
        setenv("BLINK_EFFICIENCY_TRACE", trace.path, 1)
        try Data().write(to: root.appendingPathComponent("manual-off"))
        let control = LampControl(command: cli, directory: root, usbTool: usb, codexHome: root.appendingPathComponent("missing"))
        for _ in 0..<20 { await control.refreshColor() }
        let reads = (try? String(contentsOf: trace, encoding: .utf8).split(separator: "\n").count) ?? 0
        FileHandle.standardError.write(Data("Paused refreshes: 20; USB subprocesses: \(reads)\n".utf8))
        guard reads == 0 else {
            FileHandle.standardError.write(Data("FAIL: manual off must perform zero USB reads\n".utf8))
            exit(1)
        }
        precondition(control.paused && control.rgb?.isOff == true)
        print("PASS: repeated refreshes while off do not launch USB processes")
        var changed = 0
        let updates = LampUpdates(control: control, directory: root) { changed += 1 }
        updates.refresh()
        try await Task.sleep(nanoseconds: 900_000_000)
        precondition(changed == 1, "Paused app must not keep a refresh timer running")
        try FileManager.default.removeItem(at: root.appendingPathComponent("manual-off"))
        try await Task.sleep(nanoseconds: 700_000_000)
        precondition(!control.paused && !control.virtualMode)
        precondition(FileManager.default.fileExists(atPath: trace.path))
        var publications = 0
        let subscription = control.$rgb.sink { _ in publications += 1 }
        for _ in 0..<8 { await control.refreshColor() }
        precondition(publications == 1, "Identical colors must not republish to SwiftUI")
        subscription.cancel()
        try Data().write(to: root.appendingPathComponent("manual-off"))
        try await Task.sleep(nanoseconds: 300_000_000)
        precondition(control.paused)
        let pausedReads = try String(contentsOf: trace, encoding: .utf8)
        let pausedCallbacks = changed
        try await Task.sleep(nanoseconds: 900_000_000)
        let finalReads = try String(contentsOf: trace, encoding: .utf8)
        precondition(finalReads == pausedReads && changed == pausedCallbacks)
        updates.stop()
        print("PASS: filesystem events resume/pause immediately, paused timers stop, unchanged colors do not redraw")
    }
}
