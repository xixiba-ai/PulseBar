import SwiftUI
import AppKit
import ServiceManagement

struct SettingsView:View {
    @State private var tab = 0
    @ObservedObject var model:MonitorModel
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Label(L("配置"),systemImage:"slider.horizontal.3").font(.title2.bold())
                Spacer()
                Picker(L("皮肤"),selection:Binding(get:{model.appAppearance},set:{model.setAppAppearance($0)})) {
                    ForEach(AppAppearance.allCases) {appearance in Text(appearance.title).tag(appearance)}
                }.id(L10n.resolvedLanguage).frame(width:190)
                Picker(L("语言"),selection:Binding(get:{model.appLanguage},set:{model.setAppLanguage($0)})) {
                    ForEach(AppLanguage.allCases) { language in Text(language.displayName).tag(language) }
                }.frame(width:300)
            }
            Picker(L("配置"),selection:$tab) {
                Text(L("状态栏自由配置")).tag(0)
                Text(L("概览")).tag(1)
                Text(L("采样与告警")).tag(2)
                Text(L("同步与更新")).tag(3)
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
            switch tab {
            case 0: page { menuSettings }
            case 1: page { moduleSettings }
            case 2:
                page {
                    generalSettings
                    networkSettings
                    AnomalySettingsView(model:model)
                }
            default:
                page {
                    storageSettings
                    GroupBox(L("软件更新")) {
                        VStack(alignment:.leading,spacing:12) {
                            UpdateControls(updates:model.updates,dialogs:model.dialogs,settings:true)
                        }.padding(10)
                    }
                    HStack {
                        Text(model.notice).font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button(L("导入配置…")) {model.importSettings()}
                        Button(L("导出配置…")) {model.exportSettings()}
                    }
                }
            }
        }
    }

    private var presets: [(String,String)] {
        [("默认",L("默认")),("紧凑",L("紧凑")),("图形",L("图形")),("硬件",L("硬件")),
         ("网络",L("网络")),("开发",L("开发")),("移动办公",L("移动办公"))]
    }

    private func page<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) { content() }
                .frame(maxWidth:.infinity,alignment:.leading)
                .padding(14)
        }
    }

    @ViewBuilder private var menuSettings: some View {
        HStack {
            Toggle(L("黑白"),isOn:Binding(get:{model.configuration.monochrome ?? true},set:{model.configuration.monochrome = $0})).toggleStyle(.switch).controlSize(.small)
            Menu(L("应用预设")) {
                ForEach(presets, id: \.0) { name, title in
                    Button(title) {
                        let preset = AppConfiguration.preset(name)
                        var next = model.configuration
                        next.components = preset.components
                        next.combinedItems = preset.combinedItems
                        next.layout = nil
                        model.configuration = next
                        model.selectedComponentID = nil
                    }
                }
            }
            Toggle(L("合并状态项"),isOn:$model.configuration.combinedItems).toggleStyle(.switch).controlSize(.small)
        }
        MenuBarLayoutControls(model:model)
        GroupBox(L("实时预览 · 与系统状态栏使用同一渲染器")) {
            ScrollView(.horizontal) {
                Image(nsImage:StatusRenderer.image(components:model.configuration.displayComponents,snapshot:model.snapshot,monochrome:model.configuration.monochrome ?? true)).foregroundStyle(.primary).padding(.horizontal,6).padding(.vertical,7)
            }.frame(height:44).background(Color.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:6))
            Text(model.configuration.combinedItems ? L("组件按下方顺序合并显示。修改立即生效并自动保存。") : L("每个组件独立显示；可在系统状态栏按住 ⌘ 拖动调整位置，macOS 保存位置。")).font(.system(size:10)).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
        }
        ComponentSettingsPanel(model:model,selection:model.componentSelection)
    }
    private var generalSettings:some View {
        GroupBox(L("采样与历史图表")) {
            LazyVGrid(columns:[GridItem(.flexible(),alignment:.leading),GridItem(.flexible(),alignment:.leading)],alignment:.leading,spacing:12) {
                Toggle(L("关闭面板时降低进程采样频率"),isOn:Binding(
                    get:{model.configuration.smartSampling ?? true},set:{model.configuration.smartSampling = $0}))
                Toggle(L("电池供电时节能"),isOn:Binding(
                    get:{model.configuration.batterySaving ?? true},set:{model.configuration.batterySaving = $0}))
                Picker(L("刷新"),selection:$model.configuration.sampleInterval) {Text(L("1 秒")).tag(1.0);Text(L("2 秒")).tag(2.0);Text(L("5 秒")).tag(5.0);Text(L("10 秒")).tag(10.0)}.frame(maxWidth:.infinity)
                Picker(L("历史保留"),selection:$model.configuration.historyDays) {Text(L("24 小时")).tag(1);Text(L("7 天")).tag(7);Text(L("30 天")).tag(30)}.frame(maxWidth:.infinity)
                Picker(L("图表"),selection:$model.configuration.graphStyle) {Text(L("折线")).tag("line");Text(L("面积")).tag("area");Text(L("柱形")).tag("bars")}.frame(maxWidth:.infinity)
                ColorPicker(L("图表颜色"),selection:Binding(get:{Color(nsColor:NSColor(hex:model.configuration.graphColor) ?? .systemTeal)},set:{model.configuration.graphColor = NSColor($0).hexString}),supportsOpacity:false)
            }.padding(8)
        }
    }
    private var moduleSettings:some View {
        GroupBox(L("概览卡片 · 显示与顺序")) {
            VStack(alignment:.leading,spacing:6) {
                ForEach(model.configuration.popupModules+PopupModule.summaries.filter {!model.configuration.popupModules.contains($0)}) {module in
                    HStack {
                        Toggle(module.title,isOn:Binding(get:{model.configuration.popupModules.contains(module)},set:{enabled in if enabled {model.configuration.popupModules.append(module)}else {model.configuration.popupModules.removeAll {$0 == module}}})).toggleStyle(.checkbox)
                        Spacer()
                        if let i = model.configuration.popupModules.firstIndex(of:module) {
                            Button {model.configuration.popupModules.swapAt(i,i-1)} label:{Image(systemName:"chevron.up")}.disabled(i == 0)
                            Button {model.configuration.popupModules.swapAt(i,i+1)} label:{Image(systemName:"chevron.down")}.disabled(i == model.configuration.popupModules.count-1)
                        }
                    }.font(.system(size:11))
                }
                Menu(L("添加指标卡片")) {
                    ForEach(PopupModule.allCases.filter {$0.detailMetric != nil && !model.configuration.popupModules.contains($0)}) {module in
                        Button(module.title) {model.configuration.popupModules.append(module)}
                    }
                }.disabled(PopupModule.allCases.allSatisfy {model.configuration.popupModules.contains($0)})
            }.padding(8)
        }
    }
    private var networkSettings:some View {
        GroupBox(L("系统网络统计接口")) {
            VStack(alignment:.leading,spacing:8) {
                Toggle(L("自动：活动 en* 物理接口（避免 VPN 重复累加）"),isOn:Binding(get:{model.configuration.networkInterfaces.isEmpty},set:{if $0 {model.configuration.networkInterfaces = []}})).toggleStyle(.checkbox)
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),alignment:.leading),count:4),alignment:.leading) {
                    ForEach(model.snapshot.advanced.interfaces) {interface in Toggle(interface.name+(interface.isActive ? L(" · 活动") : ""),isOn:Binding(get:{model.configuration.networkInterfaces.contains(interface.id)},set:{selected in if selected {model.configuration.networkInterfaces.append(interface.id)}else {model.configuration.networkInterfaces.removeAll {$0 == interface.id}}})).toggleStyle(.checkbox).font(.system(size:10)).help(interface.address)}
                }
                Text(L("手动选择多个接口可能重复统计同一流量。范围变化或接口上下线后先重新建立基线；今日累计不回溯启动前流量。隧道检测不等同于 VPN 服务连接认证。")).font(.system(size:10)).foregroundStyle(.secondary)
            }.padding(8)
        }
    }
    private var storageSettings:some View {
        GroupBox(L("启动与配置文件夹同步")) {
            VStack(alignment:.leading,spacing:10) {
                HStack {Toggle(L("登录时启动"),isOn:Binding(get:{model.configuration.launchAtLogin},set:{model.setLoginEnabled($0)})).toggleStyle(.switch).controlSize(.small);Text(model.loginStatus).font(.system(size:10)).foregroundStyle(.secondary);Spacer();if model.loginNeedsApproval {Button(L("打开系统设置")) {SMAppService.openSystemSettingsLoginItems()}}}
                HStack {Text(model.syncStatus).font(.system(size:11)).foregroundStyle(.secondary);Spacer();Button(L("选择同步文件夹…")) {model.chooseSyncFolder()};Button(L("停止同步")) {model.syncEngine.stop();model.refreshLocalizedMessages()}.disabled(model.syncEngine.folderURL == nil)}
                if let url = model.syncEngine.folderURL {Text(url.path).font(.system(size:10)).foregroundStyle(.secondary).textSelection(.enabled)}
                Text(L("两台 Mac 需选择同一 iCloud Drive 或其他同步文件夹。启用时采用文件夹已有的最新配置，仅同步设置，不包含历史和进程数据。云端上传由 iCloud / 所选同步服务负责；此处状态仅反映本地配置文件读写。")).font(.system(size:10)).foregroundStyle(.secondary)
            }.padding(8)
        }
    }
}
/// Only this panel observes editor selection; the status preview and other model
/// consumers do not need to redraw when the user changes the component to edit.
struct ComponentSettingsPanel:View {
    @ObservedObject var model:MonitorModel
    @ObservedObject var selection:ComponentSelection
    private var componentBinding:Binding<BarComponent>? {
        guard let id = model.selectedComponentID ?? model.configuration.components.first?.id,model.configuration.components.contains(where:{$0.id == id}) else {return nil}
        return Binding(get:{model.configuration.components.first {$0.id == id} ?? BarComponent()},set:{value in if let index = model.configuration.components.firstIndex(where:{$0.id == id}) {model.configuration.components[index] = value}})
    }
    var body:some View {
        HStack(alignment:.top,spacing:14) {
            componentList.frame(width:300)
            if let binding = componentBinding {ComponentEditor(component:binding,model:model)}else {Text(L("添加组件后开始配置")).foregroundStyle(.secondary).frame(maxWidth:.infinity,minHeight:250)}
        }
    }
    private var componentList:some View {
        GroupBox(L("组件与顺序（最多 16 个）")) {
            VStack(spacing:6) {
                ForEach(model.configuration.components) {component in
                    ComponentSelectionRow(component:component,
                        selected:(model.selectedComponentID ?? model.configuration.components.first?.id) == component.id,
                        enabled:Binding(get:{model.configuration.components.first {$0.id == component.id}?.enabled ?? false},set:{value in if let i = model.configuration.components.firstIndex(where:{$0.id == component.id}) {model.configuration.components[i].enabled = value}}),
                        canMoveUp:model.configuration.components.first?.id != component.id,
                        canMoveDown:model.configuration.components.last?.id != component.id,
                        select:{model.selectedComponentID = component.id},move:{move(component.id,$0)})
                }
                HStack {
                    Menu(L("添加组件")) {ForEach(Metric.allCases) {metric in Button(metric.title) {var c = BarComponent(metric:metric);if [.network].contains(metric) {c.style = .twoLine};model.configuration.components.append(c);model.selectedComponentID = c.id}}}.disabled(model.configuration.components.count >= 16)
                    Spacer();Button(L("删除")) {if let id = model.selectedComponentID ?? model.configuration.components.first?.id {model.configuration.components.removeAll {$0.id == id};model.selectedComponentID = nil}}.disabled(componentBinding == nil)
                }.padding(.top,5)
            }.padding(5)
        }
    }
    private func move(_ id:String,_ step:Int) {
        guard let i = model.configuration.components.firstIndex(where:{$0.id == id}),model.configuration.components.indices.contains(i+step) else {return};model.configuration.components.swapAt(i,i+step)
    }
}

