import Foundation
import UserNotifications

/// Lets macOS place, animate, group, and dismiss status notifications.
@MainActor
final class NotificationPresenter: NSObject, ToastPresenting, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private var deliveries: [UUID: Task<Void, Never>] = [:]

    override init() {
        super.init()
        center.delegate = self
    }

    static func indicator(for color: LampRGB) -> String {
        if color.isOff { return "⚫" }
        let r = color.red, g = color.green, b = color.blue
        if b > r && b > g { return r > b / 3 ? "🟣" : "🔵" }
        if g > r && g >= b { return b > g / 2 ? "🔵" : "🟢" }
        if b > r / 2 { return "🟣" }
        if g > r * 2 / 3 { return "🟡" }
        if g > r / 4 { return "🟠" }
        return "🔴"
    }

    static func content(for status: ToastStatus) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = indicator(for: status.color) + " " + (status.subjectName ?? "Agentfly")
        content.body = status.text
        content.threadIdentifier = "agentfly." + status.subjectID
        return content
    }

    func show(_ status: ToastStatus) {
        let token = UUID()
        deliveries[token] = Task { [weak self] in
            guard let self else { return }
            defer { deliveries[token] = nil }
            let granted = (try? await center.requestAuthorization(options: [.alert])) ?? false
            guard granted, !Task.isCancelled else { return }
            let content = Self.content(for: status)
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            guard !Task.isCancelled else { return }
            try? await center.add(request)
        }
    }

    func cancelPending() {
        for delivery in deliveries.values { delivery.cancel() }
        deliveries.removeAll()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        // Opening a notification must not alter the lamp or conversation state.
        completionHandler()
    }
}
