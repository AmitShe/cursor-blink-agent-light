import Foundation
import IOKit.hid

// Only the documented RGB-read feature report is sent; color writes still go
// through blink-status and its shared control lock.
final class NativeBlinkReader: @unchecked Sendable {
    private let lock = NSLock()
    private let serial: String?
    private var manager: IOHIDManager?
    private var device: IOHIDDevice?

    init(serial: String?) { self.serial = serial?.lowercased() }

    func read() -> LampRGB? {
        lock.lock()
        defer { lock.unlock() }
        if device == nil {
            let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
            IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: 0x27b8, kIOHIDProductIDKey: 0x01ed] as CFDictionary)
            guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return nil }
            self.manager = manager
            for candidate in devices {
                let value = (IOHIDDeviceGetProperty(candidate, kIOHIDSerialNumberKey as CFString) as? String)?.lowercased()
                if let serial, !serial.isEmpty, serial != value { continue }
                // Mk1 uses a different read protocol; retain the CLI fallback.
                if value?.hasPrefix("1") == true { continue }
                device = candidate
                break
            }
        }
        guard let device else { return nil }
        guard IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
            self.device = nil; manager = nil; return nil
        }
        // Release the open device between samples so the bridge's CLI can open
        // it normally. Retain enumeration state, not exclusive USB ownership.
        defer { IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)) }
        // blink1_readRGB: report 1, command 'r', LED 0, nine-byte buffer.
        // https://github.com/todbot/blink1-tool/blob/main/blink1-lib.c
        var report: [UInt8] = [1, 114, 0, 0, 0, 0, 0, 0, 0]
        let sent = report.withUnsafeBufferPointer {
            IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, 1, $0.baseAddress!, $0.count)
        }
        guard sent == kIOReturnSuccess else { self.device = nil; manager = nil; return nil }
        var count = report.count
        let received = report.withUnsafeMutableBufferPointer {
            IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, 1, $0.baseAddress!, &count)
        }
        guard received == kIOReturnSuccess, count >= 5, report[0] == 1, report[1] == 114 else {
            self.device = nil; manager = nil; return nil
        }
        return LampRGB(red: Int(report[2]), green: Int(report[3]), blue: Int(report[4]))
    }
}
