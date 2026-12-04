import AppKit
import SwiftUI
import ServiceManagement
import UniformTypeIdentifiers

final class ComponentSelection:ObservableObject {
    @Published private(set) var id:String?
    func select(_ id:String?) {
        guard self.id != id else { return }
        self.id = id
    }
}

final class MonitorModel: ObservableObject {
    private(set) var snapshot = Snapshot()
    @Published private(set) var appLanguage:AppLanguage
    @Published private(set) var appAppearance:AppAppearance
    @Published var search = ""
    @Published var sortKey = "cpu"
    @Published var ascending = false
    @Published var selectedPID: Int32?
    @Published private var storedConfiguration:AppConfiguration
    var configuration:AppConfiguration {
        get { storedConfiguration }
        set {
            // Mutating an @Published property from its didSet writes through the
            // wrapper again and recursively invokes didSet, even for valid input.
            var validated = newValue
            validated.validate()
            guard validated != storedConfiguration else { return }
            storedConfiguration = validated
            ConfigurationStore.save(validated,defaults:configurationDefaults)
            syncEngine.publish(configuration:validated)
            onConfigurationChange?(validated)
        }
    }
    let componentSelection = ComponentSelection()
    var selectedComponentID:String? {
        get { componentSelection.id }
        set { componentSelection.select(newValue) }
    }
    @Published var section = "overview"
    @Published var historyHours = 24.0
    @Published var historyMetric = "cpu_percent"
    @Published private(set) var notice = L("设置自动保存")
    private var noticeMessage:LocalizedText = "设置自动保存"
    @Published var syncStatus = L("文件夹同步未启用")
    @Published var loginStatus = ""
    @Published private(set) var loginNeedsApproval = false
    private let configurationDefaults:UserDefaults
    let syncEngine:FolderSyncEngine
    let dialogs = DashboardDialogs()
    var onLanguageChange:(()->Void)?
    var onAppearanceChange:(()->Void)?
    var onConfigurationChange:((AppConfiguration)->Void)?
    var openWindow:(()->Void)?
    var openFloating:(()->Void)?
    var resetNetwork:((Bool,Bool)->Void)?
    init(defaults:UserDefaults = .standard) {
        configurationDefaults = defaults
        let language = AppLanguage(rawValue:defaults.string(forKey:L10n.preferenceKey) ?? "system") ?? .system
        _appLanguage = Published(initialValue:language)
        _appAppearance = Published(initialValue:AppAppearance(rawValue:defaults.string(forKey:AppAppearance.preferenceKey) ?? "system") ?? .system)
        L10n.setLanguage(language)
        _storedConfiguration = Published(initialValue:ConfigurationStore.load(defaults:defaults))
        syncEngine = FolderSyncEngine(defaults:defaults)
        notice = L(noticeMessage)
        syncStatus = L("文件夹同步未启用")
    }
    func setAppAppearance(_ appearance:AppAppearance) {
        guard appearance != appAppearance else {return}
        configurationDefaults.set(appearance.rawValue,forKey:AppAppearance.preferenceKey)
        appAppearance = appearance
        onAppearanceChange?()
    }
    func setAppLanguage(_ language:AppLanguage) {
        configurationDefaults.set(language.rawValue,forKey:L10n.preferenceKey)
        L10n.setLanguage(language)
        appLanguage = language
        refreshLocalizedMessages()
        onLanguageChange?()
    }
    func setNotice(_ message:LocalizedText) {
        noticeMessage = message
        notice = L(message)
    }
    func refreshLocalizedMessages() {
        notice = L(noticeMessage)
        if syncEngine.folderURL == nil { syncStatus = L("文件夹同步未启用") }
        refreshLoginStatus()
        syncEngine.refreshLocalizedStatus()
    }
    var historyPoints:[HistoryPoint] { HistoryStore.shared.points(hours:historyHours,limit:500) }
    func startSync() {
        syncEngine.onStatus = { [weak self] in self?.syncStatus = $0 }
        _ = syncEngine.restore { [weak self] c in self?.configuration = c }
        syncEngine.publish(configuration:configuration)
        refreshLoginStatus()
    }
    func chooseSyncFolder() {
        let panel = NSOpenPanel();panel.canChooseDirectories = true;panel.canChooseFiles = false;panel.allowsMultipleSelection = false
        panel.message = L("选择两台 Mac 共用的 iCloud Drive 或其他同步文件夹。启用时采用已有的最新配置；仅同步设置，不含历史和进程数据。")
        dialogs.present(panel) { [weak self] response in
            guard let self,response == .OK,let url = panel.url else {return}
            do {try self.syncEngine.start(folderURL:url) { [weak self] c in self?.configuration = c };self.syncEngine.publish(configuration:self.configuration)}catch {self.setNotice(localizedErrorText(error))}
        }
    }
    func refreshLoginStatus() {
        let status = SMAppService.mainApp.status
        loginNeedsApproval = status == .requiresApproval
        switch status {case .enabled:loginStatus = L("登录启动已启用");case .requiresApproval:loginStatus = L("需要在系统设置批准");case .notRegistered:loginStatus = L("登录启动未启用");case .notFound:loginStatus = L("服务不可用（请将 App 安装到应用程序）");@unknown default:loginStatus = L("状态未知")}
    }
    func setLoginEnabled(_ enabled:Bool) {
        do {if enabled {try SMAppService.mainApp.register()}else {try SMAppService.mainApp.unregister()};configuration.launchAtLogin = enabled;setNotice("登录启动已更新")}catch {setNotice(localizedErrorText(error))}
        refreshLoginStatus()
    }
    func exportSettings() {
        let panel = NSSavePanel();panel.nameFieldStringValue = "PulseBar-settings.json";panel.allowedContentTypes = [.json]
        dialogs.present(panel) { [weak self] response in
            guard let self,response == .OK,let url = panel.url else {return}
            do {try ConfigurationStore.encode(self.configuration).write(to:url,options:.atomic);self.setNotice("配置已导出")}catch {self.setNotice(localizedErrorText(error))}
        }
    }
    func importSettings() {
        let panel = NSOpenPanel();panel.allowedContentTypes = [.json];panel.allowsMultipleSelection = false
        dialogs.present(panel) { [weak self] response in
            guard let self,response == .OK,let url = panel.url else {return}
            do {let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0;guard size <= 1_048_576 else {throw AppLocalizationError(message:"配置文件超过 1 MB")}
                var c = try ConfigurationStore.decode(Data(contentsOf:url));c.launchAtLogin = self.configuration.launchAtLogin;self.configuration = c;self.setNotice("配置已导入（登录启动保持本机设置）")
            }catch {self.setNotice(localizedErrorText(error))}
        }
    }
    func exportHistory() {
        let panel = NSSavePanel();panel.nameFieldStringValue = "PulseBar-history.csv";panel.allowedContentTypes = [.commaSeparatedText]
        dialogs.present(panel) { [weak self] response in
            guard let self,response == .OK,let url = panel.url else {return}
            let points = HistoryStore.shared.points(hours:self.historyHours);self.setNotice("正在导出…")
            DispatchQueue.global(qos:.utility).async { [weak self] in
                do {try HistoryStore.csv(points).write(to:url,atomically:true,encoding:.utf8);DispatchQueue.main.async {self?.setNotice("已导出 \(points.count) 条分钟记录")}}
                catch {DispatchQueue.main.async {self?.setNotice(localizedErrorText(error))}}
            }
        }
    }
    var selected: ProcessRow? { snapshot.rows.first { $0.id == selectedPID } }
    var rows: [ProcessRow] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return snapshot.rows.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || String($0.id).contains(query) || $0.path.localizedCaseInsensitiveContains(query) }.sorted { a,b in
            if sortKey == "name" {
                let order = a.name.localizedStandardCompare(b.name)
                if order != .orderedSame { return ascending ? order == .orderedAscending : order == .orderedDescending }
            } else if sortKey == "pid" { return ascending ? a.id < b.id : a.id > b.id }
            else {
                let av = value(a,sortKey), bv = value(b,sortKey)
                if av == nil && bv != nil { return false }
                if av != nil && bv == nil { return true }
                if let av, let bv, av != bv { return ascending ? av < bv : av > bv }
            }
            return a.id < b.id
        }
    }
    func value(_ row: ProcessRow, _ key: String) -> Double? {
        switch key { case "cpu": return row.cpu; case "gpu": return row.gpu; case "memory": return row.memory; case "upload": return row.upload; case "download": return row.download; case "read": return row.read; case "write": return row.write; default: return nil }
    }
    func accept(_ snapshot: Snapshot, publish: Bool = true) {
        if publish { objectWillChange.send() }
        if let selected = self.selected, let replacement = snapshot.rows.first(where: { $0.id == selected.id }), replacement.identity != selected.identity { selectedPID = nil }
        self.snapshot = snapshot
        if selectedPID != nil && selected == nil { selectedPID = nil }
    }
    func terminate(force: Bool) {
        guard let row = selected, row.canTerminate else { return }
        let alert = NSAlert(); alert.alertStyle = force ? .critical : .warning
        alert.messageText = force ? L("强制结束“\(row.displayName)”？") : L("结束“\(row.displayName)”？")
        alert.informativeText = "PID \(row.id)\n" + (force ? L("将发送 SIGKILL，进程没有机会保存未完成的工作。") : L("将发送 SIGTERM，请求进程退出。未保存的工作可能丢失；进程也可能忽略此请求。"))
        alert.addButton(withTitle:L("取消")); alert.addButton(withTitle:force ? L("强制结束") : L("结束进程"))
        alert.buttons.last?.hasDestructiveAction = true
        dialogs.present(alert) { [weak self] response in
            guard let self,response == .alertSecondButtonReturn else {return}
            // Preserve the identity captured before confirmation; pb_signal
            // revalidates it so a recycled PID can never become the target.
            var expected = row.raw
            let result = pb_signal(&expected,force ? 1 : 0)
            if result != 0 {
                let error = NSAlert(); error.alertStyle = .warning; error.messageText = L("无法结束进程")
                error.informativeText = result == ESRCH ? L("进程已退出或身份发生变化。为避免结束其他进程，本次操作已取消。") : L("macOS 拒绝了操作：\(String(cString:strerror(result)))。受保护进程不会被结束。")
                self.dialogs.present(error)
            }
        }
    }
    func about() {
        let alert = PulseBarAbout.alert()
        alert.window.appearance = appAppearance.appearance
        dialogs.present(alert)
    }
    func help() {
        let alert = NSAlert(); alert.messageText = L("采样与指标说明")
        alert.informativeText = L("后台采样间隔当前为 \(Int(configuration.sampleInterval)) 秒，状态栏短图保留最近 60 个有效样本；历史按分钟记录。\n\nCPU：系统是所有核心合计的 0–100%；进程以单核 100% 计，多线程可超过 100%。\n内存：系统为活跃＋wired＋压缩页；进程为物理内存 footprint。\n系统网络：默认活动 en* 物理接口，可在配置选择其他接口；多接口可能重复计数。今日与本次总量只统计运行期间。进程网络来自 nettop，首轮预热及无连接／权限不足时显示 —，约延迟一个采样周期。\n受保护进程 CPU／内存：libproc 无权限时使用系统 ps 的滚动平均 CPU 与 RSS（每 6 秒），与普通进程的区间 CPU／footprint 口径不同，详情标注 ps。\n磁盘：进程存储 I/O 计数的差值，缓存命中不会计入，不等同于每次 read()/write() 的字节数。\n\n— 表示预热、不可访问、无网络连接或数据过期，不代表 0。root／系统／本程序与无法核验身份的进程受保护。")
        alert.addButton(withTitle:L("知道了"));dialogs.present(alert)
    }
    func clearHistory() {
        let alert = NSAlert();alert.messageText = L("清除全部本机历史？");alert.informativeText = L("此操作仅删除已收集的分钟记录，配置和网络累计统计保留。")
        alert.addButton(withTitle:L("取消"));alert.addButton(withTitle:L("清除"))
        dialogs.present(alert) { [weak self] response in
            guard response == .alertSecondButtonReturn else {return}
            HistoryStore.shared.clear();self?.setNotice("历史已清除")
        }
    }
}

