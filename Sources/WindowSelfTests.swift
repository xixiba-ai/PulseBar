import AppKit
import SwiftUI

/// Uses isolated preferences and native standard window controls; no sampler runs.
func runWindowSelfTests() -> Int32 {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.finishLaunching()
    let suite = "PulseBar.window-self-test." + UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer {defaults.removePersistentDomain(forName:suite)}
    let delegate = AppDelegate(defaults:defaults,statusItemAutosaveEnabled:false)
    let previousDelegate = app.delegate
    app.delegate = delegate
    defer {app.delegate = previousDelegate}
    var failures = 0
    func settle() {RunLoop.current.run(until:Date().addingTimeInterval(0.1))}
    func check(_ ok:Bool,_ name:String) {print("\(ok ? "PASS" : "FAIL") \(name)");if !ok {failures += 1}}
    check(delegate.popover.contentViewController == nil,"Background startup does not create a hidden dashboard host")
    var snapshotPublications = 0
    let observation = delegate.model.objectWillChange.sink {snapshotPublications += 1}
    var latest = Snapshot();latest.cpu = 21
    delegate.acceptSnapshot(latest)
    check(delegate.model.snapshot.cpu == 21 && snapshotPublications == 0,"Background sampling replaces the latest snapshot without publishing SwiftUI updates")
    defer {delegate.window?.close();delegate.floating?.close()}
    weak var initialWindowHost:NSViewController?
    weak var initialWindowView:NSView?
    var initialWindowFrame = NSRect.zero
    let controls:(NSWindow,NSButton)? = autoreleasepool {
        delegate.openWindow()
        settle()
        guard let window = delegate.window,let button = window.standardWindowButton(.closeButton) else {return nil}
        check(window.isVisible && button.isEnabled,"Independent window opens with an enabled native close button")
        latest.cpu = 42
        delegate.acceptSnapshot(latest)
        check(snapshotPublications == 1 && delegate.model.snapshot.cpu == 42,"Visible monitors publish the latest sampled metrics")
        initialWindowHost = window.contentViewController
        initialWindowView = window.contentView
        initialWindowFrame = window.frame
        print("Close action: \(button.action.map(NSStringFromSelector) ?? "nil"), target: \(String(describing:button.target)), delegate: \(String(describing:window.delegate))")
        button.performClick(nil)
        settle()
        check(!window.isVisible,"Native red close button dismisses independent window")
        check(window.contentViewController == nil,"Native close releases the independent window dashboard host")
        return (window,button)
    }
    guard let (window,button) = controls else {print("FAIL Native close button unavailable");return 1}
    settle()
    check(initialWindowHost == nil && initialWindowView == nil,"Native close deallocates the old dashboard controller and hosting view")
    delegate.openWindow()
    settle()
    check(delegate.window === window && window.isVisible,"Independent window reopens after native close")
    check(window.contentViewController != nil && delegate.model.snapshot.cpu == 42,"Reopening rebuilds the host from the current snapshot")
    check(window.frame == initialWindowFrame,"Reopening preserves the independent window size and position")
    print("Close geometry: button \(button.frame), window point \(button.convert(NSPoint(x:button.bounds.midX,y:button.bounds.midY),to:nil)), content \(String(describing:window.contentView?.bounds))")
    // Native titlebar hit testing is checked separately through the desktop UI.
    // Keep the automated control test independent of synthesized pointer state.
    delegate.model.section = "settings"
    settle()
    check(button.target === delegate && button.action == #selector(AppDelegate.closeIndependentWindow),"Red close button retains its explicit owner after SwiftUI updates")
    button.performClick(nil)
    settle()
    check(!window.isVisible,"Red close button dismisses after content updates and reopen")
    _ = delegate.applicationShouldHandleReopen(app,hasVisibleWindows:false)
    settle()
    check(delegate.window === window && window.isVisible,"Application reopen restores the closed window")
    window.performClose(nil)
    settle()
    check(!window.isVisible,"Window performClose dismisses independent window")
    check(window.contentViewController == nil,"Window performClose releases its SwiftUI host")
    check(!delegate.applicationShouldTerminateAfterLastWindowClosed(app),"Closing last window keeps the menu bar app running")

    let model = delegate.model
    check(model.appAppearance == .system,"Theme defaults to following system")
    let configuration = model.configuration
    let initialAppAppearance = app.appearance
    var configurationChanges = 0
    model.onConfigurationChange = {_ in configurationChanges += 1}
    delegate.openWindow()
    delegate.openFloating()
    delegate.popover.contentViewController = NSHostingController(rootView:Dashboard(model:model))
    guard let floating = delegate.floating else {print("FAIL Floating window unavailable");return 1}
    // Popover must be shown to validate the appearance of its native window.
    delegate.popover.behavior = .applicationDefined
    delegate.popover.animates = false
    delegate.popover.contentSize = NSSize(width:960,height:700)
    delegate.popover.show(relativeTo:window.contentView!.bounds,of:window.contentView!,preferredEdge:.minY)
    defer {delegate.popover.close();app.appearance = initialAppAppearance}
    func matches(_ view:NSView?,_ name:NSAppearance.Name) -> Bool {
        view?.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua]) == name
    }
    func capture(_ view:NSView?,_ name:String) {
        guard let path = ProcessInfo.processInfo.environment["PULSEBAR_TEST_SCREENSHOTS"] else {return}
        do {
            let folder = URL(fileURLWithPath:path,isDirectory:true)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            guard let view else {throw NSError(domain:"PulseBar.preview",code:1)}
            view.layoutSubtreeIfNeeded()
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else {throw NSError(domain:"PulseBar.preview",code:2)}
            view.cacheDisplay(in:view.bounds,to:bitmap)
            guard let data = bitmap.representation(using:.png,properties:[:]) else {throw NSError(domain:"PulseBar.preview",code:3)}
            try data.write(to:folder.appendingPathComponent(name+".png"))
            print("PREVIEW \(folder.appendingPathComponent(name+".png").path)")
        } catch {check(false,"Appearance preview: \(error)")}
    }
    for choice in [AppAppearance.dark,.light] {
        model.setAppAppearance(choice)
        settle()
        let name:NSAppearance.Name = choice == .dark ? .darkAqua : .aqua
        check(window.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua]) == name && matches(window.contentView,name),"\(choice.rawValue) theme updates independent titlebar and SwiftUI content")
        check(floating.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua]) == name && matches(floating.contentView,name),"\(choice.rawValue) theme updates floating titlebar and content")
        check(matches(delegate.popover.contentViewController?.view,name) && delegate.popover.appearance?.name == name,"\(choice.rawValue) theme updates visible popover")
        check(MonitorModel(defaults:defaults).appAppearance == choice,"\(choice.rawValue) theme persists across model reload")
        check(app.appearance === initialAppAppearance,"Theme selection preserves global application and status bar appearance")
        if ProcessInfo.processInfo.environment["PULSEBAR_TEST_SCREENSHOTS"] != nil {
            model.section = "settings"
            window.setContentSize(NSSize(width:940,height:700))
            for language in [AppLanguage.english,.simplifiedChinese] {
                model.setAppLanguage(language)
                settle()
                capture(window.contentView,"settings-\(choice.rawValue)-\(language.rawValue)-window-940")
                capture(delegate.popover.contentViewController?.view,"settings-\(choice.rawValue)-\(language.rawValue)-popover-960")
            }
            capture(floating.contentView,"floating-\(choice.rawValue)")
        }
    }
    model.setAppAppearance(.system)
    check(window.appearance == nil && floating.appearance == nil && delegate.popover.appearance == nil && delegate.popover.contentViewController?.view.appearance == nil,"Follow System clears all local appearance overrides")
    for name in [NSAppearance.Name.darkAqua,.aqua] {
        // Test-only stand-in for changing macOS appearance; production never
        // changes NSApp.appearance and can inherit the same native propagation.
        app.appearance = NSAppearance(named:name)
        settle()
        check(matches(window.contentView,name) && matches(floating.contentView,name) && matches(delegate.popover.contentViewController?.view,name),"Follow System inherits runtime \(name.rawValue) changes in all surfaces")
    }
    app.appearance = initialAppAppearance
    check(model.configuration == configuration && configurationChanges == 0,"Theme changes preserve monitoring configuration and sync callbacks")
    defaults.set("unknown",forKey:AppAppearance.preferenceKey)
    check(MonitorModel(defaults:defaults).appAppearance == .system,"Invalid saved theme falls back to system")
    model.setAppLanguage(.english)
    check(AppAppearance.allCases.map { $0.title } == ["Follow System","Black","White"],"Theme options are localized in English")
    model.setAppLanguage(.simplifiedChinese)
    check(AppAppearance.allCases.map { $0.title } == ["跟随系统","黑色","白色"],"Theme options are localized in Chinese")
    delegate.popover.delegate = delegate.popoverCloseDelegate
    delegate.popover.close()
    weak var previousPopoverHost:NSViewController?
    weak var previousPopoverView:NSView?
    autoreleasepool {
        delegate.popover.contentViewController = NSHostingController(rootView:Dashboard(model:model))
        delegate.popover.show(relativeTo:window.contentView!.bounds,of:window.contentView!,preferredEdge:.minY)
        settle()
        previousPopoverHost = delegate.popover.contentViewController
        previousPopoverView = delegate.popover.contentViewController?.view
        delegate.popover.close()
        settle()
    }
    settle()
    check(delegate.popover.contentViewController == nil,"Native popover close releases its dashboard host")
    check(previousPopoverHost == nil && previousPopoverView == nil,"Native popover close deallocates its controller and hosting view")
    floating.setContentSize(NSSize(width:360,height:220))
    settle()
    let previousFloatingFrame = floating.frame
    print("Floating settled pre-close frame: \(previousFloatingFrame)")
    window.close();floating.close()
    settle()
    check(window.contentViewController == nil && floating.contentViewController == nil,"Closing all windows releases both dashboard hosts")
    let publicationsBeforeBackgroundSample = snapshotPublications
    latest.cpu = 63
    delegate.acceptSnapshot(latest)
    check(snapshotPublications == publicationsBeforeBackgroundSample && model.snapshot.cpu == 63,"Closed monitors stay idle while sampling and the status bar remain current")
    print("Floating post-close frame: \(floating.frame)")
    delegate.openFloating()
    print("Floating immediate reopen frame: \(floating.frame)")
    settle()
    print("Floating settled reopen frame: \(floating.frame)")
    check(delegate.floating === floating && floating.contentViewController != nil,"Floating panel reuses its window and rebuilds released content")
    check(floating.frame == previousFloatingFrame,"Reopening preserves the floating panel size and position")
    floating.close()
    delegate.openWindow()
    model.section = "overview"
    latest.memory = 14_000_000_000;latest.memoryTotal = 32_000_000_000
    latest.cpuHistory = (0..<60).map {0.4+0.2*sin(Double($0)/5)}
    latest.memoryHistory = latest.cpuHistory;latest.netHistory = latest.cpuHistory
    delegate.acceptSnapshot(latest)
    settle()
    capture(window.contentView,"memory-fix-overview")
    observation.cancel()
    print(failures == 0 ? "ALL WINDOW TESTS PASSED" : "\(failures) WINDOW TESTS FAILED")
    return failures == 0 ? 0 : 1
}
