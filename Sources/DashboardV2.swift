import SwiftUI
import AppKit

struct Dashboard:View {
    @ObservedObject var model:MonitorModel
    var body:some View {
        VStack(spacing:12) {
            HStack {
                Image(systemName:"waveform.path.ecg").font(.system(size:22,weight:.medium)).foregroundStyle(.teal)
                Text("PulseBar").font(.system(size:19,weight:.semibold))
                Text(L("你的 Mac，按你的方式呈现")).font(.system(size:10)).foregroundStyle(.secondary)
                Spacer()
                Button {model.help()} label:{Image(systemName:"questionmark.circle")}.buttonStyle(.plain).help(L("指标说明"))
                Menu {
                    Button(L("打开独立窗口")) {model.openWindow?()}
                    Button(L("悬浮监测面板")) {model.openFloating?()}
                    Button(L("配置状态栏")) {model.section = "settings"}
                    Divider();Button(L("关于 PulseBar")) {model.about()}
                    Divider();Button(L("退出 PulseBar")) {NSApp.terminate(nil)}
                } label:{Image(systemName:"ellipsis.circle")}.menuStyle(.borderlessButton).frame(width:20).accessibilityLabel(L("更多操作")).help(L("更多操作"))
            }
            Picker(L("面板"),selection:$model.section) {
                Text(L("概览")).tag("overview");Text(L("进程")).tag("processes");Text(L("历史")).tag("history");Text(L("硬件 / 网络")).tag("hardware");Text(L("配置")).tag("settings")
            }.pickerStyle(.segmented).accessibilityLabel(L("面板页面"))
            Group {
                switch model.section {
                case "settings":SettingsView(model:model)
                case "history":HistoryView(model:model)
                case "hardware":HardwareView(model:model)
                case "processes":ProcessPane(model:model)
                default:
                    VStack(spacing:10) {
                        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:10),count:4),spacing:10) {
                            ForEach(model.configuration.popupModules) {module in moduleCard(module)}
                        }
                        if model.configuration.popupModules.contains(.network) {NetworkTotalsView(model:model)}
                        ProcessPane(model:model)
                    }
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            HStack(spacing:6) {
                Circle().fill(model.snapshot.networkHealthy ? Color.green : Color.orange).frame(width:5,height:5)
                Text(model.snapshot.networkStatus).lineLimit(1).help(model.snapshot.networkStatus)
                Spacer();Text(L("\(Int(model.configuration.sampleInterval)) 秒刷新 · ")+model.snapshot.timestamp.formatted(Date.FormatStyle(date:.omitted,time:.standard).locale(L10n.locale))).monospacedDigit()
            }.font(.system(size:9)).foregroundStyle(.secondary)
        }.padding(18).frame(minWidth:920,minHeight:650).background(Color(nsColor:.windowBackgroundColor))
            .environment(\.locale,L10n.locale)
            .onChange(of:model.search) {_ in if let pid = model.selectedPID,!model.rows.contains(where:{$0.id == pid}) {model.selectedPID = nil}}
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
        }
    }
}
struct ProcessPane:View {
    @ObservedObject var model:MonitorModel
    var body:some View {
        VStack(spacing:10) {
            HStack {Text(L("进程")).font(.system(size:14,weight:.semibold));Text("\(model.rows.count) / \(model.snapshot.rows.count)").font(.system(size:11)).foregroundStyle(.secondary);Spacer();TextField(L("搜索名称、PID 或路径"),text:$model.search).textFieldStyle(.roundedBorder).frame(width:260).accessibilityLabel(L("搜索进程"))}
            ProcessTable(model:model).frame(minHeight:160,maxHeight:.infinity).background(Color(nsColor:.controlBackgroundColor).opacity(0.6),in:RoundedRectangle(cornerRadius:8)).overlay(RoundedRectangle(cornerRadius:8).stroke(Color.primary.opacity(0.08)))
            HStack {
                VStack(alignment:.leading,spacing:3) {
                    if let p = model.selected {Text("\(p.displayName) · PID \(p.id) · \(p.state)").font(.system(size:11,weight:.medium)).lineLimit(1);Text(p.path.isEmpty ? L("路径不可访问") : p.path).font(.system(size:10)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(p.path)}
                    else {Text(L("选择进程查看详情或结束进程")).font(.system(size:11)).foregroundStyle(.secondary);Text(L("— 预热 / 不可访问；单核 CPU 100%；磁盘为存储 I/O")).font(.system(size:10)).foregroundStyle(.tertiary)}
                }
                Spacer();Button(L("结束…")) {model.terminate(force:false)}.disabled(model.selected?.canTerminate != true);Button(L("强制结束…")) {model.terminate(force:true)}.disabled(model.selected?.canTerminate != true)
            }
        }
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
struct HistoryView:View {
    @ObservedObject var model:MonitorModel
    var metrics:[(String,String)] { [("cpu_percent","CPU %"),("memory_percent",L("内存 %")),("memory_bytes",L("内存 B")),("swap_bytes",L("交换 B")),("upload_bps",L("上传 B/s")),("download_bps",L("下载 B/s")),("gpu_percent","GPU %"),("cpu_temperature_c","CPU ℃"),("gpu_temperature_c","GPU ℃"),("fan_rpm",L("风扇 RPM")),("disk_used_percent",L("磁盘已用 %")),("memory_pressure_level",L("内存压力分类")),("battery_percent",L("电池 %")),("battery_health_percent",L("电池健康 %"))] }
    var body:some View {
        let points = model.historyPoints
        VStack(alignment:.leading,spacing:15) {
            HStack {
                Picker(L("指标"),selection:$model.historyMetric) {ForEach(metrics,id:\.0) {Text($0.1).tag($0.0)}}.frame(width:190)
                Picker(L("范围"),selection:$model.historyHours) {Text(L("1 小时")).tag(1.0);Text(L("24 小时")).tag(24.0);Text(L("7 天")).tag(168.0);Text(L("30 天")).tag(720.0)}.frame(width:170)
                Spacer();Button(L("导出 CSV…")) {model.exportHistory()}
            }
            Text(L("本机分钟级均值 · 保留 \(model.configuration.historyDays) 天 · \(points.count) 个图表点 · 不补造缺失数据")).font(.system(size:11)).foregroundStyle(.secondary)
            HistoryChart(points:points,key:model.historyMetric,style:model.configuration.graphStyle,color:Color(nsColor:NSColor(hex:model.configuration.graphColor) ?? .systemTeal)).frame(minHeight:240,maxHeight:.infinity)
            HStack {Text(points.first?.date.formatted(Date.FormatStyle(date:.abbreviated,time:.shortened).locale(L10n.locale)) ?? L("尚无历史"));Spacer();Text(points.last?.date.formatted(Date.FormatStyle(date:.abbreviated,time:.shortened).locale(L10n.locale)) ?? "")}.font(.system(size:10)).foregroundStyle(.secondary)
            Text(model.historyMetric == "memory_pressure_level" ? L("内核分类：1 正常、2 警告、4 严重；非百分比。") : L("只记录 PulseBar 运行时实际读取的指标。CSV 导出原始分钟数据，不采用图表降采样。启动不足所选时长时，只显示已有记录。")).font(.system(size:11)).foregroundStyle(.secondary)
            HStack {Text(model.notice).font(.system(size:11)).foregroundStyle(.secondary);Spacer();Button(L("清除本机历史…")) {model.clearHistory()}}
        }
    }
}
struct HistoryChart:View {
    let points:[HistoryPoint],key:String,style:String,color:Color
    var body:some View {
        let values = points.compactMap {$0.values[key]},maximum = max(1,values.max() ?? 1)
        VStack(alignment:.leading,spacing:8) {
            Text(L("峰值 \(maximum.formatted(.number.precision(.fractionLength(1)).locale(L10n.locale)))")).font(.system(size:11,design:.monospaced)).foregroundStyle(.secondary)
            GeometryReader {geo in
                ZStack {
                    ForEach(0..<5,id:\.self) {index in Path {p in let y = geo.size.height*CGFloat(index)/4;p.move(to:CGPoint(x:0,y:y));p.addLine(to:CGPoint(x:geo.size.width,y:y))}.stroke(Color.primary.opacity(0.07),lineWidth:1)}
                    if values.isEmpty {Text(L("所选指标尚无可读取的历史数据")).foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)}
                    else {
                        let first = points.first!.minute,last = max(first+60,points.last!.minute)
                        if style == "bars" {Path {p in for point in points {guard let v = point.values[key] else {continue};let x = CGFloat((point.minute-first)/(last-first))*geo.size.width, h = CGFloat(max(0,v)/maximum)*geo.size.height;p.addRect(CGRect(x:x,y:geo.size.height-h,width:max(1,geo.size.width/CGFloat(max(1,points.count))*0.65),height:h))}}.fill(color.opacity(0.8))}
                        else {
                            Path {p in var started = false;var previous = 0.0;for point in points {guard let v = point.values[key] else {started = false;continue};let position = CGPoint(x:CGFloat((point.minute-first)/(last-first))*geo.size.width,y:geo.size.height-CGFloat(max(0,v)/maximum)*geo.size.height);if !started || point.minute-previous > 300 {p.move(to:position);started = true}else {p.addLine(to:position)};previous = point.minute}}.stroke(color,lineWidth:2)
                            if style == "area" {Path {p in for point in points {guard let v = point.values[key] else {continue};let x = CGFloat((point.minute-first)/(last-first))*geo.size.width,h = CGFloat(max(0,v)/maximum)*geo.size.height;p.addRect(CGRect(x:x,y:geo.size.height-h,width:max(1,geo.size.width/CGFloat(max(1,points.count))),height:h))}}.fill(color.opacity(0.15))}
                        }
                    }
                }
            }
        }.padding(16).background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:12))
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