struct ComponentSelectionRow:View {
    let component:BarComponent
    let selected:Bool
    @Binding var enabled:Bool
    let canMoveUp:Bool
    let canMoveDown:Bool
    let select:()->Void
    let move:(Int)->Void
    var body:some View {
        HStack(spacing:6) {
            Toggle("",isOn:$enabled).labelsHidden().toggleStyle(.checkbox)
            Button(action:select) {
                HStack {Image(systemName:component.metric.icon).frame(width:17);Text(component.metric.title).font(.system(size:11));Spacer()}
                    .frame(maxWidth:.infinity).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button {move(-1)} label:{Image(systemName:"chevron.up")}.buttonStyle(.borderless).disabled(!canMoveUp)
            Button {move(1)} label:{Image(systemName:"chevron.down")}.buttonStyle(.borderless).disabled(!canMoveDown)
        }.padding(7).background {
            // Cover padding and gaps without a gesture above the row controls.
            Button(action:select) {
                RoundedRectangle(cornerRadius:6).fill(selected ? Color.teal.opacity(0.12) : Color.clear).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHidden(true)
        }
    }
}

struct ComponentEditor:View {
    @Binding var component:BarComponent
    @ObservedObject var model:MonitorModel
    private var styles:[ComponentStyle] { [.label,.vpn,.uptime,.memoryPressure,.todayTraffic,.sessionTraffic].contains(component.metric) ? [.text,.iconValue,.twoLine] : ComponentStyle.allCases }
    var body:some View {
        GroupBox(L("组件外观")) {
            VStack(alignment:.leading,spacing:12) {
                Picker(L("指标"),selection:$component.metric) {ForEach(Metric.allCases) {Text($0.title).tag($0)}}
                Picker(L("样式"),selection:$component.style) {ForEach(styles) {Text($0.title).tag($0)}}
                HStack {Stepper(L("宽度 \(Int(component.width)) pt"),value:$component.width,in:28...240,step:4);Spacer();Stepper(L("字号 \(Int(component.fontSize))"),value:$component.fontSize,in:8...16,step:1)}
                Toggle(L("显示标签"),isOn:$component.showLabel)
                TextField(component.metric == .label ? L("要显示的文字") : L("自定义标签（可留空）"),text:$component.customLabel).textFieldStyle(.roundedBorder)
                HStack {ColorPicker(L("颜色"),selection:Binding(get:{Color(nsColor:NSColor(hex:component.colorHex) ?? .systemTeal)},set:{component.colorHex = NSColor($0).hexString}),supportsOpacity:false);Spacer();Toggle(L("按阈值变色"),isOn:$component.automaticColor)}.disabled(model.configuration.monochrome ?? true)
                if model.configuration.monochrome ?? true {Text(L("黑白模式随系统明暗切换，关闭后可自定义颜色。")).font(.system(size:10)).foregroundStyle(.secondary)}
                if component.automaticColor {
                    HStack {
                        ColorPicker(L("警告颜色"),selection:Binding(
                            get:{ Color(nsColor:component.warningColor.flatMap(NSColor.init(hex:)) ?? .systemOrange) },
                            set:{ component.warningColor = NSColor($0).hexString }),supportsOpacity:false)
                        ColorPicker(L("严重颜色"),selection:Binding(
                            get:{ Color(nsColor:component.criticalColor.flatMap(NSColor.init(hex:)) ?? .systemRed) },
                            set:{ component.criticalColor = NSColor($0).hexString }),supportsOpacity:false)
                    }.disabled(model.configuration.monochrome ?? true)
                    HStack {Text(L("警告"));TextField("70",value:$component.warning,format:.number).textFieldStyle(.roundedBorder).frame(width:60);Text(L("严重"));TextField("90",value:$component.critical,format:.number).textFieldStyle(.roundedBorder).frame(width:60)}
                    Toggle(L("低于阈值报警"),isOn:$component.reverseThreshold)
                    Text(L("使用率阈值为 %，温度为 ℃；网络按下方图表满量程的百分比。内存压力使用内核正常 / 警告 / 严重分类。")).font(.system(size:10)).foregroundStyle(.secondary)
                }
                Stepper(L("小数 \(component.precision) 位"),value:$component.precision,in:0...3)
                Picker(L("字节单位"),selection:$component.unit) {ForEach(UnitChoice.allCases) {Text($0.title).tag($0)}}
                if [.diskUsed,.diskFree].contains(component.metric) {
                    Picker(L("卷"),selection:$component.volumePath) {
                        Text(L("系统数据卷")).tag("/System/Volumes/Data")
                        ForEach(model.snapshot.advanced.volumes.filter {$0.path != "/System/Volumes/Data"}) {v in Text(v.localizedName+" · "+v.path).tag(v.path)}
                        if component.volumePath != "/System/Volumes/Data" && !model.snapshot.advanced.volumes.contains(where:{$0.path == component.volumePath}) {Text(L("未挂载 · ")+component.volumePath).tag(component.volumePath)}
                    }
                }
                if component.metric == .bluetooth {
                    Picker(L("设备 / 耳机部件"),selection:$component.sensorID) {
                        Text(L("自动首个可用设备")).tag("")
                        ForEach(model.snapshot.advanced.readings.filter {$0.group == "蓝牙"}) {reading in Text(reading.title).tag(reading.id)}
                        if !component.sensorID.isEmpty && !model.snapshot.advanced.readings.contains(where:{$0.id == component.sensorID}) {Text(L("未连接 · ")+component.sensorID).tag(component.sensorID)}
                    }
                }
                if [.network,.networkActivity,.upload,.download].contains(component.metric) {HStack {Text(L("图表满量程 B/s"));TextField("10485760",value:$component.graphScale,format:.number).textFieldStyle(.roundedBorder)}}
                Divider();let value = presentation(component,model.snapshot)
                Text(L("当前：")+value.text+(value.second.isEmpty ? "" : " · "+value.second)).font(.system(size:12,weight:.medium)).monospacedDigit()
                Text(value.detail).font(.system(size:10)).foregroundStyle(.secondary)
                Text(L("柱形显示每核心或当前量；折线保留最近 60 个有效样本。字节单位只应用于内存、存储、流量和速率。")).font(.system(size:10)).foregroundStyle(.secondary)
            }.font(.system(size:11)).padding(8)
        }.onChange(of:component.metric) {_ in if !styles.contains(component.style) {component.style = .iconValue}}
    }
}

private struct MenuBarLayoutControls: View {
    @ObservedObject var model: MonitorModel
    var body: some View {
        HStack(spacing: 12) {
            Picker(L("菜单栏布局"), selection: Binding(
                get: { model.configuration.layout ?? .custom },
                set: { model.configuration.layout = $0 }
            )) {
                Text(L("按组件")).tag(MenuBarLayout.custom)
                Text(L("紧凑")).tag(MenuBarLayout.compact)
                Text(L("固定总宽")).tag(MenuBarLayout.fixed)
            }.pickerStyle(.segmented).frame(width: 366)
            if model.configuration.layout == .fixed {
                let minimum = model.configuration.minimumBarWidth
                let width = Binding<Double>(
                    get: { max(minimum, model.configuration.fixedBarWidth ?? 180) },
                    set: { model.configuration.fixedBarWidth = $0 }
                )
                Slider(value: width, in: minimum...960, step: 1)
                    .accessibilityLabel(L("组件总宽度"))
                Text("\(Int(width.wrappedValue)) pt").monospacedDigit().frame(width: 64)
            }
        }
    }
}
