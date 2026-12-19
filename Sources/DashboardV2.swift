import SwiftUI
import AppKit

struct Dashboard:View {
    @ObservedObject var model:MonitorModel
    var body:some View {
        VStack(spacing:12) {
            HStack {
                Image(systemName:"waveform.path.ecg").font(.system(size:22,weight:.medium)).foregroundStyle(.teal)
                Text("PulseBar").font(.system(size:19,weight:.semibold))
                Spacer()
                Button {model.help()} label:{Image(systemName:"questionmark.circle")}.buttonStyle(.plain).help(L("指标说明"))
                Menu {
                    Button(L("打开独立窗口")) {model.openWindow?()}
                    Button(L("悬浮监测面板")) {model.openFloating?()}
                    Button(L("配置状态栏")) {model.section = "settings"}
                    Button(L("检查更新")) {model.updates.check()}
                    Divider();Button(L("关于 PulseBar")) {model.about()}
                    Divider();Button(L("退出 PulseBar")) {NSApp.terminate(nil)}
                } label:{Image(systemName:"ellipsis.circle")}.menuStyle(.borderlessButton).frame(width:20).accessibilityLabel(L("更多操作")).help(L("更多操作"))
            }
            Picker(L("面板"),selection:$model.section) {
                Text(L("概览")).tag("overview");Text(L("进程")).tag("processes");Text(L("历史")).tag("history");Text(L("硬件 / 网络")).tag("hardware");Text(L("异常事件")).tag("events")
                Text(L("性能诊断")).tag("diagnostics")
                Text(L("配置")).tag("settings")
            }.pickerStyle(.segmented).labelsHidden().accessibilityLabel(L("面板页面"))
            if model.section != "settings" {UpdateControls(updates:model.updates,dialogs:model.dialogs)}
            Group {
                switch model.section {
                case "events":AnomalyEventsView(model:model)
                case "diagnostics":PerformanceDiagnosticsView(model:model)
                case "settings":SettingsView(model:model)
                case "history":HistoryView(model:model)
                case "hardware":HardwareView(model:model)
                case "processes":ProcessPane(model:model)
                default:
                    VStack(spacing:10) {
                        if !model.configuration.popupModules.isEmpty {
                            ScrollView {
                                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:10),count:4),spacing:10) {
                                    ForEach(model.configuration.popupModules) {module in moduleCard(module)}
                                }.padding(1)
                            }.frame(height:model.configuration.popupModules.count > 4 ? 290 : 140)
                        }
                        if model.configuration.popupModules.contains(.network) {NetworkTotalsView(model:model)}
                        ProcessPane(model:model)
                    }
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            HStack(spacing:6) {
                Circle().fill(model.snapshot.diagnostics?.nettopEnabled == false ? Color.secondary : (model.snapshot.networkHealthy ? Color.green : Color.orange)).frame(width:5,height:5)
                Text(model.snapshot.networkStatus).lineLimit(1).help(model.snapshot.networkStatus)
                Spacer();Text(L("\(Int(model.configuration.sampleInterval)) 秒刷新 · ")+model.snapshot.timestamp.formatted(Date.FormatStyle(date:.omitted,time:.standard).locale(L10n.locale))).monospacedDigit()
            }.font(.system(size:9)).foregroundStyle(.secondary)
        }.padding(18).frame(minWidth:920,minHeight:650).background(Color(nsColor:.windowBackgroundColor))
            .environment(\.locale,L10n.locale)
    }
    @ViewBuilder private func moduleCard(_ module:PopupModule) -> some View {
        let s = model.snapshot
        switch module {
        case .cpu:MetricCard(title:"CPU",icon:"cpu",primary:s.cpu.map {String(format:"%.1f%%",$0)} ?? L("预热中"),secondary:L("\(ProcessInfo.processInfo.processorCount) 核心 · 运行 \(presentation(BarComponent(metric:.uptime),s).text)"),color:.teal,history:s.cpuHistory)
        case .memory:MetricCard(title:L("内存"),icon:"memorychip",primary:byteText(s.memory),secondary:L("\(presentation(BarComponent(metric:.memoryPressure),s).text) · 交换 \(byteText(s.swap))"),color:.purple,history:s.memoryHistory)
        case .network:MetricCard(title:L("网络 · ")+s.networkScope,icon:"network",primary:"↓ "+speedText(s.download),secondary:"↑ "+speedText(s.upload),color:.blue,history:s.netHistory,normalize:true)
        case .storage:MetricCard(title:L("存储 · 数据卷"),icon:"internaldrive",primary:byteText(s.storageFree)+L(" 可用"),secondary:L("已用 \(byteText(s.storageTotal-s.storageFree)) / \(byteText(s.storageTotal))"),color:.orange,progress:s.storageTotal>0 ? 1-s.storageFree/s.storageTotal : 0)
        case .hardware:MetricCard(title:L("硬件"),icon:"thermometer.medium",primary:presentation(BarComponent(metric:.cpuTemperature,precision:1),s).text,secondary:L("GPU \(presentation(BarComponent(metric:.gpu),s).text) · 风扇 \(presentation(BarComponent(metric:.fan),s).text)"),color:.red,history:s.metricHistory["cpuTemperature"] ?? [])
        case .battery:MetricCard(title:L("电池"),icon:"battery.100percent",primary:presentation(BarComponent(metric:.battery),s).text,secondary:L("健康 \(presentation(BarComponent(metric:.batteryHealth),s).text)"),color:.green,progress:s.battery)
        default:
            if let metric = module.detailMetric {
                let precision = [.gpu,.cpuTemperature,.gpuTemperature,.memoryPercent,.swap,.diskUsed,.diskFree,.upload,.download,.todayTraffic,.sessionTraffic].contains(metric) ? 1 : 0
                let value = presentation(BarComponent(metric:metric,precision:precision),s)
                let color:Color = switch metric {
                case .memoryPercent,.memoryPressure,.swap: .purple
                case .diskUsed,.diskFree: .orange
                case .upload,.download,.networkActivity,.vpn,.todayTraffic,.sessionTraffic: .blue
                case .batteryHealth,.bluetooth: .green
                case .cpuTemperature,.gpuTemperature,.fan: .red
                default: .teal
                }
                MetricCard(title:metric.title,icon:metric.icon,primary:value.text,
                           secondary:value.detail == metric.title ? "" : value.detail,color:color,
                           history:value.series,normalize:[.upload,.download,.networkActivity].contains(metric),
                           progress:value.series.isEmpty && ![.upload,.download,.networkActivity,.swap].contains(metric) ? value.fraction : nil)
            }
        }
    }
}
struct ProcessPane: View {
    @ObservedObject var model: MonitorModel

