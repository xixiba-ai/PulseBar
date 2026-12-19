import Foundation

extension AnomalyKind {
    func measured(in snapshot: Snapshot) -> Double? {
        switch self {
        case .cpu:
            return snapshot.cpu
        case .memoryPressure:
            guard let level = snapshot.advanced.memoryPressureLevel, [1, 2, 4].contains(level) else { return nil }
            return Double(level)
        case .network:
            guard let upload = snapshot.upload, let download = snapshot.download else { return nil }
            return upload + download
        case .lowDisk:
            return snapshot.storageTotal > 0 ? snapshot.storageFree : nil
        }
    }

    func breaches(_ value: Double, rule: AnomalyRule) -> Bool {
        guard value.isFinite, value >= 0, rule.enabled else { return false }
        switch self {
        case .cpu, .memoryPressure: return value >= rule.threshold
        case .network: return value >= rule.threshold * (1_024 * 1_024)
        case .lowDisk: return value <= rule.threshold * (1_024 * 1_024 * 1_024)
        }
    }

    func isMoreSevere(_ value: Double, than previous: Double) -> Bool {
        self == .lowDisk ? value < previous : value > previous
    }

    func formatValue(_ value: Double) -> String {
        switch self {
        case .cpu: value.formatted(.number.precision(.fractionLength(1)).locale(L10n.locale)) + "%"
        case .memoryPressure: value >= 4 ? L("严重") : (value >= 2 ? L("警告") : L("正常"))
        case .network: speedText(value)
        case .lowDisk: byteText(value)
        }
    }

    func formatProcessValue(_ value: Double) -> String {
        switch self {
        case .cpu: formatValue(value)
        case .memoryPressure: byteText(value)
        case .network, .lowDisk: speedText(value)
        }
    }

    private func processValue(_ row: ProcessRow) -> (value: Double?, estimated: Bool) {
        switch self {
        case .cpu: return (row.cpu, row.fallbackCPU)
        case .memoryPressure: return (row.memory, row.fallbackMemory)
        case .network: return (Self.total(row.download, row.upload), false)
        case .lowDisk: return (Self.total(row.read, row.write), false)
        }
    }

    private static func total(_ first: Double?, _ second: Double?) -> Double? {
        guard first != nil || second != nil else { return nil }
        return (first ?? 0) + (second ?? 0)
    }

    func topProcesses(_ rows: [ProcessRow]) -> [AnomalyProcess] {
        let processes = rows.compactMap { row -> AnomalyProcess? in
            let metric = processValue(row)
            guard let value = metric.value, value.isFinite, value > 0 else { return nil }
            return AnomalyProcess(id: row.id, name: String(row.name.prefix(256)), protected: row.isProtectedPlaceholder,
                                  value: value, estimated: metric.estimated)
        }
        return Array(processes.sorted { left, right in
            left.value == right.value ? left.id < right.id : left.value > right.value
        }.prefix(5))
    }
}

extension AnomalyPreferences {
    func observations(in snapshot: Snapshot) -> [AnomalyKind: Double] {
        var values: [AnomalyKind: Double] = [:]
        for kind in AnomalyKind.allCases {
            if let value = kind.measured(in: snapshot), kind.breaches(value, rule: self[kind]) {
                values[kind] = value
            }
        }
        return values
    }

    func breachedKinds(in snapshot: Snapshot) -> Set<AnomalyKind> {
        Set(observations(in: snapshot).keys)
    }
}

struct AnomalyProcess: Codable, Identifiable, Equatable {
    let id: Int32
    let name: String
    let protected: Bool
    let value: Double
    let estimated: Bool

    var title: String { protected ? L("受保护进程") : name }
}

struct AnomalyEvent: Codable, Identifiable, Equatable {
    let id: UUID
    let kind: AnomalyKind
    let start: Date
    var lastSeen: Date
    var duration: TimeInterval
    var peak: Double
    var peakTime: Date
    var processes: [AnomalyProcess] = []
    var processTime: Date?
}

struct AnomalyStreak {
    let rule: AnomalyRule
    let startUptime: TimeInterval
    var lastUptime: TimeInterval
    var event: AnomalyEvent
    var recorded = false

    init(kind: AnomalyKind, rule: AnomalyRule, at snapshot: Snapshot, value: Double) {
        self.rule = rule
        startUptime = snapshot.uptime
        lastUptime = snapshot.uptime
        event = AnomalyEvent(id: UUID(), kind: kind, start: snapshot.timestamp, lastSeen: snapshot.timestamp,
                             duration: 0, peak: value, peakTime: snapshot.timestamp)
    }

    mutating func observe(_ value: Double, snapshot: Snapshot, freshProcesses: Bool) {
        lastUptime = snapshot.uptime
        event.lastSeen = max(event.start, snapshot.timestamp)
        event.duration = max(0, snapshot.uptime - startUptime)
        let isNewPeak = event.kind.isMoreSevere(value, than: event.peak)
        if isNewPeak {
            event.peak = value
            event.peakTime = snapshot.timestamp
        }
        let distance = abs(snapshot.timestamp.timeIntervalSince(event.peakTime))
        let priorDistance = event.processTime.map { abs($0.timeIntervalSince(event.peakTime)) } ?? .infinity
        if freshProcesses, distance < priorDistance {
            let processes = event.kind.topProcesses(snapshot.rows)
            if !processes.isEmpty {
                event.processes = processes
                event.processTime = snapshot.timestamp
            }
        }
    }
}
