import AppKit
import SwiftUI

struct StatusToastView: View {
    let status: ToastStatus

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: status.color.isOff ? "lightbulb.slash" : "lightbulb.fill")
                .font(.system(size: 23, weight: .medium))
                .foregroundStyle(Color(nsColor: status.color.screenColor))
                .frame(width: 42, height: 42)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 4) {
                Text("נורת הסוכן").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Text(status.text).font(.system(size: 14, weight: .semibold)).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(width: 320, height: 88)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.primary.opacity(0.08)))
        .environment(\.layoutDirection, .rightToLeft)
    }
}

@MainActor
final class ToastPresenter: ToastPresenting {
    private var panel: NSPanel?

    func show(_ status: ToastStatus) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let window = panel ?? NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        window.ignoresMouseEvents = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.contentView = NSHostingView(rootView: StatusToastView(status: status))
        let frame = screen.visibleFrame
        window.setFrame(NSRect(x: frame.maxX - 336, y: frame.maxY - 104, width: 320, height: 88), display: true)
        panel = window
        window.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }
}
