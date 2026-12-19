import Foundation

enum AnomalyKind: String, CaseIterable, Codable, Identifiable {
    case cpu, memoryPressure, network, lowDisk

    var id: Self { self }

    var title: String {
        switch self {
        case .cpu: L("CPU 持续高负载")
        case .memoryPressure: L("持续内存压力")
        case .network: L("持续高网络流量")
        case .lowDisk: L("数据卷空间不足")
        }
    }

    var icon: String {
        switch self {
        case .cpu: "cpu"
        case .memoryPressure: "memorychip"
        case .network: "network"
        case .lowDisk: "internaldrive"
        }
    }

    var defaultRule: AnomalyRule {
        switch self {
        case .cpu: AnomalyRule(threshold: 90, duration: 30)
        case .memoryPressure: AnomalyRule(threshold: 2, duration: 30)
        case .network: AnomalyRule(threshold: 20, duration: 30)
        case .lowDisk: AnomalyRule(threshold: 10, duration: 60)
        }
    }

    var thresholdRange: ClosedRange<Double> {
        switch self {
        case .cpu: 1...100
        case .memoryPressure: 2...4
        case .network: 1...100_000
        case .lowDisk: 1...10_000
        }
    }

    var thresholdTitle: String {
        switch self {
        case .cpu: L("总 CPU ≥ %")
        case .memoryPressure: L("内存压力阈值")
        case .network: L("上传 + 下载 ≥ MB/s")
        case .lowDisk: L("可用空间 ≤ GB")
        }
    }

}

struct AnomalyRule: Codable, Equatable {
    var enabled = true
    var threshold: Double
    var duration: Int

    mutating func validate(for kind: AnomalyKind) {
        let bounds = kind.thresholdRange
        threshold = threshold.isFinite ? min(bounds.upperBound, max(bounds.lowerBound, threshold)) : kind.defaultRule.threshold
        if kind == .memoryPressure { threshold = threshold >= 4 ? 4 : 2 }
        duration = min(900, max(10, duration))
    }
}

struct AnomalyPreferences: Codable, Equatable {
    var notificationsEnabled = false
    private var rules: [String: AnomalyRule] = [:]

    subscript(kind: AnomalyKind) -> AnomalyRule {
        get { rules[kind.rawValue] ?? kind.defaultRule }
        set { rules[kind.rawValue] = newValue }
    }

    mutating func validate() {
        for kind in AnomalyKind.allCases where rules[kind.rawValue] != nil {
            self[kind].validate(for: kind)
        }
    }

}
