import Foundation

struct HistoryPoint: Codable, Identifiable {
    var id:Double { minute }
    var minute:Double
    var values:[String:Double] = [:]
    var counts:[String:Int] = [:]
    var receivedBytes = 0.0, sentBytes = 0.0
    var date:Date { Date(timeIntervalSince1970:minute) }
    mutating func merge(_ values:[String:Double], received:Double, sent:Double) {
        for (key,value) in values where value.isFinite {
            let count = counts[key,default:0]
            self.values[key] = key == "memory_pressure_level" ? max(self.values[key,default:0],value) : (self.values[key,default:0]*Double(count)+value)/Double(count+1)
            counts[key] = count+1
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
}
final class HistoryStore {
    static let shared = HistoryStore()
    private let lock = NSLock(), io = DispatchQueue(label:"PulseBar.history.disk",qos:.utility)
    private let url:URL?
    private var archive = HistoryArchive(), sessionReceived = 0.0, sessionSent = 0.0
    private var lastSavedMinute = -1.0
    init(url:URL? = nil, persistent:Bool = true) {
        self.url = persistent ? (url ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first!.appendingPathComponent("PulseBar/history.json")) : nil
        if let url = self.url, let data = try? Data(contentsOf:url), data.count < 128_000_000,let saved = try? JSONDecoder().decode(HistoryArchive.self,from:data), saved.version == 1 {
            archive = saved
            archive.points = Array(archive.points.filter { $0.minute.isFinite && $0.minute >= Date().timeIntervalSince1970-30*86400 }.sorted {$0.minute < $1.minute}.suffix(43_201))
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
            archive.points = Array(archive.points.suffix(max(1,min(30,retentionDays))*1440+1))
        }
        if !archive.points.isEmpty { archive.points[archive.points.count-1].merge(values,received:received,sent:sent) }
        let shouldSave = minute != lastSavedMinute
        if shouldSave { lastSavedMinute = minute }
        lock.unlock()
        if shouldSave { persist() }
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
    func clear() { lock.lock();archive.points = [];lock.unlock();persist() }
    func persist() {
        guard let url else { return }
        lock.lock();let value = archive;lock.unlock()
        io.async {
            autoreleasepool {
                do {
                    try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
                    let data = try JSONEncoder().encode(value); try data.write(to:url,options:.atomic)
                } catch { fputs("PulseBar history: \(error.localizedDescription)\n",stderr) }
            }
            // Temporary encoder/Data allocations must be gone before asking
            // malloc to return their unused pages to the operating system.
            MemoryReclaimer.reclaim(reason:"history-save")
        }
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
