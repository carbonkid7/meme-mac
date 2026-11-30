import Foundation
import IOKit
import IOKit.hid

var count = 0
let cb: IOHIDReportCallback = { _, result, _, _, _, report, len in
    guard len >= 18 else { return }
    func i32(_ o: Int) -> Int32 { var v: Int32 = 0; memcpy(&v, report + o, 4); return Int32(littleEndian: v) }
    count += 1
    if count % 50 == 0 {
        print(String(format: "len=%d x=%.3f y=%.3f z=%.3f", len, Double(i32(6))/65536, Double(i32(10))/65536, Double(i32(14))/65536))
    }
    if count > 500 { exit(0) }
}

var iter: io_iterator_t = 0
IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleSPUHIDDevice"), &iter)
var found = false
while case let svc = IOIteratorNext(iter), svc != 0 {
    let page = IORegistryEntryCreateCFProperty(svc, "PrimaryUsagePage" as CFString, nil, 0)?.takeRetainedValue() as? Int
    let usage = IORegistryEntryCreateCFProperty(svc, "PrimaryUsage" as CFString, nil, 0)?.takeRetainedValue() as? Int
    guard page == 0xFF00, usage == 3 else { continue }
    found = true
    // wake the driver (child)
    var childIter: io_iterator_t = 0
    IORegistryEntryGetChildIterator(svc, kIOServicePlane, &childIter)
    while case let child = IOIteratorNext(childIter), child != 0 {
        for (k, v) in [("SensorPropertyReportingState", 1), ("SensorPropertyPowerState", 1), ("ReportInterval", 1000)] {
            let r = IORegistryEntrySetCFProperty(child, k as CFString, v as CFNumber)
            print("set \(k) -> \(String(format: "0x%x", r))")
        }
    }
    guard let dev = IOHIDDeviceCreate(kCFAllocatorDefault, svc) else { print("create failed"); continue }
    let r = IOHIDDeviceOpen(dev, IOOptionBits(kIOHIDOptionsTypeNone))
    print("open -> \(String(format: "0x%x", r))")
    let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    IOHIDDeviceRegisterInputReportCallback(dev, buf, 64, cb, nil)
    IOHIDDeviceScheduleWithRunLoop(dev, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
}
var dIter: io_iterator_t = 0
IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleSPUHIDDriver"), &dIter)
while case let d = IOIteratorNext(dIter), d != 0 {
    for (k, v) in [("SensorPropertyReportingState", 1), ("SensorPropertyPowerState", 1), ("ReportInterval", 1000)] {
        let r = IORegistryEntrySetCFProperty(d, k as CFString, v as CFNumber)
        print("drv set \(k) -> \(String(format: "0x%x", r))")
    }
}
if !found { print("no accel"); exit(1) }
DispatchQueue.main.asyncAfter(deadline: .now() + 5) { print("timeout, reports=\(count)"); exit(2) }
CFRunLoopRun()
