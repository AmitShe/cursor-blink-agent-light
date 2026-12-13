import Foundation

@MainActor
final class RecordingToasts: ToastPresenting {
    var shown: [ToastStatus] = []
    var visible: ToastStatus?
    func show(_ status: ToastStatus) { shown.append(status); visible = status }
    func hide() { visible = nil }
}

@main
struct ToastTests {
    @MainActor static func main() async throws {
        let suite = "CodexBlinkToastTests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ToastSettings(defaults: defaults)
        precondition(settings.enabled)
        settings.enabled = false
        precondition(!ToastSettings(defaults: defaults).enabled)
        settings.enabled = true
        precondition(ToastSettings(defaults: defaults).enabled)
        print("PASS: toast preference defaults on and persists independently")

        func status(_ state: AgentState) -> ToastStatus {
            ToastStatus.snapshot(paused: false, virtual: true, agent: state, rgb: state.color())!
        }
        let working = status(.working), finished = status(.finished), testing = status(.testing)
        var gate = ToastGate()
        precondition(gate.observe(working, enabled: true) == .cancel)
        precondition(gate.consume(enabled: true) == nil)
        precondition(gate.observe(finished, enabled: true) == .schedule)
        precondition(gate.observe(finished, enabled: true) == .unchanged)
        precondition(gate.consume(enabled: true) == finished)
        precondition(gate.observe(finished, enabled: true) == .cancel)
        precondition(gate.observe(testing, enabled: true) == .schedule)
        precondition(gate.observe(finished, enabled: true) == .cancel)
        precondition(gate.consume(enabled: true) == nil)
        print("PASS: initial status and repeats are silent; transient return cancels pending status")

        let presenter = RecordingToasts()
        let toasts = StatusToasts(settings: settings, presenter: presenter,
                                  settleDelay: 40_000_000, darkDelay: 120_000_000, duration: 150_000_000)
        toasts.observe(working)
        toasts.observe(testing)
        toasts.observe(finished)
        try await Task.sleep(nanoseconds: 80_000_000)
        precondition(presenter.shown == [finished])
        try await Task.sleep(nanoseconds: 170_000_000)
        precondition(presenter.visible == nil)
        print("PASS: rapid changes coalesce to the latest stable status; toast dismisses automatically")

        toasts.observe(testing)
        settings.enabled = false
        try await Task.sleep(nanoseconds: 70_000_000)
        precondition(presenter.shown == [finished] && presenter.visible == nil)
        toasts.observe(working)
        settings.enabled = true
        toasts.observe(working)
        try await Task.sleep(nanoseconds: 70_000_000)
        precondition(presenter.shown == [finished])
        toasts.observe(testing)
        try await Task.sleep(nanoseconds: 70_000_000)
        precondition(presenter.visible == testing)
        settings.enabled = false
        precondition(presenter.visible == nil)
        print("PASS: mute cancels pending/visible toasts; re-enable does not replay stale statuses")
        toasts.stop()

        settings.enabled = true
        let blinkPresenter = RecordingToasts()
        let blinkToasts = StatusToasts(settings: settings, presenter: blinkPresenter,
                                       settleDelay: 30_000_000, darkDelay: 110_000_000, duration: 200_000_000)
        let orange = ToastStatus.snapshot(paused: false, virtual: false, agent: nil, rgb: LampRGB(red: 255, green: 25, blue: 0))!
        let red = ToastStatus.snapshot(paused: false, virtual: false, agent: nil, rgb: LampRGB(red: 255, green: 0, blue: 0))!
        blinkToasts.observe(red)
        blinkToasts.observe(orange)
        for _ in 0..<3 {
            blinkToasts.observe(nil)
            try await Task.sleep(nanoseconds: 45_000_000)
            blinkToasts.observe(orange)
            try await Task.sleep(nanoseconds: 45_000_000)
        }
        precondition(blinkPresenter.shown == [orange])
        blinkToasts.observe(nil)
        try await Task.sleep(nanoseconds: 180_000_000)
        precondition(blinkPresenter.shown == [orange, .off])
        blinkToasts.stop()
        print("PASS: dark blink frames are silent; sustained physical off produces one status toast")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let control = LampControl(command: root.appendingPathComponent("missing-cli"), directory: root,
                                  usbTool: root.appendingPathComponent("missing-usb"), codexHome: root.appendingPathComponent("missing-codex"))
        await control.setEnabled(true)
        settings.enabled = false
        precondition(!control.paused && !FileManager.default.fileExists(atPath: root.appendingPathComponent("manual-off").path))
        await control.setEnabled(false)
        settings.enabled = true
        precondition(control.paused && FileManager.default.fileExists(atPath: root.appendingPathComponent("manual-off").path))
        print("PASS: notification toggle never changes the light's on/off state")
    }
}
