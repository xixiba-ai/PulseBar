import SwiftUI
import WidgetKit

struct PulseBarEntry: TimelineEntry {
    let date: Date
    let metrics: WidgetMetrics
    var preview = false
}

struct PulseBarProvider: TimelineProvider {
    func placeholder(in context: Context) -> PulseBarEntry {
        PulseBarEntry(date: .now, metrics: .unavailable, preview: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (PulseBarEntry) -> Void) {
        Task { completion(PulseBarEntry(date: .now, metrics: await WidgetMetrics.sample())) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PulseBarEntry>) -> Void) {
        Task {
            let entry = PulseBarEntry(date: .now, metrics: await WidgetMetrics.sample())
            // A request, not a promised refresh rate: WidgetKit controls the budget.
            completion(Timeline(entries: [entry], policy: .after(entry.date.addingTimeInterval(15 * 60))))
        }
    }
}

enum PulseBarWidgetMetric: String {
    case overview, cpu, memory, storage, network, battery
    var title: String {
        switch self {
        case .overview: return WL("系统概览")
        case .cpu: return "CPU"
        case .memory: return WL("内存")
        case .storage: return WL("存储")
        case .network: return WL("网络")
        case .battery: return WL("电池")
        }
    }
    var symbol: String {
        switch self {
        case .overview: return "waveform.path.ecg"
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .storage: return "internaldrive"
        case .network: return "network"
        case .battery: return "battery.75percent"
        }
    }
    var color: Color {
        switch self {
        case .overview, .cpu: return .cyan
        case .memory: return .purple
        case .storage: return .orange
        case .network: return .blue
        case .battery: return .green
        }
    }
}

struct PulseBarWidgetView: View {
    let entry: PulseBarEntry
    let metric: PulseBarWidgetMetric
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: family == .systemSmall && metric == .overview ? 6 : 10) {
            HStack(spacing: 5) {
                Image(systemName: metric.symbol).foregroundStyle(metric.color)
                Text(metric.title).font(.caption.bold())
                Spacer()
                if family == .systemMedium { Text("PulseBar").font(.caption2).foregroundStyle(.secondary) }
            }
            if metric == .overview {
                if family == .systemMedium {
                    HStack(alignment: .top, spacing: 16) {
                        metricColumn(.cpu)
                        metricColumn(.memory)
                        metricColumn(.storage)
                        metricColumn(.network)
                    }
                } else {
                    compactRow(.cpu)
                    compactRow(.memory)
                    compactRow(.storage)
                    compactRow(.network)
                }
            } else {
                Text(value(metric)).font(.system(size: family == .systemSmall ? 30 : 36, weight: .semibold, design: .rounded)).minimumScaleFactor(0.65).lineLimit(1)
                if let ratio = ratio(metric) {
                    ProgressView(value: ratio).tint(metric.color)
                }
                Text(detail(metric)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            HStack(spacing: 3) {
                Text(entry.preview ? WL("等待系统采样") : WL("采样"))
                if !entry.preview { Text(entry.date, style: .time) }
            }
            .font(.system(size: 9)).foregroundStyle(.secondary)
        }
        .containerBackground(for: .widget) {
            LinearGradient(colors: [Color(.windowBackgroundColor), metric.color.opacity(0.10)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .accessibilityElement(children: .combine)
    }

    private func metricColumn(_ metric: PulseBarWidgetMetric) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(metric.title).font(.caption2).foregroundStyle(.secondary)
            Text(value(metric)).font(.system(size: 22, weight: .semibold, design: .rounded)).minimumScaleFactor(0.65).lineLimit(1)
            if let ratio = ratio(metric) { ProgressView(value: ratio).tint(metric.color) }
            Text(detail(metric)).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(2)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func compactRow(_ metric: PulseBarWidgetMetric) -> some View {
        HStack {
            Text(metric.title).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(value(metric)).font(.caption.monospacedDigit().bold())
        }
    }

    private func value(_ metric: PulseBarWidgetMetric) -> String {
        guard !entry.preview else { return "—" }
        switch metric {
        case .cpu: return entry.metrics.cpuPercent.map(percent) ?? WL("不可用")
        case .memory: return memoryRatio.map { percent($0 * 100) } ?? WL("不可用")
        case .storage: return entry.metrics.storageAvailable.map(bytes) ?? WL("不可用")
        case .network: return entry.metrics.networkReceiveBytesPerSecond.map { "↓\(rate($0))" } ?? WL("不可用")
        case .battery:
            if entry.metrics.batteryPresent == false { return WL("无电池") }
            return entry.metrics.batteryPercent.map(percent) ?? WL("不可用")
        case .overview: return ""
        }
    }

    private var memoryRatio: Double? {
        guard let used = entry.metrics.memoryUsed, let total = entry.metrics.memoryTotal, total > 0 else { return nil }
        return Double(used) / Double(total)
    }

    private func ratio(_ metric: PulseBarWidgetMetric) -> Double? {
        switch metric {
        case .cpu: return entry.metrics.cpuPercent.map { $0 / 100 }
        case .memory: return memoryRatio
        case .storage:
            guard let available = entry.metrics.storageAvailable, let total = entry.metrics.storageTotal, total > 0 else { return nil }
            return 1 - Double(available) / Double(total)
        case .battery: return entry.metrics.batteryPercent.map { $0 / 100 }
        case .overview, .network: return nil
        }
    }

    private func detail(_ metric: PulseBarWidgetMetric) -> String {
        if entry.preview { return WL("系统按需刷新") }
        switch metric {
        case .cpu: return WL("所有核心 · 0.3秒采样")
        case .memory:
            if let used = entry.metrics.memoryUsed, let total = entry.metrics.memoryTotal { return "\(bytes(used)) / \(bytes(total))" }
            return WL("系统未提供读数")
        case .storage: return WL("Data 卷可用空间")
        case .network:
            if let sent = entry.metrics.networkSendBytesPerSecond { return WL("↑\(rate(sent)) · 短时采样") }
            return WL("系统未提供读数")
        case .battery:
            if entry.metrics.batteryPresent == false { return WL("使用外接电源的 Mac") }
            if let charging = entry.metrics.batteryCharging { return charging ? WL("正在充电") : WL("未充电") }
            return WL("系统未提供读数")
        case .overview: return ""
        }
    }

    private func percent(_ value: Double) -> String { String(format: "%.0f%%", value) }
    private func bytes(_ value: UInt64) -> String { ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .memory) }
    private func rate(_ value: Double) -> String {
        if value >= 1_000_000 { return String(format: "%.1fM/s", value / 1_000_000) }
        if value >= 1_000 { return String(format: "%.0fK/s", value / 1_000) }
        return String(format: "%.0fB/s", value)
    }
}

struct PulseBarMetricWidget: Widget {
    let metric: PulseBarWidgetMetric
    init() { metric = .overview }
    init(metric: PulseBarWidgetMetric) { self.metric = metric }
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "local.pulsebar.monitor.widget.\(metric.rawValue)", provider: PulseBarProvider()) { entry in
            PulseBarWidgetView(entry: entry, metric: metric)
        }
        .configurationDisplayName("PulseBar · \(metric.title)")
        .description(WL("真实系统快照。由 macOS 按需刷新，显示上次采样时间。"))
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct PulseBarWidgets: WidgetBundle {
    var body: some Widget {
        PulseBarMetricWidget(metric: .overview)
        PulseBarMetricWidget(metric: .cpu)
        PulseBarMetricWidget(metric: .memory)
        PulseBarMetricWidget(metric: .storage)
        PulseBarMetricWidget(metric: .network)
        PulseBarMetricWidget(metric: .battery)
    }
}