    var body: some View {
        let list = model.processList
        let selection = list.row(for: model.processSelection)
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text(L("进程")).font(.system(size: 14, weight: .semibold))
                Text(countText(list)).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Picker(L("进程显示方式"), selection: $model.processListMode) {
                    Text(L("按应用")).tag(ProcessListMode.applications)
                    Text(L("所有进程")).tag(ProcessListMode.processes)
                }.labelsHidden().pickerStyle(.segmented).fixedSize().accessibilityLabel(L("进程显示方式"))
                TextField(L("搜索应用、名称、PID 或路径"), text: $model.search)
                    .textFieldStyle(.roundedBorder).frame(width: 225).accessibilityLabel(L("搜索进程"))
            }
            ProcessTable(model: model, list: list)
                .frame(minHeight: 160, maxHeight: .infinity)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08)))
                .overlay {
                    if list.rows.isEmpty {
                        Text(model.isSearchingProcesses ? L("没有匹配的进程") : L("等待第一批进程样本"))
                            .font(.callout).foregroundStyle(.secondary).allowsHitTesting(false)
                    }
                }
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    switch selection {
                    case .process(let member, _):
                        let process = model.snapshot.rows[member.index]
                        Text("\(member.name) · PID \(member.pid) · \(process.state)")
                            .font(.system(size: 11, weight: .medium)).lineLimit(1)
                        pathText(member.path.isEmpty ? L("路径不可访问") : member.path)
                    case .application(let app):
                        Text("\(app.name) · \(app.subtitle)")
                            .font(.system(size: 11, weight: .medium)).lineLimit(1)
                        Text(L("展开应用，选择单个进程进行操作。"))
                            .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                    case nil:
                        Text(L("选择进程查看详情或结束进程")).font(.system(size: 11)).foregroundStyle(.secondary)
                        Text(L("— 预热 / 不可访问；单核 CPU 100%；磁盘为存储 I/O"))
                            .font(.system(size: 10)).foregroundStyle(.tertiary)
                    }
                }
                Spacer()
                Button(L("详情…")) {model.showProcessDetails()}.disabled(selection == nil)
                Button(L("结束…")) {model.terminate(force: false)}.disabled(model.selected?.canTerminate != true)
                Button(L("强制结束…")) {model.terminate(force: true)}.disabled(model.selected?.canTerminate != true)
            }
        }
        .onChange(of: model.search) {_ in model.validateProcessSelection()}
        .onChange(of: model.processListMode) {_ in model.validateProcessSelection()}
    }

    private func countText(_ list: ProcessList) -> String {
        let processCount = model.isSearchingProcesses ? L("\(list.matchingProcesses) / \(list.allProcesses) 个进程") : L("\(list.allProcesses) 个进程")
        if model.processListMode == .applications {
            return L("\(list.applications) 个应用") + " · " + processCount
        }
        return processCount
    }

    private func pathText(_ path: String) -> some View {
        Text(path).font(.system(size: 10)).foregroundStyle(.secondary)
            .lineLimit(1).truncationMode(.middle).help(path)
    }
}
struct NetworkTotalsView:View {
    @ObservedObject var model:MonitorModel
    var body:some View {
        HStack(spacing:14) {
            Text(L("今日 ↑\(byteText(model.snapshot.todayOut)) ↓\(byteText(model.snapshot.todayIn))"))
            Text(L("本次 ↑\(byteText(model.snapshot.sessionOut)) ↓\(byteText(model.snapshot.sessionIn))"))
            Spacer();Label(model.snapshot.vpnActive ? L("检测到隧道") : L("无活动隧道"),systemImage:"lock.shield").help(L("根据 utun/ipsec/ppp 活动接口推断，可能属于 VPN 或私密中继，不证明 VPN 服务已连接。"))
            Menu(L("重置")) {Button(L("重置本次会话")) {model.resetNetwork?(false,true)};Button(L("重置今日统计")) {model.resetNetwork?(true,false)}}.menuStyle(.borderlessButton).frame(minWidth:64)
        }.font(.system(size:10)).foregroundStyle(.secondary).help(L("仅统计 PulseBar 运行期间所选接口的流量，不回溯启动前流量。"))
    }
}
struct HardwareView:View {
    @ObservedObject var model:MonitorModel
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                NetworkTotalsView(model:model)
                GroupBox(L("逻辑核心 · 单核 100%")) {
                    if model.snapshot.advanced.perCoreCPU.isEmpty {Text(L("逐核心采样预热或不可用")).foregroundStyle(.secondary)}else {
                        LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:6)) {
                            ForEach(Array(model.snapshot.advanced.perCoreCPU.enumerated()),id:\.offset) {i,value in VStack {Text(L("核心 \(i+1)")).font(.system(size:10));ProgressView(value:value/100).tint(.teal);Text(String(format:"%.1f%%",value)).font(.system(size:11,design:.monospaced))}.padding(5)}
                        }
                    }
                }
                ForEach(Array(Set(model.snapshot.advanced.readings.map {$0.group})).sorted(),id:\.self) {group in
                    GroupBox(model.snapshot.advanced.readings.first(where:{$0.group == group})?.localizedGroup ?? group) {
                        VStack(spacing:7) {
                            ForEach(model.snapshot.advanced.readings.filter {$0.group == group}) {reading in
                                HStack(alignment:.top) {Text(reading.title).frame(width:170,alignment:.leading);Text(reading.value.map {String(format:"%.1f %@",$0,reading.unit)} ?? "—").monospacedDigit().frame(width:110,alignment:.trailing);Text(reading.detail).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)}.font(.system(size:11))
                            }
                        }.padding(5)
                    }
                }
                GroupBox(L("网络接口（统计范围在配置页选择）")) {
                    VStack(spacing:7) {ForEach(model.snapshot.advanced.interfaces) {i in HStack {Text(i.name).frame(width:60,alignment:.leading);Text(i.isActive ? L("活动") : L("未启用")).foregroundStyle(i.isActive ? .green : .secondary);Text(i.address.isEmpty ? L("无地址") : i.address).foregroundStyle(.secondary);Spacer();Text("↓ \(byteText(Double(i.receivedBytes))) · ↑ \(byteText(Double(i.sentBytes)))").monospacedDigit()}.font(.system(size:11))}}.padding(5)
                }
                GroupBox(L("已挂载卷")) {
                    VStack(spacing:7) {ForEach(model.snapshot.advanced.volumes) {v in HStack {Image(systemName:v.isRemovable ? "externaldrive" : "internaldrive");Text(v.localizedName).frame(width:130,alignment:.leading);Text(v.path).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle);Spacer();Text(L("\(byteText(v.availableBytes)) 可用 / \(byteText(v.totalBytes))"))}.font(.system(size:11))}}.padding(5)
                }
            }.padding(2)
        }
    }
}
struct HistoryView: View {
    @ObservedObject var model: MonitorModel
    @State private var points: [HistoryPoint] = []
    @State private var series = HistoryChartSeries()
    @State private var selection: Range<Double>?

