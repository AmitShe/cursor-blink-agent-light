import AppKit
import SwiftUI

@MainActor
final class LampApp: NSObject, NSApplicationDelegate {
    private let control = LampControl(forceVirtual: CommandLine.arguments.contains("--virtual"))
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: LampPanel(control: control))
        popover.contentSize = NSSize(width: 320, height: 260)
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    private func refresh() {
        control.refresh()
        Task {
            await control.refreshColor()
            updateIcon()
        }
    }

    private func updateIcon() {
        let color = control.lampColor
        let configuration = NSImage.SymbolConfiguration(paletteColors: [color])
        let image = NSImage(systemSymbolName: control.symbolName, accessibilityDescription: "נורת הסוכן")?
            .withSymbolConfiguration(configuration)
        image?.isTemplate = false
        item.button?.image = image
        item.button?.contentTintColor = color
        item.button?.toolTip = "נורת הסוכן — " + control.colorDescription
    }

    @objc private func togglePanel() {
        guard let button = item.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            refresh()
            NSApplication.shared.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct CodexBlinkMenu {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = LampApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
