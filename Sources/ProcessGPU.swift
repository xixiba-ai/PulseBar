import Foundation
import IOKit

/// Driver-reported GPU execution time divided by wall time, not device utilization.
/// IORegistry GPU counters are nanoseconds; overlapping queues can exceed 100%.
struct ProcessGPUCounters: Equatable {
    // Preserve each client's counter array: queue additions/removals rebaseline.
    // AppUsage has no queue ID; sorted counters make array reorder harmless.
    var clients: [UInt64: [UInt64]] = [:]
}

struct ProcessGPUTracker {
    private var previous: [Identity: ProcessGPUCounters] = [:]
    private var previousTime: Double?

    mutating func update(_ current: [Identity: ProcessGPUCounters], at now: Double) -> [Identity: Double] {
        defer { previous = current; previousTime = now }
        guard let then = previousTime, now.isFinite, then.isFinite, now > then, now - then < 30 else { return [:] }
        var result: [Identity: Double] = [:]
        for (identity, counters) in current {
            guard let old = previous[identity], !counters.clients.isEmpty,
                  Set(counters.clients.keys) == Set(old.clients.keys) else { continue }
            var delta = 0.0, valid = true
            for (client, values) in counters.clients {
                guard let prior = old.clients[client], !values.isEmpty, values.count == prior.count else { valid = false; break }
                for (value, baseline) in zip(values.sorted(), prior.sorted()) {
                    guard value >= baseline else { valid = false; break }
                    delta += Double(value - baseline)
                }
                if !valid { break }
            }
            if valid { result[identity] = delta / (now - then) / 10_000_000 }
        }
        return result
    }
}

final class ProcessGPUProvider {
    private var tracker = ProcessGPUTracker()

    func sample() -> [Identity: Double] {
        var accelerators: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &accelerators) == KERN_SUCCESS else {
            return tracker.update([:], at: clockTime())
        }
        defer { IOObjectRelease(accelerators) }
        var counters: [Identity: ProcessGPUCounters] = [:]
        var identities: [Int32: Identity] = [:]
        var visited = Set<UInt64>()
        var invalidPIDs = Set<Int32>()
        while case let accelerator = IOIteratorNext(accelerators), accelerator != 0 {
            defer { IOObjectRelease(accelerator) }
            var children: io_iterator_t = 0
            guard IORegistryEntryCreateIterator(accelerator, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &children) == KERN_SUCCESS else { return tracker.update([:], at: clockTime()) }
            defer { IOObjectRelease(children) }
            while case let entry = IOIteratorNext(children), entry != 0 {
                defer { IOObjectRelease(entry) }
                var entryID: UInt64 = 0
                guard IORegistryEntryGetRegistryEntryID(entry, &entryID) == KERN_SUCCESS, visited.insert(entryID).inserted,
                      let creator = property(entry, "IOUserClientCreator") as? String,
                      let pid = Self.creatorPID(creator) else { continue }
                // Prefer a direct total if present; never count it again through AppUsage.
                let direct = property(entry, "accumulatedGPUTime")
                let appUsage = property(entry, "AppUsage")
                guard direct != nil || appUsage != nil else { continue }
                guard let values = Self.counterValues(direct: direct, appUsage: appUsage) else { invalidPIDs.insert(pid); continue }
                if identities[pid] == nil {
                    var raw = PBProcess(); _ = pb_process(pid, &raw)
                    identities[pid] = Identity(raw)
                }
                guard let identity = identities[pid] else { continue }
                counters[identity, default: ProcessGPUCounters()].clients[entryID] = values
            }
            if IOIteratorIsValid(children) == 0 { return tracker.update([:], at: clockTime()) }
        }
        if IOIteratorIsValid(accelerators) == 0 { return tracker.update([:], at: clockTime()) }
        counters = counters.filter { !invalidPIDs.contains($0.key.pid) }
        return tracker.update(counters, at: clockTime())
    }

    static func creatorPID(_ creator: String) -> Int32? {
        guard creator.hasPrefix("pid "), let comma = creator.firstIndex(of: ","),
              let pid = Int32(creator[creator.index(creator.startIndex, offsetBy: 4)..<comma]), pid > 0 else { return nil }
        return pid
    }

    static func counterValues(direct: Any?, appUsage: Any?) -> [UInt64]? {
        func counter(_ value: Any?) -> UInt64? {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue.isFinite, number.doubleValue >= 0,
                  !["f", "d"].contains(String(cString: number.objCType)) else { return nil }
            return number.uint64Value
        }
        if direct != nil { return counter(direct).map { [$0] } }
        guard let usage = appUsage as? [[String: Any]], !usage.isEmpty else { return nil }
        var values: [UInt64] = []
        for row in usage {
            guard let value = counter(row["accumulatedGPUTime"]) else { return nil }
            values.append(value)
        }
        return values
    }

    private func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}
