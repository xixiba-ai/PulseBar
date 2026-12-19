import SwiftUI

struct SamplingDiagnostics {
    let duration: Double
    let psAvailable: Bool
    let nettopRunning: Bool
    var nettopEnabled = true
    var psEnabled = true
    var effectiveInterval: Double? = nil
    var processInterval: Double? = nil
}

final class PerformanceDiagnostics: ObservableObject {
    struct Entry: Identifiable {
        let id = UUID()
        let date: Date
        let source: LocalizedText
        let message: LocalizedText
    }

    static let shared = PerformanceDiagnostics()
    private let lock = NSLock()
    private var entries: [Entry] = []

    var recentErrors: [Entry] {
        lock.lock()
        defer {lock.unlock()}
        return entries
    }

    func recordError(_ source: LocalizedText, _ message: LocalizedText) {
        let now = Date()
        lock.lock()
        if entries.contains(where: {
            $0.source == source && $0.message == message && abs(now.timeIntervalSince($0.date)) < 60
        }) {
            lock.unlock()
            return
        }
        entries.insert(Entry(date: now, source: source, message: message), at: 0)
        if entries.count > 20 {entries.removeLast()}
        lock.unlock()
        DispatchQueue.main.async { [weak self] in self?.objectWillChange.send() }
    }
}

struct PerformanceDiagnosticsView: View {
    @ObservedObject var model: MonitorModel
    @ObservedObject private var diagnostics: PerformanceDiagnostics
    @ObservedObject private var updates: AppUpdates

    init(model: MonitorModel) {
        self.model = model
        diagnostics = model.diagnostics
        updates = model.updates
    }

    var body: some View {
        let snapshot = model.snapshot
        let ownProcess = snapshot.rows.first {$0.id == getpid()}
        let sampling = snapshot.diagnostics
        let errors = diagnostics.recentErrors
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    MetricCard(title: L("PulseBar CPU"), icon: "cpu",
                               primary: ProcessColumn.cpu.format(ownProcess?.cpu, detail: true),
                               secondary: L("单核满载为 100%"), color: .teal)
                    MetricCard(title: L("PulseBar 内存"), icon: "memorychip",
                               primary: byteText(ownProcess?.memory),
                               secondary: L("物理内存占用"), color: .purple)
                    MetricCard(title: L("最近采样耗时"), icon: "timer",
                               primary: sampling.map {String(format: "%.1f ms", $0.duration * 1000)} ?? "—",
                               secondary: sampling == nil ? L("等待第一批进程样本") : timestamp(snapshot.timestamp),
                               color: .blue)
                }
                GroupBox(L("后台任务")) {
                    VStack(alignment: .leading, spacing: 9) {
                        let interval = sampling?.effectiveInterval ?? model.configuration.sampleInterval
                        let sampleStatus = sampling == nil ? L("等待采样") : L("每 \(seconds(interval)) 秒")
                        statusRow(L("系统采样"), sampleStatus)
                        if let processInterval = sampling?.processInterval {
                            statusRow(L("进程采样"), L("每 \(seconds(processInterval)) 秒"))
                        }
                        statusRow(L("进程网络"),
                                  snapshot.networkStatus,
                                  detail: sampling.map {$0.nettopRunning ? L("nettop 正在运行") : L("nettop 未运行")})
                        statusRow(L("ps 后备采样"),
                                  sampling?.psEnabled == false ? L("已暂停") : (sampling?.psAvailable == true ? L("数据可用") : L("等待采样")))
                        statusRow(L("分钟历史"), sampling == nil ? L("等待采样") : L("正在记录"))
                        statusRow(L("文件夹同步"), model.syncStatus)
                        statusRow(L("软件更新"),
                                  updates.busy ? L("正在检查或安装更新") : (updates.automaticallyChecks ? L("自动检查已启用") : L("自动检查已停用")),
                                  detail: updates.lastSuccess.map {date in L("上次成功检查 \(timestamp(date))")})
                    }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox(L("最近错误")) {
                    VStack(alignment: .leading, spacing: 8) {
                        if errors.isEmpty {
                            Text(L("本次运行尚未记录错误")).foregroundStyle(.secondary)
                        }
                        ForEach(errors) {entry in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(L(entry.source)).fontWeight(.medium)
                                    Spacer()
                                    Text(timestamp(entry.date)).foregroundStyle(.secondary)
                                }
                                Text(L(entry.message)).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                        }
                    }.font(.callout).padding(6).frame(maxWidth: .infinity, alignment: .leading)
                }
            }.padding(2)
        }
    }

    private func statusRow(_ title: String, _ status: String, detail: String? = nil) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(title).frame(width: 160, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(status)
                if let detail {Text(detail).font(.caption).foregroundStyle(.tertiary)}
            }.foregroundStyle(.secondary)
        }.font(.callout)
    }

    private func seconds(_ interval: Double) -> String {
        interval.formatted(.number.precision(.fractionLength(0...1)).locale(L10n.locale))
    }

    private func timestamp(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .standard).locale(L10n.locale))
    }
}
