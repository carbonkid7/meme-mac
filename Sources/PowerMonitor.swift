import Foundation
import IOKit.ps

/// Things the Mac does on its own that can trigger a sound.
enum MacEvent: String, CaseIterable, Identifiable {
    case pluggedIn = "plug-in"
    case unplugged = "unplug"
    case batteryLow = "battery-low"
    case fullyCharged = "fully-charged"
    case wake

    var id: String { rawValue }
    var label: String {
        switch self {
        case .pluggedIn: "Charger plugged in"
        case .unplugged: "Charger unplugged"
        case .batteryLow: "Battery low"
        case .fullyCharged: "Fully charged"
        case .wake: "Wakes from sleep"
        }
    }
    var emoji: String {
        switch self {
        case .pluggedIn: "🔌"
        case .unplugged: "🪫"
        case .batteryLow: "😵"
        case .fullyCharged: "🔋"
        case .wake: "☀️"
        }
    }
    var hint: String {
        switch self {
        case .pluggedIn: "Power cable connected"
        case .unplugged: "Power cable removed"
        case .batteryLow: "Drops to \(PowerMonitor.lowBattery)% on battery"
        case .fullyCharged: "Reaches 100% on the charger"
        case .wake: "Lid opened or Mac woken up"
        }
    }
    var defaultOn: Bool { self != .wake }
}

/// Watches the power adapter and battery level (no permissions needed).
final class PowerMonitor {
    struct Snapshot: Equatable {
        var onAC: Bool
        var percent: Int?
        var charged: Bool
    }

    static let lowBattery = 20

    var onEvent: ((MacEvent) -> Void)?
    var onChange: ((Snapshot) -> Void)?
    private(set) var current: Snapshot?
    private var source: CFRunLoopSource?

    func start() {
        current = Self.read()
        if let current { onChange?(current) }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            Unmanaged<PowerMonitor>.fromOpaque(ctx).takeUnretainedValue().update()
        }, context)?.takeRetainedValue() else { return }
        source = src
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
    }

    func stop() {
        if let source { CFRunLoopSourceInvalidate(source) }
        source = nil
    }

    private func update() {
        guard let new = Self.read() else { return }
        let old = current
        current = new
        guard let old, old != new else { return }
        onChange?(new)
        if new.onAC != old.onAC { onEvent?(new.onAC ? .pluggedIn : .unplugged) }
        if !new.onAC, let p = new.percent, let was = old.percent, p <= Self.lowBattery, was > Self.lowBattery {
            onEvent?(.batteryLow)
        }
        if new.onAC, old.onAC, new.charged, !old.charged { onEvent?(.fullyCharged) }
    }

    static func read() -> Snapshot? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return nil }
        let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        var snap = Snapshot(onAC: type == kIOPMACPowerKey, percent: nil, charged: false)
        let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] ?? []
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            if let cur = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 {
                snap.percent = Int((Double(cur) / Double(max) * 100).rounded())
            }
            snap.charged = (d[kIOPSIsChargedKey] as? Bool ?? false) || (snap.percent ?? 0) >= 100
        }
        return snap
    }
}
