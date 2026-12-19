import AppKit
import SwiftUI
import Darwin

func runSelfTests() -> Int32 {
    var failures = 0
    func check(_ ok: @autoclosure () -> Bool, _ name: String) {
        if ok() { print("PASS \(name)") } else { print("FAIL \(name)"); failures += 1 }
    }
    var parser = NetCSVParser()
    check(parser.consume(",bytes_in,bytes_out,").header,"CSV frame header")
    let complex = parser.consume("\"服务.helper,测试.42\",1024,2048,").entry
    check(complex?.pid == 42 && complex?.name == "服务.helper,测试" && complex?.output == 2048,"CSV quoted comma / unicode / final PID suffix")
    let escaped = parser.consume("\"say \"\"hello\"\".71\",1,2,").entry
    check(escaped?.name == "say \"hello\"","CSV escaped quotes")
    check(parser.consume("not-a-process,bad,3").entry == nil,"Malformed row rejected")
    _ = parser.consume(",bytes_out,bytes_in,")
    check(parser.consume("name.with.dots.77,512,4096,").entry?.input == 4096,"Header column reorder")
    check(rate(100,40,2) == 30,"Cumulative counter delta")
    check(rate(40,100,2) == nil && rate(100,40,0) == nil && rate(100,40,40) == nil,"Counter reset / bad interval unavailable")
    var baselineProcess = PBProcess();baselineProcess.cpu_ns = 120;baselineProcess.read_bytes = 340;baselineProcess.write_bytes = 560
    let compactBaseline = ProcessCounters(baselineProcess,at:7)
    check(compactBaseline.cpu == 120 && compactBaseline.read == 340 && compactBaseline.write == 560 && compactBaseline.time == 7,"Compact process baseline preserves independent counters and sample time")
    check(MemoryLayout<ProcessCounters>.stride <= 32 && MemoryLayout<ProcessCounters>.stride*100 < MemoryLayout<PBProcess>.stride,"Process baselines exclude names and executable paths")
    var buffer = LineBuffer(); let unicode = Data("进程.5,1,2,\n".utf8)
    check(buffer.append(unicode.prefix(2)).isEmpty,"Partial UTF-8 waits for line")
    check(buffer.append(unicode.dropFirst(2)).first == "进程.5,1,2,","Split UTF-8 preserved")
    let fallback = PSRow.parse("  17     0   1.5  1024 /System/My Service\nmalformed")
    check(fallback[17]?.cpu == 1.5 && fallback[17]?.memory == 1_048_576 && fallback[17]?.name == "My Service","ps whitespace / RSS KiB / path spaces")
    var master: Int32 = -1, slave: Int32 = -1
    if pb_openpty(&master,&slave) == 0 {
        let fragment = Data("进程.9,123,456,\n".utf8)
        let written = fragment.withUnsafeBytes { Darwin.write(slave,$0.baseAddress,$0.count) }
        var received = [UInt8](repeating:0,count:65_536)
        let n = Darwin.read(master,&received,received.count)
        check(written == fragment.count && n == fragment.count && Data(received.prefix(max(0,n))) == fragment,"PTY short nonblocking read streams without full-buffer wait")
        _ = Darwin.close(master); _ = Darwin.close(slave)
    } else { check(false,"PTY creation") }
    do {
        var configuration = AppConfiguration.preset("图形")
        configuration.components[0].width = -5;configuration.components[0].precision = 99
        configuration.components.append(configuration.components[0]);configuration.historyDays = 999
        configuration.validate()
        check(configuration.components[0].width == 28 && configuration.components[0].precision == 3 && configuration.historyDays == 7,"Settings input bounds")
        check(Set(configuration.components.map {$0.id}).count == configuration.components.count,"Settings duplicate component identities repaired")
        let roundtrip = try ConfigurationStore.decode(ConfigurationStore.encode(configuration))
        check(roundtrip == configuration,"Settings JSON roundtrip / order / styles")
        var unsupported = BarComponent(metric:.label,style:.bars);unsupported.validate()
        check(unsupported.style == .text,"Nonnumeric styles safely normalized")
        var display = Snapshot();display.storageTotal = 1000;display.storageFree = 400
        let missing = presentation(BarComponent(metric:.diskFree,volumePath:"/Volumes/Disconnected"),display)
        check(missing.text == "—" && missing.detail.contains("/Volumes/Disconnected"),"Disconnected selected volume never aliases system disk")
        display.upload = 1024;display.download = 2048
        let paired = presentation(BarComponent(metric:.network),display)
        check(paired.text.contains("↑") && paired.second.contains("↓"),"Paired network preserves both directions")
        display.upload = 100;display.download = 900;display.metricHistory["uploadBPS"] = [50,100]
        let uploadOnly = presentation(BarComponent(metric:.upload,graphScale:1000),display)
        check(uploadOnly.fraction == 0.1 && uploadOnly.series == [0.05,0.1],"Upload graph excludes download traffic")
        check(configuredBytes(1_048_576,BarComponent(unit:.megabytes)) == "1MB","Configured byte units")
        let history = HistoryStore(persistent:false),base = Date(timeIntervalSince1970:1_800_000_000)
        history.append(date:base,values:["cpu_percent":20,"memory_pressure_level":1],received:100,sent:10,retentionDays:1)
        history.append(date:base.addingTimeInterval(2),values:["cpu_percent":40,"memory_pressure_level":4],received:200,sent:20,retentionDays:1)
        let point = history.points(hours:1,now:base.addingTimeInterval(3)).first
        check(point?.values["cpu_percent"] == 30 && point?.receivedBytes == 300,"Minute averaging and exact traffic increments")
        check(point?.values["memory_pressure_level"] == 4,"Minute memory pressure records worst actual category")
        let totals = history.totals(now:base)
        check(totals.todayIn == 300 && totals.sessionOut == 30,"Daily and session totals")
        history.append(date:base.addingTimeInterval(2*86400),values:["cpu_percent":10],received:50,sent:5,retentionDays:1)
        check(history.points(hours:100,now:base.addingTimeInterval(2*86400)).count == 1,"History retention trims expired minutes")
        check(history.totals(now:base.addingTimeInterval(2*86400)).todayIn == 50,"Daily totals roll over local calendar day")
        history.resetTotals(today:false,session:true)
        check(history.totals(now:base.addingTimeInterval(2*86400)).sessionIn == 0,"Session reset leaves historical data")
        let csv = HistoryStore.csv([HistoryPoint(minute:base.timeIntervalSince1970,values:["cpu_percent":12.5])])
        check(csv.contains("cpu_percent") && csv.contains("12.500000") && !csv.contains("nan"),"History CSV real values / stable units")
    } catch {check(false,"V2 configuration/history: \(error)")}
    do {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PulseBar.history-roundtrip."+UUID().uuidString,isDirectory:true)
        defer {try? FileManager.default.removeItem(at:folder)}
        let url = folder.appendingPathComponent("history.json"), date = Date()
        let store = HistoryStore(url:url)
        store.append(date:date,values:["cpu_percent":25,"memory_pressure_level":2],received:12,sent:34,retentionDays:7)
        store.flush()
        let disk = try JSONDecoder().decode(HistoryArchive.self,from:Data(contentsOf:url))
        check(disk.version == 1 && disk.points.count == 1 && disk.points.first?.values["cpu_percent"] == 25,"History save preserves its archive schema and metric values")
        let restored = HistoryStore(url:url)
        check(restored.points(hours:1,now:date).first?.values["memory_pressure_level"] == 2 && restored.totals(now:date).todayIn == 12 && restored.totals(now:date).todayOut == 34,"History reload preserves pressure and traffic after allocator relief")
    } catch {check(false,"History save/reload: \(error)")}
    var own = PBProcess(); _ = pb_process(getpid(),&own)
    check(own.identity_ok != 0 && own.usage_ok != 0 && own.memory > 0,"Own identity and resource usage")
    if let identity = Identity(own) {
        var gpuTracker = ProcessGPUTracker()
        let initial = ProcessGPUCounters(clients: [1:[1_000_000_000, 500_000_000], 2:[0]])
        let advanced = ProcessGPUCounters(clients: [1:[2_000_000_000, 2_000_000_000], 2:[500_000_000]])
        check(gpuTracker.update([identity:initial], at:10).isEmpty,"Process GPU first sample unavailable")
        check(gpuTracker.update([identity:advanced], at:12)[identity] == 150,"Process GPU sums client / queue nanoseconds and allows over 100%")
        let reordered = ProcessGPUCounters(clients:[1:[3_000_000_000,2_000_000_000],2:[500_000_000]])
        check(gpuTracker.update([identity:reordered], at:13)[identity] == 100,"Process GPU reordered queues preserve total delta")
        check(gpuTracker.update([identity:reordered], at:14)[identity] == 0,"Process GPU readable zero preserved")
        check(gpuTracker.update([identity:initial], at:16).isEmpty,"Process GPU counter reset unavailable")
        let added = ProcessGPUCounters(clients:[1:[1_000_000_000,500_000_000],2:[0],3:[0]])
        check(gpuTracker.update([identity:added], at:18).isEmpty,"Process GPU client change rebaselines")
        check(gpuTracker.update([identity:added], at:20)[identity] == 0,"Process GPU stable clients recover")
        var reused = own; reused.start_usec &+= 1
        check(gpuTracker.update([Identity(reused)!:added], at:22).isEmpty,"Process GPU PID reuse never inherits baseline")
        check(gpuTracker.update([Identity(reused)!:added], at:60).isEmpty,"Process GPU stale interval unavailable")
        check(gpuTracker.update([:], at:62).isEmpty && gpuTracker.update([identity:added], at:64).isEmpty,"Process GPU observation gap clears baseline")
        check(ProcessGPUProvider.counterValues(direct:NSNumber(value:7), appUsage:[["accumulatedGPUTime":NSNumber(value:9)]]) == [7],"Process GPU direct total avoids AppUsage double count")
        check(ProcessGPUProvider.counterValues(direct:nil, appUsage:[]) == nil && ProcessGPUProvider.counterValues(direct:nil, appUsage:[["API":"Metal"]]) == nil,"Process GPU missing counters are unavailable")
        check(ProcessGPUProvider.counterValues(direct:NSNumber(value:-1), appUsage:nil) == nil && ProcessGPUProvider.counterValues(direct:true, appUsage:nil) == nil,"Process GPU malformed counter rejected")
        check(ProcessGPUProvider.creatorPID("pid 42, process, name") == 42 && ProcessGPUProvider.creatorPID("pid invalid, name") == nil,"Process GPU owner PID parsing")
    }
    let saved = own; own.start_usec &+= 1
    check(Identity(own) != Identity(saved),"PID incarnation identity differs")
    var protected = saved
    check(pb_signal(&protected,0) == EPERM,"Self termination protected")
    var kernel = PBProcess(); kernel.pid = 0
    check(pb_signal(&kernel,1) == EPERM,"Kernel termination protected")
    for force in [false,true] {
        let child = Process(); child.executableURL = URL(fileURLWithPath:"/bin/sleep"); child.arguments = ["30"]
        do {
            try child.run(); usleep(50_000)
            var target = PBProcess(); _ = pb_process(child.processIdentifier,&target)
            var wrong = target; wrong.start_sec &+= 1
            check(pb_signal(&wrong,force ? 1 : 0) == ESRCH && child.isRunning,"Stale PID identity rejected")
            let result = pb_signal(&target,force ? 1 : 0)
            check(result == 0,"Audit-token \(force ? "SIGKILL" : "SIGTERM") own disposable child (errno=\(result))")
            if result != 0 && child.isRunning { child.terminate() }
            child.waitUntilExit()
            check(child.terminationReason == .uncaughtSignal && child.terminationStatus == (force ? SIGKILL : SIGTERM),"Disposable child exited with expected signal")
        } catch { check(false,"Disposable child launch: \(error)") }
    }
    print("\(failures == 0 ? "ALL TESTS PASSED" : "\(failures) TESTS FAILED")")
    return failures == 0 ? 0 : 1
}
func diagnose() -> Int32 {
    let done = DispatchSemaphore(value:0); var sampleCount = 0
    let sampler = Sampler(history:HistoryStore(persistent:false)) { snapshot in
        sampleCount += 1
        print("Sample \(sampleCount): CPU \(snapshot.cpu.map { String(format:"%.1f%%",$0) } ?? "warming"), memory \(byteText(snapshot.memory))/\(byteText(snapshot.memoryTotal)), ↑ \(speedText(snapshot.upload)), ↓ \(speedText(snapshot.download))")
        print("Processes \(snapshot.rows.count), identity \(snapshot.rows.filter{$0.identity != nil}.count), CPU readable \(snapshot.rows.filter{$0.cpu != nil}.count), GPU readable \(snapshot.rows.filter{$0.gpu != nil}.count), memory readable \(snapshot.rows.filter{$0.memory != nil}.count), network readable \(snapshot.rows.filter{$0.upload != nil}.count)")
        print("Process GPU time ratios: " + snapshot.rows.filter { $0.gpu != nil }.sorted { ($0.gpu ?? 0) > ($1.gpu ?? 0) }.prefix(5).map { "\($0.name) [\($0.id)] " + String(format:"%.1f%%",$0.gpu!) }.joined(separator:", "))
        print(snapshot.networkStatus)
        print("Hardware: cores \(snapshot.advanced.perCoreCPU.count), GPU \(snapshot.advanced.gpuUsage.map {String(format:"%.1f%%",$0)} ?? "—"), CPU temperature \(snapshot.advanced.cpuTemperature.map {String(format:"%.1f℃",$0)} ?? "—"), fans \(snapshot.advanced.fanRPM.map {String(format:"%.0fRPM",$0)} ?? "—"), pressure \(snapshot.advanced.memoryPressureLevel.map {String($0)} ?? "—"), interfaces \(snapshot.advanced.interfaces.count), volumes \(snapshot.advanced.volumes.count)")
        if sampleCount >= 5 { done.signal() }
    }
    sampler.start()
    let result = done.wait(timeout:.now()+15); sampler.stop()
    return result == .success ? 0 : 1
}