    var metrics:[(String,String)] { [("cpu_percent","CPU %"),("memory_percent",L("内存 %")),("memory_bytes",L("内存 B")),("swap_bytes",L("交换 B")),("upload_bps",L("上传 B/s")),("download_bps",L("下载 B/s")),("gpu_percent","GPU %"),("cpu_temperature_c","CPU ℃"),("gpu_temperature_c","GPU ℃"),("fan_rpm",L("风扇 RPM")),("disk_used_percent",L("磁盘已用 %")),("memory_pressure_level",L("内存压力分类")),("battery_percent",L("电池 %")),("battery_health_percent",L("电池健康 %"))] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker(L("指标"), selection: $model.historyMetric) {
                    ForEach(metrics, id: \.0) { Text($0.1).tag($0.0) }
                }.frame(width: 190)
                Picker(L("范围"), selection: $model.historyHours) {
                    Text(L("1 小时")).tag(1.0)
                    Text(L("24 小时")).tag(24.0)
                    Text(L("7 天")).tag(168.0)
                    Text(L("30 天")).tag(720.0)
                }.frame(width: 170)
                Spacer()
                Button(L("异常事件")) { model.section = "events" }
                Button(L("导出 CSV…")) { model.exportHistory() }
            }
            HStack {
                Text(L("本机分钟记录 · 保留 \(model.configuration.historyDays) 天 · \(series.readings.count) 个有效分钟"))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if selection != nil {
                    Button(L("恢复完整范围")) {
                        selection = nil
                        rebuildSeries()
                    }
                }
            }
            HistoryChart(series: series, key: model.historyMetric, style: model.configuration.graphStyle,
                         color: Color(nsColor: NSColor(hex: model.configuration.graphColor) ?? .systemTeal)) { range in
                selection = range
                rebuildSeries()
            }.frame(minHeight: 240, maxHeight: .infinity)
            HStack {
                Text(series.domain.map { chartTime($0.lowerBound) } ?? L("尚无历史"))
                Spacer()
                Text(series.domain.map { chartTime($0.upperBound - 60) } ?? "")
            }.font(.caption).foregroundStyle(.secondary)
            Text(model.historyMetric == "memory_pressure_level"
                 ? L("内存压力按分钟保留最高分类：1 正常、2 警告、4 严重。")
                 : L("图表显示分钟均值和采样峰值。CSV 导出所选预设范围内的原始分钟记录。"))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text(model.notice).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L("清除本机历史…")) { model.clearHistory() }
            }
        }
        .onAppear(perform: refresh)
        .onChange(of: floor(model.snapshot.timestamp.timeIntervalSince1970 / 60)) { _ in refresh() }
        .onChange(of: model.historyHours) { _ in selection = nil; refresh() }
        .onChange(of: model.historyMetric) { _ in rebuildSeries() }
        .onChange(of: model.notice) { _ in refresh() }
    }

    private func refresh() {
        points = HistoryStore.shared.points(hours: model.historyHours)
        if let selection, points.first?.minute ?? .infinity >= selection.upperBound {
            self.selection = nil
        }
        rebuildSeries()
    }

    private func rebuildSeries() {
        series = HistoryChartSeries(points: points, key: model.historyMetric, selection: selection)
    }
}
struct FloatingMonitor:View {
    @ObservedObject var model:MonitorModel
    var body:some View {
        VStack(spacing:12) {
            HStack {Text("PulseBar").font(.headline);Spacer();Text(L("悬浮监测")).font(.caption).foregroundStyle(.secondary)}
            LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:10) {
                ForEach([Metric.cpu,.memory,.gpu,.cpuTemperature,.upload,.download]) {metric in let p = presentation(BarComponent(metric:metric,precision:1),model.snapshot);VStack(alignment:.leading,spacing:3) {Text(metric.title).font(.system(size:10)).foregroundStyle(.secondary);Text(p.text).font(.system(size:15,weight:.semibold,design:.rounded)).monospacedDigit()}.frame(maxWidth:.infinity,alignment:.leading)}
            }
        }.padding(15).frame(minWidth:290,minHeight:160).background(.regularMaterial).environment(\.locale,L10n.locale)
    }
}
