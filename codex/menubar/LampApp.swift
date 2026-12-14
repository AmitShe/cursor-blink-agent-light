import AppKit
import Combine
import SwiftUI

@MainActor
final class LampApp: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let control = LampControl(forceVirtual: CommandLine.arguments.contains("--virtual"))
    private let toastSettings = ToastSettings()
    private let languageSettings = LanguageSettings()
    private lazy var toasts = StatusToasts(settings: toastSettings, presenter: NotificationPresenter())
    private var testPresenter: NotificationPresenter?
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private var updates: LampUpdates?
    private var lastIcon: IconState?
    private var languageSubscription: AnyCancellable?

    private struct IconState: Equatable {
        let rgb: LampRGB?
        let symbol: String
        let description: String
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--test-notification") {
            let presenter = NotificationPresenter()
            testPresenter = presenter
            let language = languageSettings.language
            presenter.show(ToastStatus(id: "test", subjectID: "test", subjectName: "Agentfly",
                                       text: language.text("בדיקת התראה", "Notification test"),
                                       color: LampRGB(red: 0, green: 0, blue: 255), language: language))
            Task {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                NSApplication.shared.terminate(nil)
            }
            return
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        popover.behavior = .transient
        popover.delegate = self
        popover.contentSize = NSSize(width: 340, height: 460)
        let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/CodexBlink")
        updates = LampUpdates(control: control, directory: directory) { [weak self] in self?.updateIcon() }
        languageSubscription = languageSettings.$language.dropFirst().sink { [weak self] _ in self?.updateIcon() }
        updates?.refresh()
    }

    private func updateIcon() {
        let language = languageSettings.language
        if control.paused {
            toasts.observeManualOff(in: language)
        } else if control.virtualMode {
            toasts.observeConversations(control.conversations.map { ToastStatus.conversation($0, in: language) })
        } else {
            toasts.observe(ToastStatus.snapshot(paused: false, virtual: false,
                                               agent: nil, rgb: control.rgb, language: language))
        }
        let description = control.colorDescription(in: language)
        let state = IconState(rgb: control.rgb, symbol: control.symbolName, description: description)
        guard state != lastIcon else { return }
        lastIcon = state
        let color = control.lampColor
        let configuration = NSImage.SymbolConfiguration(paletteColors: [color])
        let image = NSImage(systemSymbolName: control.symbolName, accessibilityDescription: language.lampTitle)?
            .withSymbolConfiguration(configuration)
        image?.isTemplate = false
        item.button?.image = image
        item.button?.contentTintColor = color
        item.button?.toolTip = language.lampTitle + " — " + description
    }

    @objc private func togglePanel() {
        guard let button = item.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            updates?.refresh()
            if popover.contentViewController == nil {
                popover.contentViewController = NSHostingController(rootView: LampPanel(control: control, toastSettings: toastSettings,
                                                                                       languageSettings: languageSettings))
            }
            NSApplication.shared.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func popoverDidClose(_ notification: Notification) { popover.contentViewController = nil }

    func applicationWillTerminate(_ notification: Notification) {
        updates?.stop(); toasts.stop(); languageSubscription?.cancel()
    }
}

@main
struct CodexBlinkMenu {
    @MainActor static func main() {
        if let legacy = UserDefaults(suiteName: "com.amitsheffer.codex-blink-menubar") {
            SettingsMigration.copyLegacyPreferences(into: .standard, from: legacy)
        }
        let app = NSApplication.shared
        let delegate = LampApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