final class AppDelegate:NSObject,NSApplicationDelegate,NSWindowDelegate {
    let model:MonitorModel
    var items:[String:NSStatusItem] = [:],itemOrder:[String] = []
    var activeItem:NSStatusItem?
    let popover = NSPopover()
    lazy var popoverCloseDelegate = StatusPopoverDelegate(statusItems: { [weak self] in
        self.map { Array($0.items.values) } ?? []
    }, close: { [weak self] in self?.dismissPopoverIfPossible() }, didClose: { [weak self] in self?.releasePopoverContent() })
    var window:NSWindow?,floating:NSPanel?,sampler:Sampler?
    var terminationSignal:DispatchSourceSignal?,interruptSignal:DispatchSourceSignal?
    var localeObserver:NSObjectProtocol?
    private var workspaceActivationObserver:NSObjectProtocol?
    private(set) var pendingPopoverReanchor = false
    private var popoverRequestGeneration = 0
    private var pendingAbout = false
    private var popoverReanchorObserver:NSObjectProtocol?
    private var memoryReliefGeneration = 0
    private let statusItemAutosaveEnabled:Bool
    init(defaults:UserDefaults = .standard,statusItemAutosaveEnabled:Bool = true) {
        model = MonitorModel(defaults:defaults)
        self.statusItemAutosaveEnabled = statusItemAutosaveEnabled
        super.init()
        model.onAppearanceChange = { [weak self] in self?.applyAppearance() }
        model.dialogs.parentWindow = { [weak self] in self?.dialogParentWindow }
    }
    private var dialogParentWindow:NSWindow? {
        let monitors = [popover.isShown ? popover.contentViewController?.view.window : nil,window,floating]
            .compactMap {$0}.filter {$0.isVisible}
        if let key = NSApp.keyWindow,let owner = monitors.first(where:{$0 === key || $0.attachedSheet === key}) {return owner}
        return monitors.first
    }
    func applyAppearance() {
        let appearance = model.appAppearance.appearance
        popover.appearance = appearance
        popover.contentViewController?.view.appearance = appearance
        window?.appearance = appearance
        floating?.appearance = appearance
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        NSApp.setActivationPolicy(.accessory)
        signal(SIGTERM,SIG_IGN);signal(SIGINT,SIG_IGN)
        terminationSignal = DispatchSource.makeSignalSource(signal:SIGTERM,queue:.main)
        interruptSignal = DispatchSource.makeSignalSource(signal:SIGINT,queue:.main)
        for source in [terminationSignal,interruptSignal] {source?.setEventHandler {NSApp.terminate(nil)};source?.resume()}
        popover.behavior = .applicationDefined;popover.delegate = popoverCloseDelegate;popover.animates = false;popover.contentSize = NSSize(width:960,height:700)
        model.onConfigurationChange = { [weak self] c in self?.sampler?.update(configuration:c);self?.updateStatusItems() }
        model.onLanguageChange = { [weak self] in
            self?.window?.title = L("PulseBar · 监控与配置")
            self?.updateStatusItems()
        }
        localeObserver = NotificationCenter.default.addObserver(forName:NSLocale.currentLocaleDidChangeNotification,object:nil,queue:.main) { [weak self] _ in
            guard let self,self.model.appLanguage == .system else {return}
            self.model.setAppLanguage(.system)
        }
        workspaceActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:.main
        ) { [weak self] notification in
            guard let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {return}
            self?.workspaceApplicationActivated(pid:application.processIdentifier,policy:application.activationPolicy)
        }
        model.openWindow = { [weak self] in self?.openWindow() }
        model.openFloating = { [weak self] in self?.openFloating() }
        model.resetNetwork = { [weak self] today,session in self?.sampler?.resetTotals(today:today,session:session) }
        sampler = Sampler(configuration:model.configuration,initiallyVisible:false) { [weak self] snapshot in
            DispatchQueue.main.async {self?.acceptSnapshot(snapshot)}
        }
        AnomalyNotifications.shared.activate { [weak self] id in
            self?.model.section = "events"
            self?.model.selectedAnomalyID = id
            self?.openWindow()
        }
        model.startSync();sampler?.start();updateStatusItems()
        model.updates.start()
        if CommandLine.arguments.contains("--window") {DispatchQueue.main.asyncAfter(deadline:.now()+0.5) { [weak self] in self?.openWindow() }}
        else if CommandLine.arguments.contains("--show") {DispatchQueue.main.asyncAfter(deadline:.now()+0.5) { [weak self] in self?.showPopover() }}
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {openWindow();return true}
    // The menu-bar host deactivates us before forwarding status-button clicks.
    // Closing on resign would turn that same click into an unintended reopen.
    // Mouse/Escape dismissal belongs to StatusPopoverDelegate; keyboard app
    // switching is handled by workspace activation of a regular application.
    func applicationDidResignActive(_ notification:Notification) {}
    var hasVisibleMonitor:Bool {
        popover.isShown || [window,floating].contains { $0?.isVisible == true }
    }
    func acceptSnapshot(_ snapshot:Snapshot) {
        // Keep one current snapshot for the status bar and the next opening,
        // without rebuilding SwiftUI trees while every monitor is closed.
        refreshSamplingVisibility()
        model.accept(snapshot,publish:hasVisibleMonitor)
        updateStatusItems()
    }
    private var samplingVisible = false
    private func refreshSamplingVisibility() {
        let visible = popover.isShown || (window?.isVisible == true && window?.isMiniaturized == false)
        guard visible != samplingVisible else { return }
        samplingVisible = visible
        sampler?.setMonitorVisible(visible)
    }
    func windowDidMiniaturize(_ notification:Notification) { refreshSamplingVisibility() }
    func windowDidDeminiaturize(_ notification:Notification) { refreshSamplingVisibility() }
    func workspaceApplicationActivated(pid:pid_t,policy:NSApplication.ActivationPolicy) {
        guard pid != ProcessInfo.processInfo.processIdentifier,policy == .regular else {return}
        dismissPopoverIfPossible()
    }
    func updateStatusItems() {
        let c = model.configuration,enabled = c.displayComponents
        let keys = c.combinedItems || enabled.isEmpty ? ["combined"] : enabled.map {$0.id}
        if keys != itemOrder {
            let wasOpen = popover.isShown || pendingPopoverReanchor
            closePopover()
            for item in items.values {NSStatusBar.system.removeStatusItem(item)}
            items = [:];itemOrder = keys
            for (index,key) in keys.enumerated().reversed() {
                let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
                if statusItemAutosaveEnabled {item.autosaveName = "PulseBar.component.\(index).\(key)"}
                if let button = item.button {button.target = self;button.action = #selector(togglePopover(_:));button.sendAction(on:[.leftMouseDown,.rightMouseUp]);button.imagePosition = .imageOnly;button.setAccessibilityLabel(key == "combined" ? "PulseBar" : "PulseBar "+(enabled.first {$0.id == key}?.metric.title ?? L("组件")))}
                items[key] = item
            }
            activeItem = items[keys.first ?? "combined"]
            if wasOpen {
                pendingPopoverReanchor = true
                let request = popoverRequestGeneration
                DispatchQueue.main.async { [weak self] in
                    guard let self,self.pendingPopoverReanchor,
                          self.popoverRequestGeneration == request else {return}
                    self.resumePopoverReanchor(request)
                }
            }
        }
        for key in keys {
            let components = key == "combined" ? enabled : enabled.filter {$0.id == key}
            let image = StatusRenderer.image(components:components,snapshot:model.snapshot,monochrome:c.monochrome ?? true)
            items[key]?.button?.image = image;items[key]?.button?.title = "";items[key]?.length = image.size.width+4
            items[key]?.button?.setAccessibilityLabel(key == "combined" ? "PulseBar" : "PulseBar "+(enabled.first {$0.id == key}?.metric.title ?? L("组件")))
            items[key]?.button?.toolTip = components.filter {$0.enabled}.map {component in let p = presentation(component,model.snapshot);return component.metric.title+"："+p.text+(p.second.isEmpty ? "" : " · "+p.second)+"\n"+p.detail}.joined(separator:"\n")
        }
    }
    @objc func togglePopover(_ sender:NSStatusBarButton) {
        activeItem = items.values.first {$0.button === sender}
        // A sheet owns interaction until it is answered. Keep its parent and
        // bring it back into view instead of hiding it behind a new popover.
        if DashboardDialogs.bringSheetForward(in:popover.contentViewController?.view.window) {return}
        if NSApp.currentEvent?.type == .rightMouseUp {
            closePopover()
            let menu = statusMenu()
            menu.popUp(positioning:nil,at:NSPoint(x:0,y:sender.bounds.minY),in:sender);return
        }
        if popover.isShown || pendingPopoverReanchor {closePopover()}else {showPopover()}
    }
    func statusMenu() -> NSMenu {
        let menu = NSMenu()
        for (title,action) in [(L("打开 PulseBar"),#selector(showPopover)),(L("配置状态栏"),#selector(showSettings)),(L("悬浮监测面板"),#selector(openFloating)),(L("打开独立窗口"),#selector(openWindow))] {let item = menu.addItem(withTitle:title,action:action,keyEquivalent:"");item.target = self}
        menu.addItem(.separator())
        let about = menu.addItem(withTitle:L("关于 PulseBar"),action:#selector(showAbout),keyEquivalent:"");about.target = self
        menu.addItem(.separator())
        let quitItem = menu.addItem(withTitle:L("退出 PulseBar"),action:#selector(quit),keyEquivalent:"q");quitItem.target = self
        return menu
    }
    @objc func showAbout() {
        if dialogParentWindow != nil {model.about();return}
        // Status menu actions can run before a new menu-bar anchor is ready.
        // Keep the request until showPopover has a visible sheet parent.
        pendingAbout = true
        showPopover()
    }
    func closePopover() {
        pendingAbout = false
        popoverRequestGeneration += 1
        pendingPopoverReanchor = false
        clearPopoverReanchorObserver()
        popoverCloseDelegate.stopMonitoring()
        DashboardDialogs.cancelSheets(in:popover.contentViewController?.view.window)
        popover.close()
        releasePopoverContent()
    }
    private func dismissPopoverIfPossible() {
        guard popover.contentViewController?.view.window?.attachedSheet == nil else {return}
        closePopover()
    }
    private func releasePopoverContent() {
        guard !popover.isShown,popover.contentViewController != nil else {return}
        popover.contentViewController = nil
        refreshSamplingVisibility()
        scheduleMemoryReliefIfHidden()
    }
    private func scheduleMemoryReliefIfHidden() {
        memoryReliefGeneration &+= 1
        let generation = memoryReliefGeneration
        // Let AppKit finish closing and drain the event's temporary objects.
        // Coalesce close notifications and skip if a monitor reopened meanwhile.
        DispatchQueue.main.asyncAfter(deadline:.now()+0.5) { [weak self] in
            guard let self,self.memoryReliefGeneration == generation,!self.hasVisibleMonitor else {return}
            MemoryReclaimer.schedule(reason:"monitors-closed")
        }
    }
    @objc func showPopover() {
        if DashboardDialogs.bringSheetForward(in:popover.contentViewController?.view.window) {return}
        guard let button = activeItem?.button ?? items[itemOrder.first ?? "combined"]?.button else {return}
        popoverRequestGeneration += 1
        pendingPopoverReanchor = false
        clearPopoverReanchorObserver()
        guard let anchor = button.window,anchor.isVisible,anchor.frame.height > 0 else {
            pendingPopoverReanchor = true
            resumePopoverReanchor(popoverRequestGeneration)
            return
        }
        if popover.contentViewController == nil {
            popover.contentSize = NSSize(width:960,height:700)
            popover.contentViewController = NSHostingController(rootView:Dashboard(model:model))
        }
        applyAppearance()
        NSApp.activate(ignoringOtherApps:true);popover.show(relativeTo:button.bounds,of:button,preferredEdge:.minY);popover.contentViewController?.view.window?.makeKey()
        popoverCloseDelegate.startMonitoring(popover)
        refreshSamplingVisibility()
        if pendingAbout {pendingAbout = false;model.about()}
    }
    private func clearPopoverReanchorObserver() {
        if let observer = popoverReanchorObserver {NotificationCenter.default.removeObserver(observer)}
        popoverReanchorObserver = nil
    }
    private func resumePopoverReanchor(_ request:Int) {
        guard pendingPopoverReanchor,popoverRequestGeneration == request else {return}
        // New status windows initially have zero height. Wait for AppKit's
        // window update rather than consuming the reopen before its anchor exists.
        if let anchor = activeItem?.button?.window,anchor.isVisible,anchor.frame.height > 0 {
            showPopover()
        } else if popoverReanchorObserver == nil {
            popoverReanchorObserver = NotificationCenter.default.addObserver(forName:NSApplication.didUpdateNotification,object:NSApp,queue:.main) { [weak self] _ in
                self?.resumePopoverReanchor(request)
            }
        }
    }
    @objc func showSettings() {model.section = "settings";showPopover()}
    @objc func openWindow() {
        closePopover()
        let previousFrame = window?.frame
        if window == nil {let w = NSWindow(contentRect:NSRect(x:0,y:0,width:1040,height:760),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false);w.title = L("PulseBar · 监控与配置");w.minSize = NSSize(width:940,height:700);w.isReleasedWhenClosed = false;w.delegate = self;w.center();window = w}
        if window?.contentViewController == nil {
            window?.contentViewController = NSHostingController(rootView:Dashboard(model:model))
            if let previousFrame {window?.setFrame(previousFrame,display:false)}
        }
        // Own the close control explicitly, just as we own this reusable window.
        // Route the native button directly to the owned window close operation.
        window?.standardWindowButton(.closeButton)?.target = self
        window?.standardWindowButton(.closeButton)?.action = #selector(closeIndependentWindow)
        applyAppearance()
        NSApp.activate(ignoringOtherApps:true);window?.makeKeyAndOrderFront(nil)
        refreshSamplingVisibility()
    }
    @objc func closeIndependentWindow() {window?.close()}
    func windowWillClose(_ notification:Notification) {
        guard let closed = notification.object as? NSWindow, closed === window || closed === floating else {return}
        DashboardDialogs.cancelSheets(in:closed)
        closed.contentViewController = nil
        closed.contentView = nil
        DispatchQueue.main.async { [weak self] in self?.refreshSamplingVisibility() }
        scheduleMemoryReliefIfHidden()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool {false}
    @objc func openFloating() {
        let previousFrame = floating?.frame
        if floating == nil {let panel = NSPanel(contentRect:NSRect(x:0,y:0,width:310,height:190),styleMask:[.titled,.closable,.nonactivatingPanel,.utilityWindow],backing:.buffered,defer:false);panel.title = "PulseBar";panel.level = .floating;panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary];panel.isReleasedWhenClosed = false;panel.hidesOnDeactivate = false;panel.delegate = self;panel.center();floating = panel}
        if floating?.contentViewController == nil {
            floating?.contentViewController = NSHostingController(rootView:FloatingMonitor(model:model))
            if let previousFrame {floating?.setFrame(previousFrame,display:false)}
        }
        applyAppearance()
        floating?.orderFrontRegardless()
    }
    @objc func quit() {NSApp.terminate(nil)}
    func applicationWillTerminate(_ notification:Notification) {if let workspaceActivationObserver {NSWorkspace.shared.notificationCenter.removeObserver(workspaceActivationObserver)};closePopover();if let localeObserver {NotificationCenter.default.removeObserver(localeObserver)};DashboardDialogs.cancelSheets(in:window);DashboardDialogs.cancelSheets(in:floating);model.syncEngine.stop();sampler?.stop()}
}

if CommandLine.arguments.dropFirst().first == "--watch-update" {
    exit(UpdateInstaller.watchUpdate(arguments:CommandLine.arguments))
}
if CommandLine.arguments.contains("--nettop-helper") { exit(runNettopHelper()) }
if CommandLine.arguments.contains("--self-test") { exit(runSelfTests()) }
if CommandLine.arguments.contains("--sampling-self-test") { exit(runSamplingSelfTests()) }
if CommandLine.arguments.contains("--anomaly-self-test") { exit(runAnomalySelfTests()) }
if CommandLine.arguments.contains("--process-self-test") { exit(runProcessSelfTests()) }
if CommandLine.arguments.contains("--settings-self-test") { exit(runSettingsSelfTests()) }
if let index = CommandLine.arguments.firstIndex(of:"--update-self-test") {
    exit(runUpdateSelfTests(releaseFolder:CommandLine.arguments.dropFirst(index+1).first))
}
if CommandLine.arguments.contains("--localization-self-test") { exit(runLocalizationSelfTests()) }
if CommandLine.arguments.contains("--diagnose") { exit(diagnose()) }
if CommandLine.arguments.contains("--window-self-test") { exit(runWindowSelfTests()) }
if CommandLine.arguments.contains("--popover-self-test") { exit(runPopoverSelfTests()) }
if CommandLine.arguments.contains("--dialog-self-test") { exit(runDialogSelfTests()) }
if let index = CommandLine.arguments.firstIndex(of:"--localization-preview"),CommandLine.arguments.indices.contains(index+1) {exit(renderLocalizationPreviews(directory:CommandLine.arguments[index+1]))}
let app = NSApplication.shared
let delegate = AppDelegate(); app.delegate = delegate
app.run()
