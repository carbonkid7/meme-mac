import Foundation
import IOKit
import IOKit.hid
var n = 0
var dIter: io_iterator_t = 0
IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleSPUHIDDriver"), &dIter)
while case let d = IOIteratorNext(dIter), d != 0 {
    for (k, v) in [("SensorPropertyReportingState", 1), ("SensorPropertyPowerState", 1), ("ReportInterval", 1000)] { IORegistryEntrySetCFProperty(d, k as CFString, v as CFNumber) }
}
let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
IOHIDManagerSetDeviceMatching(mgr, [kIOHIDPrimaryUsagePageKey: 0xFF00, kIOHIDPrimaryUsageKey: 3] as CFDictionary)
IOHIDManagerRegisterInputReportCallback(mgr, { _, _, _, _, _, r, len in n += 1; if n % 100 == 1 { print("report len \(len)") } }, nil)
IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
print("open", String(format: "0x%x", IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))))
print("devices", (IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice>)?.count ?? 0)
DispatchQueue.main.asyncAfter(deadline: .now() + 4) { print("reports=\(n)"); exit(0) }
CFRunLoopRun()
