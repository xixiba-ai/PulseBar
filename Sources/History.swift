import Foundation

struct HistoryPeak: Codable, Equatable {
    let value: Double
    let timestamp: Double

    init(value: Double, timestamp: Double) {
        self.value = value
        self.timestamp = timestamp
    }

    init(from decoder: Decoder) throws {
        var fields = try decoder.unkeyedContainer()
        value = try fields.decode(Double.self)
        timestamp = try fields.decode(Double.self)
    }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.unkeyedContainer()
        try fields.encode(value)
        try fields.encode(timestamp)
    }
}

struct HistoryPoint: Codable, Identifiable {
    // Per-core values are exported as minutes and are not selectable chart metrics.
    static let peakMetrics: Set<String> = [
        "cpu_percent", "memory_percent", "memory_bytes", "swap_bytes", "upload_bps", "download_bps",
        "gpu_percent", "cpu_temperature_c", "gpu_temperature_c", "fan_rpm", "disk_used_percent",
        "memory_pressure_level", "battery_percent", "battery_health_percent"
    ]
    var id:Double { minute }
    var minute:Double
    var values:[String:Double] = [:]
    var counts:[String:Int] = [:]
    var receivedBytes = 0.0, sentBytes = 0.0
    var peaks: [String: HistoryPeak]?
    var date:Date { Date(timeIntervalSince1970:minute) }
    mutating func merge(_ values:[String:Double], received:Double, sent:Double, timestamp: Double? = nil) {
        for (key,value) in values where value.isFinite {
            let count = counts[key,default:0]
            self.values[key] = key == "memory_pressure_level" ? max(self.values[key,default:0],value) : (self.values[key,default:0]*Double(count)+value)/Double(count+1)
            counts[key] = count+1
            if let timestamp, Self.peakMetrics.contains(key), value > (peaks?[key]?.value ?? -.infinity) {
                if peaks == nil { peaks = [:] }
                peaks?[key] = HistoryPeak(value: value, timestamp: timestamp)
            }
        }
        receivedBytes += max(0,received); sentBytes += max(0,sent)
    }
}
struct NetworkTotals: Codable {
    var day = ""
    var received = 0.0, sent = 0.0
    var lastUpdated = 0.0
}
struct HistoryArchive: Codable {
    var version = 1
    var points:[HistoryPoint] = []
    var network = NetworkTotals()
    var anomalyEvents: [AnomalyEvent]?
}
final class HistoryStore {
    static let shared = HistoryStore()
    static let archiveByteLimit = 128_000_000
    private let lock = NSLock(), io = DispatchQueue(label:"PulseBar.history.disk",qos:.utility)
    private let url:URL?
    private var archive = HistoryArchive(), sessionReceived = 0.0, sessionSent = 0.0
    private var lastSavedMinute = -1.0
    private var archiveReadFailed = false
    private var streaks: [AnomalyKind: AnomalyStreak] = [:]
    private static let eventLimit = 2_000
    init(url:URL? = nil, persistent:Bool = true) {
        self.url = persistent ? (url ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first!.appendingPathComponent("PulseBar/history.json")) : nil
        if let url = self.url, FileManager.default.fileExists(atPath: url.path) {
            do {
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size < Self.archiveByteLimit else { throw ArchiveError.tooLarge }
                let data = try Data(contentsOf: url)
                let saved = try JSONDecoder().decode(HistoryArchive.self, from: data)
                guard saved.version == 1 else { throw ArchiveError.unsupportedVersion }
                archive = saved
                archive.points = Array(archive.points.filter { $0.minute.isFinite && $0.minute >= Date().timeIntervalSince1970-30*86400 }.sorted {$0.minute < $1.minute}.suffix(43_201))
                trimEvents(before: Date().addingTimeInterval(-30 * 86_400))
            } catch {
                archiveReadFailed = true
                PerformanceDiagnostics.shared.recordError("分钟历史", "无法读取本机历史：\(localizedErrorText(error))")
            }
        }
    }
    private enum ArchiveError: LocalizedError {
        case tooLarge, unsupportedVersion

