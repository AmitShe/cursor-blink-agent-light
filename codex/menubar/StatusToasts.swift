import Combine
import Foundation

@MainActor
final class ToastSettings: ObservableObject {
    static let key = "statusToastsEnabled"
    private let defaults: UserDefaults
    @Published var enabled: Bool {
        didSet { if enabled != oldValue { defaults.set(enabled, forKey: Self.key) } }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.object(forKey: Self.key) == nil ? true : defaults.bool(forKey: Self.key)
    }
}

struct ToastStatus: Equatable {
    let id: String
    let text: String
    let color: LampRGB

    static let off = ToastStatus(id: "off", text: "כבוי", color: LampRGB(red: 0, green: 0, blue: 0))
    static let manualOff = ToastStatus(id: "manual-off", text: "כבוי ידנית", color: LampRGB(red: 0, green: 0, blue: 0))

    static func snapshot(paused: Bool, virtual: Bool, agent: AgentState?, rgb: LampRGB?) -> ToastStatus? {
        if paused { return .manualOff }
        if virtual {
            let state = agent ?? .idle
            return ToastStatus(id: "agent-\(state.rawValue)", text: state.label,
                              color: state.color(at: Date(timeIntervalSince1970: 0)))
        }
        guard let rgb, !rgb.isOff else { return nil }
        let key = rgb.name == "צבע מותאם" ? "\(rgb.red),\(rgb.green),\(rgb.blue)" : rgb.name
        return ToastStatus(id: "color-" + key, text: "צבע הנורה: " + rgb.name, color: rgb)
    }
}

struct ToastGate {
    enum Decision { case schedule, cancel, unchanged }
    private var baseline: ToastStatus?
    private var latest: ToastStatus?
    private var pending: ToastStatus?

    mutating func observe(_ status: ToastStatus, enabled: Bool) -> Decision {
        latest = status
        guard enabled, let baseline else {
            self.baseline = status
            pending = nil
            return .cancel
        }
        if status.id == baseline.id {
            pending = nil
            return .cancel
        }
        if status.id == pending?.id { return .unchanged }
        pending = status
        return .schedule
    }

    mutating func consume(enabled: Bool) -> ToastStatus? {
        defer { pending = nil }
        guard enabled, let pending else { return nil }
        baseline = pending
        return pending
    }

    mutating func silence() {
        baseline = latest
        pending = nil
    }
}

@MainActor
protocol ToastPresenting: AnyObject {
    func show(_ status: ToastStatus)
    func hide()
}

@MainActor
final class StatusToasts {
    private let settings: ToastSettings
    private let presenter: ToastPresenting
    private let settleDelay: UInt64
    private let darkDelay: UInt64
    private let duration: UInt64
    private var gate = ToastGate()
    private var pending: Task<Void, Never>?
    private var dark: Task<Void, Never>?
    private var dismissal: Task<Void, Never>?
    private var isDark = false
    private var subscription: AnyCancellable?

    init(settings: ToastSettings, presenter: ToastPresenting,
         settleDelay: UInt64 = 500_000_000, darkDelay: UInt64 = 1_000_000_000,
         duration: UInt64 = 3_000_000_000) {
        self.settings = settings
        self.presenter = presenter
        self.settleDelay = settleDelay
        self.darkDelay = darkDelay
        self.duration = duration
        subscription = settings.$enabled.dropFirst().sink { [weak self] enabled in
            if !enabled { self?.silence() }
        }
    }

    func observe(_ status: ToastStatus?) {
        if let status {
            isDark = false
            dark?.cancel(); dark = nil
            process(status)
        } else if !isDark {
            isDark = true
            guard settings.enabled else { return }
            // A blinking device's dark frame is not a new status. A sustained
            // black readback is treated as off only after the blink interval.
            dark = Task { [weak self] in
                guard let self else { return }
                do { try await Task.sleep(nanoseconds: darkDelay) } catch { return }
                guard !Task.isCancelled else { return }
                process(.off)
            }
        }
    }

    private func process(_ status: ToastStatus) {
        switch gate.observe(status, enabled: settings.enabled) {
        case .unchanged: return
        case .cancel:
            pending?.cancel(); pending = nil
        case .schedule:
            pending?.cancel()
            pending = Task { [weak self] in
                guard let self else { return }
                do { try await Task.sleep(nanoseconds: settleDelay) } catch { return }
                guard !Task.isCancelled, let status = gate.consume(enabled: settings.enabled) else { return }
                presenter.show(status)
                dismissal?.cancel()
                dismissal = Task { [weak self] in
                    guard let self else { return }
                    do { try await Task.sleep(nanoseconds: duration) } catch { return }
                    guard !Task.isCancelled else { return }
                    presenter.hide()
                }
            }
        }
    }

    private func silence() {
        pending?.cancel(); pending = nil
        dark?.cancel(); dark = nil
        dismissal?.cancel(); dismissal = nil
        gate.silence()
        presenter.hide()
    }

    func stop() {
        silence()
        subscription?.cancel(); subscription = nil
    }
}
