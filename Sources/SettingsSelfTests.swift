import AppKit
import SwiftUI
import Combine

/// Exercises the actual model setters used by SettingsView, with isolated defaults
/// and a temporary sync folder so running this never changes the user's settings.
func runSettingsSelfTests() -> Int32 {
    let suite = "PulseBar.settings-self-test." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName:suite) else { return 1 }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite,isDirectory:true)
    defer {
        defaults.removePersistentDomain(forName:suite)
        try? FileManager.default.removeItem(at:folder)
    }
    let initial = AppConfiguration()
    ConfigurationStore.save(initial,defaults:defaults)
    let model = MonitorModel(defaults:defaults)
    var failures = 0
    func check(_ ok:@autoclosure () -> Bool,_ name:String) {
        if ok() { print("PASS \(name)") } else { print("FAIL \(name)");failures += 1 }
    }
    do {
        let data = try ConfigurationStore.encode(initial)
        var legacy = try JSONSerialization.jsonObject(with:data) as! [String:Any]
        for key in ["layout","fixedBarWidth","alerts","smartSampling","batterySaving"] {
            legacy.removeValue(forKey:key)
        }
        let restored = try ConfigurationStore.decode(JSONSerialization.data(withJSONObject:legacy))
        check(restored.components == initial.components && restored.smartSampling != false && restored.batterySaving != false,
              "Previous configuration keeps components and uses energy-saving defaults")
    } catch { check(false,"Decode previous configuration: \(error)") }
    var layout = initial
    layout.layout = .fixed
    layout.fixedBarWidth = 242
    let fixed = layout.displayComponents
    check(abs(fixed.reduce(0) { $0 + $1.width } + Double(fixed.count-1)*2 - 242) < 0.01,"Fixed layout includes gaps")
    layout.layout = .compact
    check(layout.displayComponents.allSatisfy { $0.width <= 68 } && layout.components == initial.components,"Compact mode keeps custom widths")
    layout.layout = .custom
    check(layout.displayComponents == initial.components,"Original layout restored")
    var changes:[AppConfiguration] = []
    var publications = 0
    let observation = model.objectWillChange.sink { publications += 1 }
    defer { observation.cancel() }
    model.onConfigurationChange = { configuration in
        changes.append(configuration)
        check(model.configuration == configuration,"Callback reads committed configuration without exclusive-access conflict")
        check(ConfigurationStore.load(defaults:defaults) == configuration,"Configuration is persisted before callback")
        let image = StatusRenderer.image(components:model.configuration.components,snapshot:model.snapshot,monochrome:configuration.monochrome ?? true)
        check(image.size.width > 0 && image.size.height > 0,"Synchronous status renderer accepts committed settings")
    }
    func edit(_ name:String,_ update:() -> Void) {
        let oldChanges = changes.count,oldPublications = publications
        update()
        check(changes.count == oldChanges+1 && publications == oldPublications+1,name+" publishes and calls back once")
        check(changes.last == model.configuration && ConfigurationStore.load(defaults:defaults) == model.configuration,name+" stores the final value")
    }
    check(model.configuration == initial,"Model loads saved configuration from isolated defaults")
    let beforeSelectionPublications = publications
    var selectionPublications = 0
    let selectionObservation = model.componentSelection.objectWillChange.sink { selectionPublications += 1 }
    model.selectedComponentID = model.configuration.components.last!.id
    check(model.componentSelection.id == model.configuration.components.last!.id,"Component selection commits synchronously")
    model.selectedComponentID = model.selectedComponentID
    check(selectionPublications == 1,"Repeated component selection does not republish")
    check(publications == beforeSelectionPublications && changes.isEmpty && ConfigurationStore.load(defaults:defaults) == initial,"Selection is isolated from model redraw, saving and status rebuild callbacks")
    selectionObservation.cancel()
    edit("Single toggle") { model.configuration.monochrome = false }
    edit("Combined status items") { model.configuration.combinedItems = false }
    let binding = ObservedObject(wrappedValue:model).projectedValue.configuration
    edit("SwiftUI projected binding") { binding.sampleInterval.wrappedValue = 5 }
    edit("Nested component enabled") { model.configuration.components[0].enabled = false }
    edit("Nested component width normalization") { model.configuration.components[0].width = -10 }
    check(model.configuration.components[0].width == 28,"Nested invalid width is normalized before publication")
    var component = model.configuration.components[0]
    component.precision = 99;component.customLabel = String(repeating:"长",count:40)
    edit("Component editor replacement") { model.configuration.components[0] = component }
    check(model.configuration.components[0].precision == 3 && model.configuration.components[0].customLabel.count == 32,"Component editor input bounds")
    edit("Graph style picker") { model.configuration.graphStyle = "bars" }
    edit("Graph color picker") { model.configuration.graphColor = "#429CF3" }
    edit("History retention picker") { model.configuration.historyDays = 30 }
    edit("Popup module removal") { model.configuration.popupModules.removeAll {$0 == .memory} }
    edit("Popup module addition") { model.configuration.popupModules.append(.hardware) }
    edit("Popup module reorder") { model.configuration.popupModules.swapAt(0,1) }
    edit("Overview metric card addition") { model.configuration.popupModules.append(.gpuTemperature) }
    edit("Overview metric card reorder") { model.configuration.popupModules.swapAt(0,model.configuration.popupModules.count-1) }
    check(PopupModule.allCases.filter {!PopupModule.summaries.contains($0)}.allSatisfy {$0.detailMetric != nil},"Each additional card maps to a sampled metric")
    let overviewRoundTrip = try? ConfigurationStore.decode(ConfigurationStore.encode(model.configuration))
    check(overviewRoundTrip?.popupModules == model.configuration.popupModules && overviewRoundTrip?.popupModules.first == .gpuTemperature,"Metric card order survives configuration export and import")
    edit("Overview metric card removal") { model.configuration.popupModules.removeAll {$0 == .gpuTemperature} }
    edit("Network interface selection") { model.configuration.networkInterfaces.append("en1") }
    edit("Network automatic selection") { model.configuration.networkInterfaces = [] }
    edit("Preset components") { model.configuration.components = AppConfiguration.preset("图形").components }
    edit("Component addition") { model.configuration.components.append(BarComponent(metric:.battery)) }
    let addedID = model.configuration.components.last!.id
    edit("Component reorder") { model.configuration.components.swapAt(0,1) }
    edit("Component deletion") { model.configuration.components.removeAll {$0.id == addedID} }
    var incoming = AppConfiguration.preset("网络")
    incoming.sampleInterval = 999;incoming.historyDays = 999;incoming.graphStyle = "invalid";incoming.graphColor = "invalid"
    incoming.components.append(incoming.components[0]);incoming.popupModules = [.network,.network,.cpu]
    incoming.networkInterfaces = ["en1","en0","en1",""]
    edit("Whole imported or synced configuration") { model.configuration = incoming }
    check(model.configuration.sampleInterval == 2 && model.configuration.historyDays == 7 && model.configuration.graphStyle == "line" && model.configuration.graphColor == "#22B8A6","Whole configuration normalizes global input")
    check(Set(model.configuration.components.map {$0.id}).count == model.configuration.components.count && model.configuration.popupModules == [.network,.cpu] && model.configuration.networkInterfaces == ["en0","en1"],"Whole configuration repairs identities and normalizes collections")
    let savedCount = changes.count,savedPublications = publications
    model.configuration = model.configuration
    model.configuration.sampleInterval = 999 // Normalizes to the already committed value.
    check(changes.count == savedCount && publications == savedPublications,"Identical and normalization-only assignments are no-ops")
    let reloaded = MonitorModel(defaults:defaults)
    check(reloaded.configuration == model.configuration,"New model reloads final persisted configuration")

    // A callback may echo a received value or apply a later edit. Both must finish
    // without recursion or overwriting the newer saved/synchronized value.
    var echoCallbacks = 0
    model.onConfigurationChange = { configuration in echoCallbacks += 1;model.configuration = configuration }
    model.configuration.monochrome = false
    check(echoCallbacks == 1,"Callback echo of committed configuration does not recurse")
    var reentrantCallbacks = 0
    model.onConfigurationChange = { configuration in
        reentrantCallbacks += 1
        if configuration.graphStyle == "area" && configuration.historyDays != 30 { model.configuration.historyDays = 30 }
    }
    model.configuration.graphStyle = "area"
    check(reentrantCallbacks == 2 && model.configuration.historyDays == 30 && ConfigurationStore.load(defaults:defaults) == model.configuration,"Callback edit preserves newer model and persisted configuration")
    model.onConfigurationChange = nil
    for index in 0..<100 { model.configuration.components[0].width = index.isMultiple(of:2) ? 40 : 44 }
    check(model.configuration.components[0].width == 44 && ConfigurationStore.load(defaults:defaults) == model.configuration,"Repeated nested edits remain stable and persisted")
    do {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        try model.syncEngine.start(folderURL:folder) { model.configuration = $0 }
        defer { model.syncEngine.stop() }
        model.onConfigurationChange = { configuration in
            if configuration.graphStyle == "bars" && configuration.historyDays != 7 { model.configuration.historyDays = 7 }
        }
        model.configuration.graphStyle = "bars"
        var portable = model.configuration;portable.launchAtLogin = false;portable.networkInterfaces = []
        var synced:AppConfiguration?
        let end = Date().addingTimeInterval(3)
        repeat {
            RunLoop.current.run(until:Date().addingTimeInterval(0.02))
            let files = try FileManager.default.contentsOfDirectory(at:folder.appendingPathComponent("PulseBar Settings"),includingPropertiesForKeys:nil)
            if let file = files.first(where:{$0.pathExtension == "json"}),let data = try? Data(contentsOf:file),let envelope = try? FolderSyncEngine.decodeEnvelope(data) { synced = try? ConfigurationStore.decode(envelope.configuration) }
        } while synced != portable && Date() < end
        check(synced == portable && synced?.historyDays == 7,"Folder sync publishes the newer callback edit in order")
    } catch { check(false,"Folder sync: \(error)") }
    failures += runComponentRowInteractionTests()
    print(failures == 0 ? "ALL SETTINGS TESTS PASSED" : "\(failures) SETTINGS TESTS FAILED")
    return failures == 0 ? 0 : 1
}

