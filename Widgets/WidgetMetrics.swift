import Foundation
import Darwin
import IOKit.ps

/// Widget extensions have their own sandbox. Read system APIs directly rather than
/// reaching into the containing app's files or inventing an application group.
struct WidgetMetrics: Codable, Sendable {
    var cpuPercent: Double?
    var memoryUsed: UInt64?
    var memoryTotal: UInt64?
    var storageAvailable: UInt64?
    var storageTotal: UInt64?
    var batteryPercent: Double?
    var batteryCharging: Bool?
    var batteryPresent: Bool?
    var networkReceiveBytesPerSecond: Double?
    var networkSendBytesPerSecond: Double?

    static let unavailable = WidgetMetrics()

    static func sample() async -> WidgetMetrics {
        let start = cpuTicks()
        let networkStart = networkCounters()
        let startTime = ProcessInfo.processInfo.systemUptime
        try? await Task.sleep(nanoseconds: 300_000_000)
        let end = cpuTicks()
        let networkEnd = networkCounters()
        let elapsed = ProcessInfo.processInfo.systemUptime - startTime
        var metrics = WidgetMetrics()
        if let networkStart, let networkEnd, elapsed > 0 {
            var received: UInt64 = 0
            var sent: UInt64 = 0
            var comparableInterfaces = 0
            for (name, end) in networkEnd {
                guard let start = networkStart[name], end.received >= start.received, end.sent >= start.sent else { continue }
                received += end.received - start.received
                sent += end.sent - start.sent
                comparableInterfaces += 1
            }
            if comparableInterfaces > 0 {
                metrics.networkReceiveBytesPerSecond = Double(received) / elapsed
                metrics.networkSendBytesPerSecond = Double(sent) / elapsed
            }
        }
        if let start, let end, end.busy >= start.busy, end.total >= start.total {
            let busy = end.busy - start.busy
            let all = end.total - start.total
            if all > 0 { metrics.cpuPercent = min(100, Double(busy) / Double(all) * 100) }
        }
        var total: UInt64 = 0
        var totalSize = MemoryLayout<UInt64>.size
        if sysctlbyname("hw.memsize", &total, &totalSize, nil, 0) == 0, total > 0 {
            metrics.memoryTotal = total
        }
        var vm = vm_statistics64()
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        var pageSize: vm_size_t = 0
        if result == KERN_SUCCESS, host_page_size(host, &pageSize) == KERN_SUCCESS {
            // Same used-memory estimate as the status-bar sampler, not an exact
            // reconstruction of Activity Monitor's per-process App Memory.
            let pages = UInt64(vm.active_count) + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)
            let used = pages * UInt64(pageSize)
            metrics.memoryUsed = metrics.memoryTotal.map { min($0, used) } ?? used
        }
        var disk = statfs()
        // This system directory is on the APFS Data volume and is sandbox-readable.
        if statfs("/System/Volumes/Data", &disk) == 0, disk.f_blocks > 0 {
            metrics.storageTotal = UInt64(disk.f_blocks) * UInt64(disk.f_bsize)
            metrics.storageAvailable = min(UInt64(disk.f_bavail) * UInt64(disk.f_bsize), metrics.storageTotal!)
        }
        if let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] {
            metrics.batteryPresent = false
            for source in sources {
                guard let values = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any],
                      values[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
                metrics.batteryPresent = true
                if let current = values[kIOPSCurrentCapacityKey] as? Double,
                   let maximum = values[kIOPSMaxCapacityKey] as? Double, maximum > 0 {
                    metrics.batteryPercent = min(100, max(0, current / maximum * 100))
                }
                metrics.batteryCharging = values[kIOPSIsChargingKey] as? Bool
                break
            }
        }
        return metrics
    }

    private static func cpuTicks() -> (busy: UInt64, total: UInt64)? {
        var cpu = host_cpu_load_info()
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &cpu) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let busy = UInt64(cpu.cpu_ticks.0) + UInt64(cpu.cpu_ticks.1) + UInt64(cpu.cpu_ticks.3)
        return (busy, busy + UInt64(cpu.cpu_ticks.2))
    }

    private struct NetworkCounter {
        let received: UInt64
        let sent: UInt64
    }

    private static func networkCounters() -> [String: NetworkCounter]? {
        // NET_RT_IFLIST2 returns if_data64; getifaddrs' 32-bit counters wrap on
        // busy interfaces. Physical en* interfaces avoid counting VPN overlays twice.
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var size = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var data = Data(count: size)
        let result = data.withUnsafeMutableBytes { raw in
            sysctl(&mib, u_int(mib.count), raw.baseAddress, &size, nil, 0)
        }
        guard result == 0 else { return nil }
        return data.withUnsafeBytes { raw -> [String: NetworkCounter]? in
            var offset = 0
            var counters: [String: NetworkCounter] = [:]
            while offset + 4 <= size {
                let length = Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                guard length >= 4, offset + length <= size else { return nil }
                let messageType = raw[offset + 3]
                if messageType == RTM_IFINFO2, length >= MemoryLayout<if_msghdr2>.size {
                    let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    if message.ifm_flags & IFF_UP != 0, message.ifm_flags & IFF_LOOPBACK == 0 {
                        var nameBuffer = [CChar](repeating: 0, count: Int(IFNAMSIZ))
                        if if_indextoname(UInt32(message.ifm_index), &nameBuffer) != nil {
                            let name = String(cString: nameBuffer)
                            if name.hasPrefix("en") {
                                counters[name] = NetworkCounter(received: message.ifm_data.ifi_ibytes, sent: message.ifm_data.ifi_obytes)
                            }
                        }
                    }
                }
                offset += length
            }
            return counters
        }
    }
}
