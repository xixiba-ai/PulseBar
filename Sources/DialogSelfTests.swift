import AppKit
import SwiftUI

/// Reproduces the process-detail path without signals, history deletion, file
/// writes, or the user's defaults. Every dialog must return without a modal loop.
func runDialogSelfTests() -> Int32 {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.finishLaunching()
    let suite = "PulseBar.dialog-tests."+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    let delegate = AppDelegate(defaults:defaults,statusItemAutosaveEnabled:false)
    let model = delegate.model
    var failures = 0
    func settle() {RunLoop.current.run(until:Date().addingTimeInterval(0.15))}
    func check(_ ok:Bool,_ name:String) {print("\(ok ? "PASS" : "FAIL") \(name)");if !ok {failures += 1}}
    func descendants(_ view:NSView) -> [NSView] {[view]+view.subviews.flatMap(descendants)}
    func cancel(_ parent:NSWindow) {DashboardDialogs.cancelSheets(in:parent);settle()}
    defer {
        delegate.closePopover();delegate.window?.close()
        for item in delegate.items.values {NSStatusBar.system.removeStatusItem(item)}
        defaults.removePersistentDomain(forName:suite)
    }
    delegate.popover.behavior = .applicationDefined
    delegate.popover.delegate = delegate.popoverCloseDelegate
    delegate.popover.animates = false
    delegate.updateStatusItems();app.updateWindows();settle()
    delegate.showPopover();settle()
    guard let parent = delegate.popover.contentViewController?.view.window,
          let content = delegate.popover.contentViewController?.view,
          let table = descendants(content).compactMap({$0 as? NSTableView}).first else {
        print("FAIL Dashboard process table unavailable");return 1
    }
    var raw = PBProcess();_ = pb_process(getpid(),&raw)
    let row = ProcessRow(raw:raw,name:"Dialog regression",identity:Identity(raw),fallbackCPU:false,fallbackMemory:false,
        cpu:1,gpu:nil,memory:1024,upload:nil,download:nil,read:nil,write:nil)
    var snapshot = Snapshot();snapshot.rows = [row]
    model.accept(snapshot);model.selectedPID = row.id;settle()
    if let action = table.doubleAction {
        check(app.sendAction(action,to:table.target,from:table),"Native process-table double action is delivered")
    } else {check(false,"Native process-table double action is configured")}
    settle()
    let detail = parent.attachedSheet
    check(detail != nil && detail?.sheetParent === parent && app.modalWindow == nil,
        "Process details attach to the popover without blocking the application")
    delegate.popoverCloseDelegate.mouseDown(at:NSPoint(x:-10000,y:-10000),in:nil)
    check(delegate.popover.isShown && parent.attachedSheet === detail,"Outside clicks cannot hide a dialog's popover parent")
    delegate.workspaceApplicationActivated(pid:getpid()+1,policy:.regular)
    check(delegate.popover.isShown && parent.attachedSheet === detail,"Application switching preserves an answerable sheet")
    if let button = delegate.activeItem?.button {delegate.togglePopover(button)}
    check(delegate.popover.isShown && parent.attachedSheet === detail,"Status toggle brings the existing sheet forward")
    if let sheet = detail,let button = sheet.contentView.flatMap({descendants($0).compactMap {$0 as? NSButton}.first {$0.title == L("关闭")}}) {
        button.performClick(nil);settle()
    } else {check(false,"Details have a native Close button");cancel(parent)}
    check(parent.attachedSheet == nil && app.modalWindow == nil,"Closing process details clears sheet ownership and modal state")
    if let tabs = descendants(content).compactMap({$0 as? NSSegmentedControl}).first {
        tabs.selectedSegment = tabs.segmentCount-1
        _ = tabs.sendAction(tabs.action,to:tabs.target);settle()
        check(model.section == "settings","Dashboard native page action works after closing process details")
    } else {check(false,"Dashboard page picker is available")}
    model.help();settle()
    check(parent.attachedSheet?.sheetParent === parent && app.modalWindow == nil,"Help uses a nonblocking owned sheet")
    let help = parent.attachedSheet
    model.help();settle()
    check(parent.attachedSheet === help,"Repeated actions reuse the active sheet instead of stacking dialogs")
    cancel(parent)
    let firstAlert = NSAlert(),nextAlert = NSAlert()
    firstAlert.messageText = "First sheet";nextAlert.messageText = "Follow-up sheet"
    model.dialogs.present(firstAlert) { _ in model.dialogs.present(nextAlert) }
    parent.endSheet(firstAlert.window,returnCode:.alertSecondButtonReturn);settle()
    check(parent.attachedSheet === nextAlert.window && app.modalWindow == nil,
        "A completed confirmation can present its follow-up error sheet")
    cancel(parent)
    for (name,action) in [("Settings export",{model.exportSettings()}),("Settings import",{model.importSettings()}),
                          ("Sync folder",{model.chooseSyncFolder()}),("History export",{model.exportHistory()})] {
        action();settle()
        check(parent.attachedSheet is NSSavePanel && parent.attachedSheet?.sheetParent === parent && app.modalWindow == nil,
            name+" uses an owned asynchronous file sheet")
        cancel(parent)
    }
    let oldNotice = model.notice
    model.clearHistory();settle()
    check(parent.attachedSheet != nil && app.modalWindow == nil,"History deletion still requires a confirmation sheet")
    cancel(parent)
    check(model.notice == oldNotice,"Cancelling history deletion performs no deletion action")
    // A deliberately invalid identity is never signalled: only cancellation is tested.
    raw.pid = Int32.max;raw.uid = getuid();raw.identity_ok = 1;raw.flags = 0
    let cancellable = ProcessRow(raw:raw,name:"Cancel only",identity:Identity(raw),fallbackCPU:false,fallbackMemory:false,
        cpu:nil,gpu:nil,memory:nil,upload:nil,download:nil,read:nil,write:nil)
    snapshot.rows = [cancellable];model.accept(snapshot);model.selectedPID = cancellable.id
    for force in [false,true] {
        model.terminate(force:force);settle()
        check(parent.attachedSheet != nil && app.modalWindow == nil,"\(force ? "Force quit" : "Terminate") retains asynchronous confirmation")
        cancel(parent)
    }
    model.clearHistory();settle()
    let closingSheet = parent.attachedSheet
    delegate.closePopover();settle()
    check(!delegate.popover.isShown && parent.attachedSheet == nil && closingSheet?.isVisible == false && app.modalWindow == nil && model.notice == oldNotice,
        "Explicit popover close cancels its sheet and leaves no invisible blocker")
    delegate.openWindow();settle()
    model.help();settle()
    if let window = delegate.window {
        let sheet = window.attachedSheet
        check(sheet?.sheetParent === window,"Independent-window dialogs attach to their own monitor")
        delegate.closeIndependentWindow();settle()
        check(window.attachedSheet == nil && sheet?.isVisible == false && app.modalWindow == nil,
            "Independent-window close cancels its sheet")
    }
    do {
        delegate.showPopover();settle()
        guard let parent = delegate.popover.contentViewController?.view.window else {return 1}
        model.about();settle()
        check(parent.attachedSheet?.sheetParent === parent && app.modalWindow == nil,
            "Dashboard About action uses a visible nonblocking sheet")
        if let sheet = parent.attachedSheet,let button = sheet.contentView.flatMap({descendants($0).compactMap {$0 as? NSButton}.first {$0.title == L("关闭")}}) {
            button.performClick(nil);settle()
        } else {check(false,"About has a native Close button");cancel(parent)}
        model.help();settle()
        check(parent.attachedSheet != nil && app.modalWindow == nil,"Dashboard actions work after closing About")
        cancel(parent)
        let about = PulseBarAbout.alert()
        if let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String,
           let build = Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String {
            check(about.informativeText.contains(version) && about.informativeText.contains(build),"About displays the running bundle version and build")
        } else {check(false,"Test runs inside a versioned app bundle")}
        delegate.closePopover();settle()
        let aboutItem = delegate.statusMenu().items.first {$0.action == #selector(AppDelegate.showAbout)}
        check(aboutItem?.title == L("关于 PulseBar"),"Status menu exposes the localized About action")
        if let aboutItem {check(app.sendAction(aboutItem.action!,to:aboutItem.target,from:aboutItem),"Status menu About action is delivered")}
        settle()
        if let aboutParent = delegate.popover.contentViewController?.view.window {
            check(delegate.popover.isShown && aboutParent.attachedSheet?.sheetParent === aboutParent && app.modalWindow == nil,
                "Status menu About opens a visible parent before attaching its sheet")
            cancel(aboutParent)
            model.help();settle()
            check(aboutParent.attachedSheet != nil && app.modalWindow == nil,"Status menu About leaves dashboard actions usable after closing")
            cancel(aboutParent)
        } else {check(false,"Status menu About creates a visible dashboard")}
    }
    print(failures == 0 ? "ALL DIALOG TESTS PASSED" : "\(failures) DIALOG TESTS FAILED")
    return failures == 0 ? 0 : 1
}
