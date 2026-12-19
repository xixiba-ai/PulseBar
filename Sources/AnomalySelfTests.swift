import Foundation

func runAnomalySelfTests() -> Int32 {
    var failures: Int32 = 0
    func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() { failures += 1; print("FAIL: \(message)") }
    }

    let now = Date()
    let base = floor(now.timeIntervalSince1970 / 60) * 60
    let beginning = Date(timeIntervalSince1970: base)
    let location = FileManager.default.temporaryDirectory.appendingPathComponent("PulseBar.anomalies.\(UUID())")
    defer { try? FileManager.default.removeItem(at: location) }
    let url = location.appendingPathComponent("history.json")
    let store = HistoryStore(url: url)
    var preferences = AnomalyPreferences()
    preferences.notificationsEnabled = true
    for kind in AnomalyKind.allCases { preferences[kind].duration = 10 }
    var notifications: [AnomalyKind] = []

    func sample(_ seconds: Double, cpu: Double? = 92, processes: Bool = true) {
        var snapshot = Snapshot()
        snapshot.timestamp = beginning.addingTimeInterval(seconds)
        snapshot.uptime = 200 + seconds
        snapshot.cpu = cpu
        snapshot.advanced.memoryPressureLevel = cpu == nil ? nil : 2
        snapshot.upload = cpu == nil ? nil : 20 * 1_024 * 1_024
        snapshot.download = cpu == nil ? nil : 5 * 1_024 * 1_024
        snapshot.storageTotal = cpu == nil ? 0 : 200 * 1_024 * 1_024 * 1_024
        snapshot.storageFree = 2 * 1_024 * 1_024 * 1_024
        var first = PBProcess(), second = PBProcess()
        first.pid = 103
        second.pid = 104
        snapshot.rows = [
            ProcessRow(raw: first, name: "First", identity: nil, fallbackCPU: false, fallbackMemory: false,
                       cpu: 250, gpu: nil, memory: 10, upload: 80, download: 20, read: 0, write: 100),
            ProcessRow(raw: second, name: "Second", identity: nil, fallbackCPU: false, fallbackMemory: true,
                       cpu: 20, gpu: nil, memory: 25, upload: 20, download: nil, read: nil, write: 250),
        ]
        let values = cpu.map { ["cpu_percent": $0] } ?? [:]
        store.append(date: snapshot.timestamp, values: values, received: 0, sent: 0, retentionDays: 7)
        store.observeAnomalies(snapshot: snapshot, preferences: preferences, sampleInterval: 2, retentionDays: 7,
                               freshProcesses: processes) { notifications.append($0.kind) }
    }

    sample(0)
    sample(2)
    sample(4)
    check(store.events().isEmpty, "Brief high measurements are not recorded")
    sample(15)
    sample(17)
    sample(19)
    sample(21)
    sample(23)
    check(store.events().isEmpty, "A sampling gap resets sustained duration")
    sample(25, cpu: 95, processes: false)
    let first = store.events()
    check(Set(first.map(\.kind)) == Set(AnomalyKind.allCases), "Each sustained anomaly category records an event")
    check(first.first { $0.kind == .cpu }?.processes.first?.id == 103, "Missing fresh rows preserves earlier CPU process evidence")
    check(first.first { $0.kind == .memoryPressure }?.processes.first?.id == 104, "Memory uses process footprint/RSS")
    check(first.first { $0.kind == .network }?.processes.first?.id == 103, "Network ranks process traffic")
    check(first.first { $0.kind == .lowDisk }?.processes.first?.id == 104, "Low disk reports processes by storage I/O")
    sample(27, cpu: 100)
    let peak = store.events().first { $0.kind == .cpu }
    check(peak?.peak == 100 && peak?.processTime == peak?.peakTime && peak?.duration == 12, "An open event extends and captures fresh processes at a later peak")
    check(notifications.count == 4, "Sustained events only submit one notification each")
    let chartPoints = store.points(hours: 1, now: beginning.addingTimeInterval(30))
    check(chartPoints.first?.peaks?["cpu_percent"]?.value == 100, "Minute history keeps the raw maximum")
    check((chartPoints.first?.values["cpu_percent"] ?? 100) < 100, "Raw peak does not replace the minute average")
    sample(29, cpu: nil)
    for second in stride(from: 31.0, through: 41, by: 2) { sample(second) }
    check(store.events().count == 8, "A new sustained episode after an unavailable sample records separately")
    store.flush()
    let restored = HistoryStore(url: url)
    check(restored.events() == store.events(), "Event/process data survives archive reload")
    check(restored.points(hours: 1, now: beginning.addingTimeInterval(45)).first?.peaks?["cpu_percent"]?.value == 100,
          "Raw peak survives archive reload")
    restored.clear()
    check(restored.events().isEmpty && restored.points(hours: 1).isEmpty, "Clearing history also clears anomaly events")
    restored.flush()
    check(HistoryStore(url: url).events().isEmpty, "Clearing anomaly events reaches the archive")

    let legacy = Data("""
    {"version":1,"points":[{"minute":\(base),"values":{"cpu_percent":12},"counts":{},"receivedBytes":0,"sentBytes":0}],
    "network":{"day":"","received":0,"sent":0,"lastUpdated":0}}
    """.utf8)
    do {
        let archive = try JSONDecoder().decode(HistoryArchive.self, from: legacy)
        let series = HistoryChartSeries(points: archive.points, key: "cpu_percent")
        check(archive.anomalyEvents == nil && series.peak?.isMinuteValue == true && series.peak?.sample.value == 12,
              "Existing archives without peaks or events still load")
    } catch { check(false, "Legacy archive decode: \(error)") }

    let chartInput = [
        HistoryPoint(minute: base, values: ["cpu_percent": 10]),
        HistoryPoint(minute: base + 60),
        HistoryPoint(minute: base + 120, values: ["cpu_percent": 20]),
    ]
    let series = HistoryChartSeries(points: chartInput, key: "cpu_percent")
    check(series.segments.count == 2 && series.readings[base + 60] == nil, "Unavailable minutes remain visible as gaps")
    let selection = series.selection(from: base + 145, to: base + 130)
    check(selection == (base + 120)..<(base + 180), "Reverse drags select the correct complete minute")
    check(HistoryChartSeries(points: chartInput, key: "cpu_percent", selection: selection).readings.count == 1,
          "Chart zoom only uses selected minute records")
    check(!AnomalyNotifications.canNotify(last: 1000, now: 1899) && AnomalyNotifications.canNotify(last: 1000, now: 1900),
          "Same-kind notification cooldown expires at 15 minutes")
    do {
        var values = Dictionary(uniqueKeysWithValues: (0..<32).map { ("cpu_core_\($0)_percent", 91.23456789012345) })
        for key in HistoryPoint.peakMetrics { values[key] = 90.12345678901234 }
        var point = HistoryPoint(minute: base)
        point.merge(values, received: 13_783_123.0, sent: 24_951_124.0, timestamp: base + 43.1234567)
        point.counts = [:]
        let archive = HistoryArchive(points: Array(repeating: point, count: 43_201), anomalyEvents: store.events())
        let bytes = try JSONEncoder().encode(archive).count
        check(bytes < HistoryStore.archiveByteLimit, "Thirty days with 32 cores and all chart peaks fit the read limit")
        print("Thirty-day history fixture: \(bytes) bytes")
    } catch { check(false, "Thirty-day history encode: \(error)") }
    if failures == 0 { print("Anomaly and interactive history self-tests passed") }
    return failures == 0 ? 0 : 1
}
