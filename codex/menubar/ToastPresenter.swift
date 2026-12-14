import AppKit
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
        content.threadIdentifier = "codex-blink." + status.subjectID
        return content
    }

    static func iconFile(for color: LampRGB) -> URL? {
        let side = 128
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                            isPlanar: false, colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor(srgbRed: 0.16, green: 0.17, blue: 0.23, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 4, y: 4, width: 120, height: 120),
                     xRadius: 27, yRadius: 27).fill()
        let channel: (Int) -> CGFloat = { CGFloat(pow(Double($0) / 255, 1 / 2.2)) }
        let light = color.isOff ? NSColor.secondaryLabelColor : NSColor(srgbRed: channel(color.red),
                                                                       green: channel(color.green),
                                                                       blue: channel(color.blue), alpha: 1)
        light.setFill()
        NSBezierPath(ovalIn: NSRect(x: 35, y: 44, width: 58, height: 58)).fill()
        NSBezierPath(roundedRect: NSRect(x: 48, y: 29, width: 32, height: 24),
                     xRadius: 6, yRadius: 6).fill()
        NSBezierPath(roundedRect: NSRect(x: 53, y: 19, width: 22, height: 13),
                     xRadius: 5, yRadius: 5).fill()
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("codex-blink-" + UUID().uuidString + ".png")
        do { try png.write(to: url, options: .atomic); return url } catch { return nil }
    }

    func show(_ status: ToastStatus) {
        let token = UUID()
        deliveries[token] = Task { [weak self] in
            guard let self else { return }
            defer { deliveries[token] = nil }
            let granted = (try? await center.requestAuthorization(options: [.alert])) ?? false
            guard granted, !Task.isCancelled else { return }
            let content = Self.content(for: status)
            let iconURL = Self.iconFile(for: status.color)
            defer { if let iconURL { try? FileManager.default.removeItem(at: iconURL) } }
            if let iconURL, let attachment = try? UNNotificationAttachment(identifier: "lamp", url: iconURL) {
                content.attachments = [attachment]
            }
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
}
