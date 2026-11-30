import Foundation
import IOKit
import IOKit.hid
import QuartzCore

/// Reads the undocumented Apple Silicon accelerometer (AppleSPUHIDDevice, usage page 0xFF00 / usage 3).
/// Reports are 22 bytes; x/y/z are little-endian Int32 at offsets 6/10/14, in 1/65536 g.
final class SensorReader {
    var onSample: ((Double, Double, Double, CFTimeInterval) -> Void)?
    private(set) var sampleRate: Double = 0
    private(set) var isRunning = false

    private var manager: IOHIDManager?
    private var lockedDevice: UnsafeMutableRawPointer?
    private var samplesThisSecond = 0
    private var lastSampleTime: CFTimeInterval = 0
    private var rateTimer: Timer?

    @discardableResult
    func start() -> Bool {
        stop()
        Self.wakeDrivers()
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(mgr, [kIOHIDPrimaryUsagePageKey: 0xFF00,
                                            kIOHIDPrimaryUsageKey: 3] as CFDictionary)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputReportCallback(mgr, { ctx, _, sender, _, _, report, length in
            guard let ctx, length >= 18 else { return }
            Unmanaged<SensorReader>.fromOpaque(ctx).takeUnretainedValue().handle(report, sender)
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        guard IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess,
              let devices = IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice>, !devices.isEmpty else {
            return false
        }
        manager = mgr
        isRunning = true
        lastSampleTime = CACurrentMediaTime()
        rateTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.sampleRate = Double(self.samplesThisSecond)
            self.samplesThisSecond = 0
            // Watchdog: sensor can go quiet after sleep; poke it again.
            if CACurrentMediaTime() - self.lastSampleTime > 2 { Self.wakeDrivers() }
        }
        return true
    }

    func stop() {
        rateTimer?.invalidate(); rateTimer = nil
        if let manager {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        manager = nil
        lockedDevice = nil
        isRunning = false
    }

    private func handle(_ report: UnsafeMutablePointer<UInt8>, _ sender: UnsafeMutableRawPointer?) {
        // Several matching devices can exist; stick with the first one that talks.
        if lockedDevice == nil { lockedDevice = sender }
        guard sender == lockedDevice else { return }
        func axis(_ offset: Int) -> Double {
            var v: Int32 = 0
            memcpy(&v, report + offset, 4)
            return Double(Int32(littleEndian: v)) / 65536.0
        }
        let t = CACurrentMediaTime()
        lastSampleTime = t
        samplesThisSecond += 1
        onSample?(axis(6), axis(10), axis(14), t)
    }

    /// Ask the sensor hub drivers to power on and stream at ~1 kHz.
    static func wakeDrivers() {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleSPUHIDDriver"), &iter) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iter) }
        while case let driver = IOIteratorNext(iter), driver != 0 {
            for (key, value) in [("SensorPropertyReportingState", 1), ("SensorPropertyPowerState", 1), ("ReportInterval", 1000)] {
                IORegistryEntrySetCFProperty(driver, key as CFString, value as CFNumber)
            }
            IOObjectRelease(driver)
        }
    }
}
