import AppKit
import SwiftUI

func runPopoverSelfTests() -> Int32 {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.finishLaunching()
    let suite = "PulseBar.popover-tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let delegate = AppDelegate(defaults:defaults,statusItemAutosaveEnabled:false)
    let first = NSStatusBar.system.statusItem(withLength: 70)
    let second = NSStatusBar.system.statusItem(withLength: 70)
    defer {
        delegate.closePopover()
        delegate.window?.close()
        for item in delegate.items.values { NSStatusBar.system.removeStatusItem(item) }
        NSStatusBar.system.removeStatusItem(first)
        NSStatusBar.system.removeStatusItem(second)
    }
    first.button?.title = "PB test 1"
    second.button?.title = "PB test 2"
    for item in [first,second] {
        item.button?.target = delegate
        item.button?.action = #selector(AppDelegate.togglePopover(_:))
        item.button?.sendAction(on:[.leftMouseDown,.rightMouseUp])
    }
    delegate.items = ["first": first, "second": second]
    delegate.itemOrder = ["first", "second"]
    delegate.activeItem = first
    let content = NSViewController()
    content.view = NSView(frame: NSRect(x: 0, y: 0, width: 160, height: 80))
    delegate.popover.contentViewController = content
    delegate.popover.contentSize = content.view.frame.size
    delegate.popover.behavior = .applicationDefined
    delegate.popover.animates = false

    delegate.popover.delegate = delegate.popoverCloseDelegate
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    var failures = 0
    func check(_ ok: @autoclosure () -> Bool, _ name: String) {
        if ok() { print("PASS \(name)") } else { print("FAIL \(name)"); failures += 1 }
    }
    guard let firstButton = first.button, let secondButton = second.button,
          let firstWindow = firstButton.window, let secondWindow = secondButton.window else {
        print("FAIL Native status buttons unavailable")
        return 1
    }
    func center(_ button: NSStatusBarButton) -> NSPoint {
        let rect = button.window!.convertToScreen(button.convert(button.bounds, to: nil))
        return NSPoint(x: rect.midX, y: rect.midY)
    }
    // Deliver a real NSStatusBarButton mouse-down, with its matching mouse-up
    // queued through AppKit. This exercises control tracking, not sendAction.
    @discardableResult
    func statusAction(_ button:NSStatusBarButton, hold:Double = 0) -> Bool {
        guard let window = button.window else { return false }
        let point = button.convert(NSPoint(x:button.bounds.midX,y:button.bounds.midY),to:nil)
        func event(_ type:NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                               windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:0)!
        }
        let wasShown = delegate.popover.isShown || delegate.pendingPopoverReanchor
        var changedWhileHeld = hold == 0
        if hold > 0 {
            DispatchQueue.main.asyncAfter(deadline:.now()+hold/2) {
                changedWhileHeld = delegate.popover.isShown != wasShown
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+hold) { app.postEvent(event(.leftMouseUp),atStart:false) }
        } else { app.postEvent(event(.leftMouseUp),atStart:false) }
        app.sendEvent(event(.leftMouseDown))
        RunLoop.current.run(until:Date().addingTimeInterval(max(0.02,hold+0.02)))
        return changedWhileHeld
    }
    check(firstWindow.isVisible && secondWindow.isVisible && firstButton.bounds.width > 0,
          "Native status items have visible screen geometry")

    // Register the temporary popover with AppKit before injecting control
    // tracking events. A just-created accessory app's first synthesized click
    // can arrive before its status windows finish launch-time activation.
    delegate.showPopover()
    delegate.closePopover()
    delegate.popover.contentViewController = content
    RunLoop.current.run(until:Date().addingTimeInterval(0.1))

    check(statusAction(firstButton,hold:0.2) && delegate.popover.isShown,
          "Native held mouse-down opens without waiting for mouse-up")
    check(statusAction(firstButton,hold:0.2) && !delegate.popover.isShown,
          "Native held mouse-down closes without waiting for mouse-up")
    for _ in 0..<3 {
        _ = statusAction(firstButton)
        check(delegate.popover.isShown,"Rapid native click opens")
        _ = statusAction(secondButton)
        check(!delegate.popover.isShown && delegate.activeItem === second,"Rapid other-item click closes once")
    }
    delegate.showPopover()
    delegate.popoverCloseDelegate.mouseDown(at:center(firstButton),in:firstWindow)
    check(delegate.popover.isShown,"Outside-click monitor leaves every status button to its own action")
    _ = statusAction(firstButton)
    check(!delegate.popover.isShown,"Status click closes after monitor sees mouse-down")
    delegate.showPopover()
    if let contentWindow = delegate.popover.contentViewController?.view.window {
        delegate.popoverCloseDelegate.mouseDown(at:NSPoint(x:contentWindow.frame.midX,y:contentWindow.frame.midY),in:contentWindow)
    }
    check(delegate.popover.isShown,"Clicks inside the popover preserve presentation")
    // A queued status event can retain coordinates outside the button's new
    // bounds after a live width/layout update. Its destination window remains
    // authoritative: the monitor must not close before the button toggles.
    delegate.showPopover()
    let staleStatusEvent = NSEvent.mouseEvent(with:.leftMouseDown,
        location:NSPoint(x:firstButton.bounds.maxX+200,y:2),modifierFlags:[],
        timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:firstWindow.windowNumber,
        context:nil,eventNumber:41,clickCount:1,pressure:0)!
    _ = delegate.popoverCloseDelegate.handleLocalEvent(staleStatusEvent)
    check(delegate.popover.isShown,"Status window identity survives stale click coordinates")
    statusAction(firstButton)
    check(!delegate.popover.isShown,"Layout change cannot close then reopen on one status click")
    delegate.showPopover()
    let outside = NSPoint(x:-10000,y:-10000)
    delegate.popoverCloseDelegate.mouseDown(at:outside,in:nil)
    check(!delegate.popover.isShown,"Outside mouse-down closes application-defined popover")
    func windowlessClick(_ point:NSPoint) -> NSEvent {
        NSEvent.mouseEvent(with:.leftMouseDown,location:point,modifierFlags:[],
            timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:0,context:nil,
            eventNumber:42,clickCount:1,pressure:0)!
    }
    delegate.showPopover()
    delegate.popoverCloseDelegate.handleGlobalEvent(windowlessClick(center(firstButton)))
    check(delegate.popover.isShown,"Global status click uses recorded event coordinates")
    delegate.popoverCloseDelegate.handleGlobalEvent(windowlessClick(outside))
    check(!delegate.popover.isShown,"Global outside click ignores current pointer position")
    delegate.showPopover()
    _ = delegate.popoverCloseDelegate.handleLocalEvent(windowlessClick(center(firstButton)))
    check(delegate.popover.isShown,"Windowless local status click uses recorded coordinates")
    _ = delegate.popoverCloseDelegate.handleLocalEvent(windowlessClick(outside))
    check(!delegate.popover.isShown,"Windowless local outside click closes")
    delegate.showPopover()
    let escape = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                                  windowNumber:delegate.popover.contentViewController?.view.window?.windowNumber ?? 0,
                                  context:nil,characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53)!
    check(delegate.popoverCloseDelegate.handleLocalEvent(escape) == nil && !delegate.popover.isShown,
          "Escape monitor consumes key and closes popover")
    delegate.showPopover()
    delegate.applicationDidResignActive(Notification(name:NSApplication.didResignActiveNotification))
    check(delegate.popover.isShown,"Menu-host deactivation preserves status-click intent")
    _ = statusAction(firstButton)
    check(!delegate.popover.isShown,"Forwarded status click closes after deactivation instead of reopening")
    _ = statusAction(firstButton)
    check(delegate.popover.isShown,"Following status click opens normally without a stale suppression flag")
    delegate.workspaceApplicationActivated(pid:getpid(),policy:.regular)
    check(delegate.popover.isShown,"Own application activation preserves popover")
    delegate.workspaceApplicationActivated(pid:getpid()+1,policy:.accessory)
    check(delegate.popover.isShown,"Menu-host activation does not close before forwarded click")
    delegate.workspaceApplicationActivated(pid:getpid()+1,policy:.regular)
    check(!delegate.popover.isShown,"Switching to another regular application closes popover")
    _ = statusAction(firstButton)
    check(delegate.popover.isShown,"Status item reopens after switching applications")
    delegate.closePopover()

    // Exercise the actual SwiftUI content and AppKit menu action rather than
    // assuming an empty NSView behaves like the dashboard's configuration page.
    delegate.popover.contentViewController = NSHostingController(rootView:Dashboard(model:delegate.model))
    delegate.popover.contentSize = NSSize(width:960,height:700)
    delegate.popover.animates = false
    let dashboardStart = ProcessInfo.processInfo.systemUptime
    delegate.showPopover()
    print(String(format:"Dashboard initial show: %.1f ms",(ProcessInfo.processInfo.systemUptime-dashboardStart)*1000))
    let settingsMenu = NSMenu()
    let settingsItem = settingsMenu.addItem(withTitle:"Configure status bar",action:#selector(AppDelegate.showSettings),keyEquivalent:"")
    settingsItem.target = delegate
    settingsMenu.performActionForItem(at:0)
    RunLoop.current.run(until:Date().addingTimeInterval(0.3))
    check(delegate.model.section == "settings" && delegate.popover.isShown,
          "Native menu configuration action shows SwiftUI settings")
    delegate.popoverCloseDelegate.mouseDown(at:center(firstButton),in:firstWindow)
    check(delegate.popover.isShown,"Menu configuration status click remains owned by button")
    statusAction(firstButton)
    check(!delegate.popover.isShown,"Status button action closes after native menu configuration")
    RunLoop.current.run(until:Date().addingTimeInterval(0.3))
    statusAction(firstButton)
    check(delegate.popover.isShown,"Status button action reopens SwiftUI settings")
    delegate.model.section = "overview"
    delegate.model.section = "settings"
    RunLoop.current.run(until:Date().addingTimeInterval(0.1))
    statusAction(firstButton)
    check(!delegate.popover.isShown,"Status button action closes after dashboard section selection")
    RunLoop.current.run(until:Date().addingTimeInterval(0.3))

    // A rebuild schedules reanchoring on the main queue. Closing on the new
    // status button before that block runs must cancel the pending reopen.
    for item in delegate.items.values { NSStatusBar.system.removeStatusItem(item) }
    delegate.items = [:];delegate.itemOrder = [];delegate.activeItem = nil
    delegate.updateStatusItems()
    RunLoop.current.run(until:Date().addingTimeInterval(0.3))
    delegate.showSettings()
    check(delegate.popover.isShown,"Configuration opens before status-item rebuild")
    delegate.model.onConfigurationChange = { [weak delegate] _ in delegate?.updateStatusItems() }
    delegate.model.configuration.combinedItems = false
    check(delegate.pendingPopoverReanchor,"Split-item rebuild preserves pending presentation")
    if let button = delegate.items[delegate.itemOrder.first ?? ""]?.button {
        // Its window is not laid out yet, so an actual user click cannot reach
        // it. Exercise cancellation before AppKit's pending update explicitly.
        delegate.togglePopover(button)
    }
    RunLoop.current.run(until:Date().addingTimeInterval(0.3))
    check(!delegate.popover.isShown,"Status button close cancels pending split-item reanchor")
    if let button = delegate.activeItem?.button { statusAction(button) }
    check(delegate.popover.isShown,"Split status item reopens settings on following action")
    delegate.model.configuration.combinedItems = true
    RunLoop.current.run(until:Date().addingTimeInterval(0.3))
    app.updateWindows()
    check(delegate.popover.isShown && delegate.itemOrder == ["combined"],
          "Merged status item reanchors the open settings popover")
    delegate.model.configuration.combinedItems = false
    delegate.model.configuration.combinedItems = true
    delegate.closePopover()
    RunLoop.current.run(until:Date().addingTimeInterval(0.3))
    check(!delegate.popover.isShown && !delegate.pendingPopoverReanchor,
          "Explicit close invalidates consecutive pending rebuild requests")
    print(failures == 0 ? "ALL POPOVER TESTS PASSED" : "\(failures) POPOVER TESTS FAILED")
    return failures == 0 ? 0 : 1
}