/// Send real AppKit mouse events to a hosted SwiftUI row, including its clear
/// spaces. This detects regressions that model-only selection tests cannot see.
private func runComponentRowInteractionTests() -> Int {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.finishLaunching()
    var selections = 0, moves:[Int] = [], enabled = true, failures = 0
    let row = ComponentSelectionRow(component:BarComponent(metric:.cpu),selected:false,
        enabled:Binding(get:{enabled},set:{enabled = $0}),canMoveUp:true,canMoveDown:true,
        select:{selections += 1},move:{moves.append($0)})
    let host = NSHostingView(rootView:row)
    let window = NSWindow(contentRect:NSRect(x:100,y:100,width:280,height:34),styleMask:[.borderless],backing:.buffered,defer:false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFront(nil)
    defer {window.close()}
    func settle() {RunLoop.current.run(until:Date().addingTimeInterval(0.03))}
    settle()
    host.layoutSubtreeIfNeeded()
    func click(_ x:CGFloat,_ y:CGFloat) {
        let point = host.convert(NSPoint(x:x,y:y),to:nil)
        for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
            if let event = NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseDown ? 1 : 0) {window.sendEvent(event)}
        }
        settle()
    }
    func check(_ ok:Bool,_ name:String) {print("\(ok ? "PASS" : "FAIL") \(name)");if !ok {failures += 1}}
    click(140,17)
    check(selections == 1,"Row whitespace selects with one click")
    click(2,2)
    check(selections == 2,"Row outer padding selects with one click")
    click(65,17)
    check(selections == 3,"Row name selects with one click")
    click(14,17)
    check(!enabled && selections == 3,"Checkbox toggles without consuming row selection action")
    click(243,17)
    click(266,17)
    check(moves == [-1,1] && selections == 3,"Row arrows retain independent reorder actions")
    return failures
}