        var errorDescription: String? {
            switch self {
            case .tooLarge: L("历史档案超过大小上限")
            case .unsupportedVersion: L("历史档案版本不受支持")
            }
        }
    }
    static func dayKey(_ date:Date) -> String { let cal = Calendar.current;let c = cal.dateComponents([.year,.month,.day],from:date);return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)" }
    func append(date:Date, values:[String:Double], received:Double, sent:Double, retentionDays:Int) {
        let minute = floor(date.timeIntervalSince1970/60)*60
        lock.lock()
        let day = Self.dayKey(date)
        if archive.network.day != day { archive.network = NetworkTotals(day:day) }
        archive.network.received += max(0,received); archive.network.sent += max(0,sent); archive.network.lastUpdated = date.timeIntervalSince1970
        sessionReceived += max(0,received); sessionSent += max(0,sent)
        if archive.points.last?.minute != minute {
            if !archive.points.isEmpty {archive.points[archive.points.count-1].counts = [:]}
            archive.points.append(HistoryPoint(minute:minute))
            let cutoff = minute-Double(max(1,min(30,retentionDays)))*86400
            if let index = archive.points.firstIndex(where:{$0.minute >= cutoff}),index > 0 { archive.points.removeFirst(index) }
            let overflow = archive.points.count - (max(1,min(30,retentionDays))*1440+1)
            if overflow > 0 { archive.points.removeFirst(overflow) }
            trimEvents(before: Date(timeIntervalSince1970: cutoff))
        }
        if !archive.points.isEmpty { archive.points[archive.points.count-1].merge(values,received:received,sent:sent,timestamp:date.timeIntervalSince1970) }
        let shouldSave = minute != lastSavedMinute
        if shouldSave { lastSavedMinute = minute }
        lock.unlock()
        if shouldSave { persist() }
    }
    private func trimEvents(before cutoff: Date) {
        guard let count = archive.anomalyEvents?.count, count > 0 else { return }
        archive.anomalyEvents?.removeAll { $0.lastSeen < cutoff }
        if count > Self.eventLimit, let retainedCount = archive.anomalyEvents?.count, retainedCount > Self.eventLimit {
            archive.anomalyEvents?.removeFirst(retainedCount - Self.eventLimit)
        }
    }
    func events() -> [AnomalyEvent] {
        lock.lock()
        let events = archive.anomalyEvents ?? []
        lock.unlock()
        return Array(events.reversed())
    }
    func needsAnomalyProcesses(for kinds: Set<AnomalyKind>) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return kinds.contains { kind in
            guard let streak = streaks[kind] else { return true }
            return !streak.recorded || streak.event.processes.isEmpty
        }
    }
    func observeAnomalies(snapshot: Snapshot, preferences: AnomalyPreferences, sampleInterval: TimeInterval,
                          retentionDays: Int, freshProcesses: Bool = true,
                          notify: (AnomalyEvent) -> Void = AnomalyNotifications.shared.post) {
        let observations = preferences.observations(in: snapshot)
        let maxGap = max(3, 2.5 * sampleInterval)
        var changesRequireSave = false
        var notifications: [AnomalyEvent] = []
        lock.lock()
        for kind in AnomalyKind.allCases {
            let rule = preferences[kind]
            let previous = streaks[kind]
            let gap = previous.map { snapshot.uptime - $0.lastUptime } ?? .infinity
            let wallGap = previous.map { snapshot.timestamp.timeIntervalSince($0.event.lastSeen) } ?? .infinity
            let continuous = gap > 0 && gap <= maxGap && wallGap >= 0 && wallGap <= maxGap && previous?.rule == rule
            guard let value = observations[kind] else {
                changesRequireSave = changesRequireSave || previous?.recorded == true
                streaks.removeValue(forKey: kind)
                continue
            }
            if !continuous { changesRequireSave = changesRequireSave || previous?.recorded == true }
            var streak = (continuous ? previous : nil) ?? AnomalyStreak(kind: kind, rule: rule, at: snapshot, value: value)
            streak.observe(value, snapshot: snapshot, freshProcesses: freshProcesses)
            if streak.recorded {
                if let index = archive.anomalyEvents?.lastIndex(where: { $0.id == streak.event.id }) {
                    archive.anomalyEvents?[index] = streak.event
                }
            } else if streak.event.duration >= Double(rule.duration) {
                streak.recorded = true
                if archive.anomalyEvents == nil { archive.anomalyEvents = [] }
                archive.anomalyEvents?.append(streak.event)
                trimEvents(before: snapshot.timestamp.addingTimeInterval(-Double(max(1, min(30, retentionDays))) * 86_400))
                changesRequireSave = true
                if preferences.notificationsEnabled { notifications.append(streak.event) }
            }
            streaks[kind] = streak
        }
        lock.unlock()
        if changesRequireSave { persist() }
        notifications.forEach(notify)
    }
    func totals(now:Date = Date()) -> (todayIn:Double,todayOut:Double,sessionIn:Double,sessionOut:Double) {
        lock.lock();defer { lock.unlock() }
        return (archive.network.day == Self.dayKey(now) ? archive.network.received : 0, archive.network.day == Self.dayKey(now) ? archive.network.sent : 0,sessionReceived,sessionSent)
    }
    func resetTotals(today:Bool, session:Bool) {
        lock.lock()
        if today { archive.network = NetworkTotals(day:Self.dayKey(Date())) }
        if session { sessionReceived = 0;sessionSent = 0 }
        lock.unlock();persist()
    }
    func points(hours:Double,now:Date = Date(),limit:Int? = nil) -> [HistoryPoint] {
        lock.lock();let points = archive.points.filter {$0.minute >= now.timeIntervalSince1970-hours*3600 && $0.minute <= now.timeIntervalSince1970+60};lock.unlock()
        guard let limit,limit > 0,points.count > limit else { return points }
        let chunk = Int(ceil(Double(points.count)/Double(limit)))
        return stride(from:0,to:points.count,by:chunk).map { start in
            let source = Array(points[start..<min(start+chunk,points.count)])
            var point = HistoryPoint(minute:source[0].minute)
            for p in source { point.merge(p.values,received:p.receivedBytes,sent:p.sentBytes) }
            return point
        }
    }
    func clear() {
        lock.lock()
        archive.points = []
        archive.anomalyEvents = nil
        streaks.removeAll()
        archiveReadFailed = false
        lock.unlock()
        persist()
    }
    func persist() {
        guard let url else { return }
        lock.lock()
        guard !archiveReadFailed else { lock.unlock(); return }
        let value = archive
        io.async {
            autoreleasepool {
                do {
                    try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
                    let data = try JSONEncoder().encode(value)
                    guard data.count < Self.archiveByteLimit else { throw ArchiveError.tooLarge }
                    try data.write(to: url, options: .atomic)
                } catch {
                    PerformanceDiagnostics.shared.recordError("分钟历史", "无法保存本机历史：\(localizedErrorText(error))")
                }
            }
            // Temporary encoder/Data allocations must be gone before asking
            // malloc to return their unused pages to the operating system.
            MemoryReclaimer.reclaim(reason:"history-save")
        }
        lock.unlock()
    }
    func flush() { persist();io.sync {} }
    static func csv(_ points:[HistoryPoint]) -> String {
        let keys = Set(points.flatMap {$0.values.keys}).sorted()
        let formatter = ISO8601DateFormatter()
        var lines = [(["timestamp","received_bytes","sent_bytes"]+keys).joined(separator:",")]
        for point in points {
            let values = keys.map { point.values[$0].map {String(format:"%.6f",locale:Locale(identifier:"en_US_POSIX"),$0)} ?? "" }
            lines.append(([formatter.string(from:point.date),String(format:"%.0f",point.receivedBytes),String(format:"%.0f",point.sentBytes)]+values).joined(separator:","))
        }
        return lines.joined(separator:"\n")+"\n"
    }
}
