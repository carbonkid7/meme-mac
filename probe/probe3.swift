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
var lp = (0.0,0.0,0.0); var mx = 0.0; var sum = 0.0
var ctxs: [String:Int] = [:]
IOHIDManagerRegisterInputReportCallback(mgr, { ctx, _, sender, _, _, r, len in
  func i(_ o: Int) -> Double { var v: Int32 = 0; memcpy(&v, r + o, 4); return Double(Int32(littleEndian: v))/65536 }
  let x=i(6), y=i(10), z=i(14)
  let dev = Unmanaged<IOHIDDevice>.fromOpaque(sender!).takeUnretainedValue()
  let p = (IOHIDDeviceGetProperty(dev, "Product" as CFString) as? String) ?? "?"
  ctxs[p, default: 0] += 1
  guard p == "accel" else { return }
  n += 1
  if n < 50 { lp = (x,y,z); return }
  lp.0 += (x-lp.0)*0.02; lp.1 += (y-lp.1)*0.02; lp.2 += (z-lp.2)*0.02
  let d = sqrt(pow(x-lp.0,2)+pow(y-lp.1,2)+pow(z-lp.2,2)); mx = max(mx,d); sum += d
  if n == 60 { print(String(format: "sample g=(%.3f, %.3f, %.3f)", x,y,z)) }
}, nil)
IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
print("open", String(format: "0x%x", IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))))
print("devices", (IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice>)?.count ?? 0)
DispatchQueue.main.asyncAfter(deadline: .now() + 4) { print("per-product", ctxs); print(String(format: "accel n=%d mean=%.4f max=%.4f g", n, sum/Double(n), mx)); exit(0) }
CFRunLoopRun()
