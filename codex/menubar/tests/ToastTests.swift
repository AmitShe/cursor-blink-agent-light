import AppKit
import Foundation

@MainActor
final class RecordingToasts: ToastPresenting {
    var shown: [ToastStatus] = []
    var visibleByID: [String: ToastStatus] = [:]
    var visible: ToastStatus? { visibleByID.values.first }
    var cancellationCount = 0
    func show(_ status: ToastStatus) { shown.append(status); visibleByID[status.subjectID] = status }
    func cancelPending() { cancellationCount += 1 }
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
        let language = LanguageSettings(defaults: defaults)
        precondition(language.language == .hebrew)
        language.language = .english
        precondition(LanguageSettings(defaults: defaults).language == .english)
        precondition(AgentState.testing.label(in: .english) == "Running tests")
        precondition(LampRGB(red: 255, green: 0, blue: 0).name(in: .english) == "Red")
        precondition(language.language.lampTitle == "Agentfly")
        print("PASS: language selection persists and translates state and color labels")

        let alphaNotice = NotificationPresenter.content(for: .conversation(
            ConversationStatus(id: "alpha", name: "Feature A", state: .testing, active: true), in: .english))
        let betaNotice = NotificationPresenter.content(for: .conversation(
            ConversationStatus(id: "beta", name: "Feature B", state: .finished, active: false), in: .english))
        precondition(alphaNotice.title == "🔵 Feature A" && alphaNotice.body == "Running tests")
        precondition(alphaNotice.threadIdentifier == "codex-blink.alpha")
        precondition(betaNotice.title == "🟢 Feature B" && betaNotice.threadIdentifier != alphaNotice.threadIdentifier)
        precondition(NotificationPresenter.content(for: .manualOff(in: .english)).title == "⚫ Agentfly")
        precondition(NotificationPresenter.indicator(for: AgentState.error.color(at: Date(timeIntervalSince1970: 0))) == "🔴")
        precondition(NotificationPresenter.indicator(for: AgentState.waiting.color()) == "🟠")
        let iconAsset = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("AppIcon.icns")
        let blueIcon = NotificationPresenter.iconFile(for: AgentState.testing.color(), iconURL: iconAsset)
        let redIcon = NotificationPresenter.iconFile(for: AgentState.error.color(at: Date(timeIntervalSince1970: 0)),
                                                    iconURL: iconAsset)
        precondition(blueIcon != nil && redIcon != nil)
        let blueBitmap = NSBitmapImageRep(data: try Data(contentsOf: blueIcon!))
        let redBitmap = NSBitmapImageRep(data: try Data(contentsOf: redIcon!))
        let blueTail = blueBitmap?.colorAt(x: 64, y: 80)?.usingColorSpace(.deviceRGB)
        let redTail = redBitmap?.colorAt(x: 64, y: 80)?.usingColorSpace(.deviceRGB)
        precondition(blueTail != nil && blueTail!.blueComponent > blueTail!.redComponent * 1.4)
        precondition(redTail != nil && redTail!.redComponent > redTail!.greenComponent * 1.4)
        let head = blueBitmap?.colorAt(x: 64, y: 40)?.usingColorSpace(.deviceRGB)
        precondition(head != nil && head!.redComponent > head!.blueComponent)
        try FileManager.default.removeItem(at: blueIcon!)
        try FileManager.default.removeItem(at: redIcon!)
        print("PASS: native notifications show state color and group each conversation separately")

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
                                  settleDelay: 40_000_000, darkDelay: 120_000_000)
        toasts.observe(working)
        toasts.observe(testing)
        toasts.observe(finished)
        try await Task.sleep(nanoseconds: 80_000_000)
        precondition(presenter.shown == [finished])
        try await Task.sleep(nanoseconds: 170_000_000)
        precondition(presenter.shown == [finished])
        print("PASS: rapid changes coalesce; macOS owns notification dismissal")

        toasts.observe(testing)
        settings.enabled = false
        try await Task.sleep(nanoseconds: 70_000_000)
        precondition(presenter.shown == [finished] && presenter.cancellationCount > 0)
        toasts.observe(working)
        settings.enabled = true
        toasts.observe(working)
        try await Task.sleep(nanoseconds: 70_000_000)
        precondition(presenter.shown == [finished])
        toasts.observe(testing)
        try await Task.sleep(nanoseconds: 70_000_000)
        precondition(presenter.visible == testing)
        settings.enabled = false
        precondition(presenter.shown == [finished, testing] && presenter.cancellationCount > 1)
        print("PASS: mute cancels pending delivery; re-enable does not replay stale statuses")
        toasts.stop()

        settings.enabled = true
        let blinkPresenter = RecordingToasts()
        let blinkToasts = StatusToasts(settings: settings, presenter: blinkPresenter,
                                       settleDelay: 30_000_000, darkDelay: 110_000_000)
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

        let concurrentPresenter = RecordingToasts()
        let concurrent = StatusToasts(settings: settings, presenter: concurrentPresenter,
                                     settleDelay: 30_000_000)
        let alpha = ConversationStatus(id: "alpha", name: "Feature A", state: .working, active: true)
        let beta = ConversationStatus(id: "beta", name: "Feature B", state: .testing, active: true)
        concurrent.observeConversations([ToastStatus.conversation(alpha, in: .english)])
        precondition(concurrentPresenter.shown.isEmpty)
        concurrent.observeConversations([ToastStatus.conversation(alpha, in: .english),
                                         ToastStatus.conversation(beta, in: .english)])
        concurrent.observeConversations([ToastStatus.conversation(alpha, in: .english),
                                         ToastStatus.conversation(beta, in: .english)])
        try await Task.sleep(nanoseconds: 55_000_000)
        precondition(concurrentPresenter.visibleByID["beta"]?.subjectName == "Feature B")
        let alphaDone = ConversationStatus(id: "alpha", name: "Feature A", state: .finished, active: false)
        concurrent.observeConversations([ToastStatus.conversation(alphaDone, in: .english),
                                         ToastStatus.conversation(beta, in: .english)])
        try await Task.sleep(nanoseconds: 55_000_000)
        precondition(concurrentPresenter.visibleByID["alpha"]?.text == "Finished")
        precondition(concurrentPresenter.visibleByID["beta"] != nil)
        settings.enabled = false
        precondition(concurrentPresenter.cancellationCount > 0)
        precondition(concurrentPresenter.shown.count == 2)
        concurrent.stop()
        print("PASS: concurrent conversations receive independent, named, translated toasts")

        settings.enabled = true
        let pausePresenter = RecordingToasts()
        let pauseToasts = StatusToasts(settings: settings, presenter: pausePresenter,
                                     settleDelay: 30_000_000)
        pauseToasts.observeConversations([ToastStatus.conversation(alpha, in: .english)])
        pauseToasts.observeManualOff(in: .english)
        pauseToasts.observeManualOff(in: .english)
        try await Task.sleep(nanoseconds: 55_000_000)
        precondition(pausePresenter.shown.map(\.text) == ["Manually off"])
        pauseToasts.stop()
        print("PASS: manual off still produces a single toast during repeated refreshes")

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
