import AppKit
import SwiftUI

@MainActor
final class LampApp: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let control = LampControl(forceVirtual: CommandLine.arguments.contains("--virtual"))
    private let toastSettings = ToastSettings()
    private lazy var toasts = StatusToasts(settings: toastSettings, presenter: ToastPresenter())
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private var updates: LampUpdates?
    private var lastIcon: IconState?

    private struct IconState: Equatable {
        let rgb: LampRGB?
        let symbol: String
        let description: String
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        popover.behavior = .transient
        popover.delegate = self
        popover.contentSize = NSSize(width: 320, height: 320)
        let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/CodexBlink")
        updates = LampUpdates(control: control, directory: directory) { [weak self] in self?.updateIcon() }
        updates?.refresh()
    }

    private func updateIcon() {
        toasts.observe(ToastStatus.snapshot(paused: control.paused, virtual: control.virtualMode,
                                           agent: control.agentState, rgb: control.rgb))
        let state = IconState(rgb: control.rgb, symbol: control.symbolName, description: control.colorDescription)
        guard state != lastIcon else { return }
        lastIcon = state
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
            updates?.refresh()
            if popover.contentViewController == nil {
                popover.contentViewController = NSHostingController(rootView: LampPanel(control: control, toastSettings: toastSettings))
            }
            NSApplication.shared.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func popoverDidClose(_ notification: Notification) { popover.contentViewController = nil }

    func applicationWillTerminate(_ notification: Notification) { updates?.stop(); toasts.stop() }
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
