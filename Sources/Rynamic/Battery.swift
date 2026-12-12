import Foundation
import IOKit.ps

/// Battery state for the island header. Macs without a battery -> percent = nil.
final class BatteryMonitor: ObservableObject {
    static let shared = BatteryMonitor()
    @Published private(set) var percent: Int?
    @Published private(set) var charging = false
    private var source: CFRunLoopSource?

    private init() {
        update()
        // Called by macOS whenever the power state changes.
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        if let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let me = Unmanaged<BatteryMonitor>.fromOpaque(ctx).takeUnretainedValue()
            DispatchQueue.main.async { me.update() }
        }, ctx)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
            source = src
        }
    }

    func update() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { percent = nil; return }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType,
                  let cur = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0
            else { continue }
            percent = Int((Double(cur) / Double(max) * 100).rounded())
            charging = (d[kIOPSIsChargingKey] as? Bool) == true
                || (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            return
        }
        percent = nil
    }

    var symbol: String {
        guard let p = percent else { return "battery.0" }
        if charging { return "battery.100.bolt" }
        switch p {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }
}
