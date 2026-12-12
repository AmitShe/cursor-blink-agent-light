import Darwin
import Foundation

@MainActor
final class LampUpdates {
    private let control: LampControl
    private let changed: @MainActor () -> Void
    private var timer: Timer?
    private var watcher: DispatchSourceFileSystemObject?

    init(control: LampControl, directory: URL, changed: @escaping @MainActor () -> Void) {
        self.control = control
        self.changed = changed
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let descriptor = open(directory.path, O_EVTONLY)
        if descriptor >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: .main)
            source.setEventHandler { [weak self] in Task { @MainActor in self?.refresh() } }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            watcher = source
        }
    }

    func refresh() {
        control.refresh()
        if control.paused {
            timer?.invalidate()
            timer = nil
            // If watching is unavailable, keep only a slow, pause-safe retry.
            if watcher == nil { startTimer(interval: 2) }
        } else if timer == nil {
            startTimer(interval: 0.25)
        }
        Task {
            await control.refreshColor()
            changed()
        }
    }

    private func startTimer(interval: TimeInterval) {
        let source = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        source.tolerance = interval * 0.1
        RunLoop.main.add(source, forMode: .common)
        timer = source
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        watcher?.cancel()
        watcher = nil
    }
}
