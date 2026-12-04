import Foundation
import Darwin

/// Return allocator-owned free pages after infrequent, allocation-heavy work.
/// This never frees live objects or changes the monitoring/history data.
enum MemoryReclaimer {
    private static let queue = DispatchQueue(label:"PulseBar.memory.reclaim",qos:.utility,autoreleaseFrequency:.workItem)
    private static let logEnabled = ProcessInfo.processInfo.environment["PULSEBAR_MEMORY_RELIEF_LOG"] == "1"

    static func schedule(reason:String) {
        queue.async {reclaim(reason:reason)}
    }

    static func reclaim(reason:String) {
        let began = ProcessInfo.processInfo.systemUptime
        let released = malloc_zone_pressure_relief(nil,64*1024*1024)
        if logEnabled {
            let elapsed = (ProcessInfo.processInfo.systemUptime-began)*1000
            fputs("PulseBar memory relief reason=\(reason) released_bytes=\(released) elapsed_ms=\(String(format:"%.3f",elapsed))\n",stderr)
        }
    }
}
