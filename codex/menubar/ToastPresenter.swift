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

    static func iconFile(for color: LampRGB,
                         iconURL: URL? = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")) -> URL? {
        let side = 128
        guard let iconURL, let icon = NSImage(contentsOf: iconURL),
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                            isPlanar: false, colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side),
                  from: .zero, operation: .copy, fraction: 1)
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        // Recolor the firefly's abdomen and its glow; leave the face, wings and antennae intact.
        let target = NSColor(deviceRed: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255,
                             blue: CGFloat(color.blue) / 255, alpha: 1)
        for y in 74..<114 {
            for x in 40..<88 {
                let radius = hypot((Double(x) - 64) / 25, (Double(y) - 91) / 25)
                guard radius < 1, let original = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      original.alphaComponent > 0.1 else { continue }
                let amount = CGFloat(min(1, (1 - radius) * 3))
                let replacement: NSColor
                if color.isOff {
                    replacement = NSColor(deviceWhite: min(0.32, original.brightnessComponent * 0.4), alpha: 1)
                        .usingColorSpace(.deviceRGB)!
                } else {
                    replacement = NSColor(deviceHue: target.hueComponent,
                                          saturation: max(0.48, original.saturationComponent),
                                          brightness: original.brightnessComponent, alpha: 1)
                }
                bitmap.setColor(NSColor(deviceRed: original.redComponent * (1 - amount) + replacement.redComponent * amount,
                                        green: original.greenComponent * (1 - amount) + replacement.greenComponent * amount,
                                        blue: original.blueComponent * (1 - amount) + replacement.blueComponent * amount,
                                        alpha: original.alphaComponent), atX: x, y: y)
            }
        }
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