struct Sparkline: View {
    var values: [Double]; var color: Color; var normalize = false
    var body: some View {
        GeometryReader { geo in
            let maximum = normalize ? max(1,values.max() ?? 1) : 1
            Path { path in
                guard values.count > 1 else { return }
                for (index,value) in values.enumerated() {
                    let point = CGPoint(x:CGFloat(index)/CGFloat(values.count-1)*geo.size.width,y:geo.size.height-CGFloat(max(0,min(1,value/maximum)))*geo.size.height)
                    if index == 0 { path.move(to:point) } else { path.addLine(to:point) }
                }
            }.stroke(color,style:StrokeStyle(lineWidth:1.6,lineCap:.round,lineJoin:.round))
        }.frame(height:28).accessibilityHidden(true)
    }
}
struct MetricCard: View {
    let title: String, icon: String, primary: String, secondary: String
    let color: Color; var history: [Double] = []; var normalize = false; var progress: Double? = nil
    var body: some View {
        VStack(alignment:.leading,spacing:7) {
            HStack(spacing:5) { Image(systemName:icon).foregroundStyle(color); Text(title).font(.system(size:11,weight:.medium)).foregroundStyle(.secondary) }
            Text(primary).font(.system(size:21,weight:.semibold,design:.rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(secondary).font(.system(size:10)).foregroundStyle(.secondary).lineLimit(2).frame(minHeight:24,alignment:.topLeading)
            if let progress {
                VStack { Spacer(); ProgressView(value:max(0,min(1,progress))).tint(color); Spacer() }.frame(height:28)
            } else { Sparkline(values:history,color:color,normalize:normalize) }
        }.padding(13).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color(nsColor:.controlBackgroundColor).opacity(0.75),in:RoundedRectangle(cornerRadius:12))
            .overlay(RoundedRectangle(cornerRadius:12).stroke(Color.primary.opacity(0.07),lineWidth:1))
    }
}

struct ProcessTable: NSViewRepresentable {
    @ObservedObject var model: MonitorModel
    func makeCoordinator() -> Coordinator { Coordinator(model:model) }
    func makeNSView(context:Context) -> NSScrollView {
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true; scroll.autohidesScrollers = true; scroll.drawsBackground = false
        let table = NSTableView(); table.delegate = context.coordinator; table.dataSource = context.coordinator
        table.rowHeight = 27; table.intercellSpacing = NSSize(width:8,height:0); table.backgroundColor = .clear; table.style = .plain
        table.allowsMultipleSelection = false; table.allowsEmptySelection = true; table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let columns: [(String,String,CGFloat)] = [("name",L("进程名称"),185),("pid","PID",52),("cpu","CPU %",68),("gpu","GPU %",68),("memory",L("内存"),88),("upload",L("↑ 上传 /s"),99),("download",L("↓ 下载 /s"),99),("read",L("磁盘读 /s"),95),("write",L("磁盘写 /s"),95)]
        for (key,title,width) in columns {
            let column = NSTableColumn(identifier:NSUserInterfaceItemIdentifier(key)); column.title = title; column.width = width; column.minWidth = key == "name" ? 100 : 45
            column.sortDescriptorPrototype = NSSortDescriptor(key:key,ascending:key == "name" || key == "pid")
            table.addTableColumn(column)
        }
        table.sortDescriptors = [NSSortDescriptor(key:model.sortKey,ascending:model.ascending)]
        table.target = context.coordinator; table.doubleAction = #selector(Coordinator.doubleClick)
        table.setAccessibilityLabel(L("进程资源列表"))
        scroll.documentView = table; context.coordinator.table = table
        return scroll
    }
    func updateNSView(_ scroll:NSScrollView,context:Context) {
        let c = context.coordinator; c.model = model; c.rows = model.rows
        guard let table = c.table else { return }
        let titles:[String:String] = ["name":L("进程名称"),"pid":"PID","cpu":"CPU %","gpu":"GPU %","memory":L("内存"),"upload":L("↑ 上传 /s"),"download":L("↓ 下载 /s"),"read":L("磁盘读 /s"),"write":L("磁盘写 /s")]
        for column in table.tableColumns { column.title = titles[column.identifier.rawValue] ?? column.title }
        table.setAccessibilityLabel(L("进程资源列表"))
        c.updating = true; table.reloadData()
        if let pid = model.selectedPID, let index = c.rows.firstIndex(where: { $0.id == pid }) { table.selectRowIndexes(IndexSet(integer:index),byExtendingSelection:false) }
        else { table.deselectAll(nil) }
        c.updating = false
    }
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var model: MonitorModel; var rows: [ProcessRow] = []; weak var table: NSTableView?; var updating = false
        init(model:MonitorModel) { self.model = model }
        func numberOfRows(in tableView:NSTableView) -> Int { rows.count }
        func tableView(_ tableView:NSTableView,viewFor column:NSTableColumn?,row:Int) -> NSView? {
            guard rows.indices.contains(row), let column else { return nil }
            let key = column.identifier.rawValue, p = rows[row]
            let cell = tableView.makeView(withIdentifier:column.identifier,owner:self) as? NSTableCellView ?? {
                let cell = NSTableCellView(); cell.identifier = column.identifier
                let field = NSTextField(labelWithString:""); field.translatesAutoresizingMaskIntoConstraints = false
                field.lineBreakMode = .byTruncatingTail; cell.addSubview(field); cell.textField = field
                NSLayoutConstraint.activate([field.leadingAnchor.constraint(equalTo:cell.leadingAnchor,constant:3),field.trailingAnchor.constraint(equalTo:cell.trailingAnchor,constant:-3),field.centerYAnchor.constraint(equalTo:cell.centerYAnchor)])
                return cell
            }()
            let text: String
            switch key {
            case "name": text = p.displayName
            case "pid": text = String(p.id)
            case "cpu": text = p.cpu.map { String(format:"%.1f",$0) } ?? "—"
            case "gpu": text = p.gpu.map { String(format:"%.1f",$0) } ?? "—"
            case "memory": text = byteText(p.memory)
            case "upload": text = byteText(p.upload)
            case "download": text = byteText(p.download)
            case "read": text = byteText(p.read)
            case "write": text = byteText(p.write)
            default: text = ""
            }
            cell.textField?.stringValue = text; cell.textField?.alignment = key == "name" ? .left : .right
            cell.textField?.font = key == "name" ? .systemFont(ofSize:11) : .monospacedDigitSystemFont(ofSize:10.5,weight:.regular)
            cell.textField?.textColor = text == "—" ? .tertiaryLabelColor : (key == "cpu" && (p.cpu ?? 0)>50 ? .systemOrange : .labelColor)
            cell.toolTip = key == "name" ? "\(p.displayName)\nPID \(p.id) · \(p.state)\n\(p.path)" : (key == "gpu" ? L("GPU 时间比例：驱动累计 GPU 时间的区间差值；并行队列可超过 100%。— 表示预热、驱动未公开、身份不可用或计数变化。") : (text == "—" ? L("首轮预热、无连接、权限不足或数据过期") : nil))
            cell.setAccessibilityLabel("\(column.title): \(text)")
            return cell
        }
        func tableViewSelectionDidChange(_ notification:Notification) {
            guard !updating, let table else { return }
            let index = table.selectedRow; model.selectedPID = rows.indices.contains(index) ? rows[index].id : nil
        }
        func tableView(_ tableView:NSTableView,sortDescriptorsDidChange old:[NSSortDescriptor]) {
            guard let sort = tableView.sortDescriptors.first, let key = sort.key else { return }
            guard model.sortKey != key || model.ascending != sort.ascending else { return }
            model.sortKey = key; model.ascending = sort.ascending
        }
        @objc func doubleClick() {
            guard let row = model.selected else { return }
            let alert = NSAlert(); alert.messageText = "\(row.displayName) · PID \(row.id)"
            alert.informativeText = L("\(row.state)\n\(row.path.isEmpty ? L("路径不可访问") : row.path)\n\nCPU \(row.cpu.map { String(format:"%.1f%%",$0) } ?? "—") · GPU \(row.gpu.map { String(format:"%.1f%%",$0) } ?? "—") · 内存 \(byteText(row.memory))\n↑ \(speedText(row.upload)) · ↓ \(speedText(row.download))\n磁盘读 \(speedText(row.read)) · 写 \(speedText(row.write))")
            alert.informativeText += "\n\n" + L("GPU 时间比例：驱动累计 GPU 时间的区间差值；并行队列可超过 100%。— 表示预热、驱动未公开、身份不可用或计数变化。")
            alert.addButton(withTitle:L("关闭"));model.dialogs.present(alert,from:table?.window)
        }
    }
}
