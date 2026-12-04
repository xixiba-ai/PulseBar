import AppKit

/// Own dismissal explicitly so AppKit cannot close a transient popover before
/// the status button handles the same click and inadvertently opens it again.
final class StatusPopoverDelegate: NSObject, NSPopoverDelegate {
    let statusItems: () -> [NSStatusItem]
    private let close: () -> Void
    private let didClose: () -> Void
    private var localMonitor: Any?
    private var globalMonitor: Any?
    weak var popover: NSPopover?

    init(statusItems: @escaping () -> [NSStatusItem], close: @escaping () -> Void, didClose: @escaping () -> Void = {}) {
        self.statusItems = statusItems
        self.close = close
        self.didClose = didClose
    }

    func startMonitoring(_ popover: NSPopover) {
        stopMonitoring()
        self.popover = popover
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self else { return event }
            return self.handleLocalEvent(event)
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown]) { [weak self] event in
            // AppKit delivers global-monitor handlers on the main thread.
            self?.handleGlobalEvent(event)
        }
    }

    func handleLocalEvent(_ event:NSEvent) -> NSEvent? {
        guard popover?.isShown == true else { return event }
        if event.type == .keyDown {
            // Let the attached sheet handle Escape/cancel. Closing its parent
            // here would leave the confirmation or file panel hidden.
            if popover?.contentViewController?.view.window?.attachedSheet != nil {return event}
            if event.keyCode == 53 { close(); return nil }
        } else {
            let location = event.window.map { $0.convertPoint(toScreen:event.locationInWindow) } ?? event.locationInWindow
            mouseDown(at:location,in:event.window)
        }
        return event
    }

    func handleGlobalEvent(_ event:NSEvent) {
        // A queued event must use its recorded click location, not the pointer
        // position when the main thread eventually handles it. Windowless
        // NSEvent mouse locations are already in AppKit screen coordinates.
        let location = event.window.map { $0.convertPoint(toScreen:event.locationInWindow) } ?? event.locationInWindow
        mouseDown(at:location,in:event.window)
    }

    func mouseDown(at location:NSPoint, in window:NSWindow?) {
        guard let popover, popover.isShown else { return }
        if popover.contentViewController?.view.window?.attachedSheet != nil {return}
        // Live metric updates can resize/reposition a status item while an
        // event is queued. Its destination window remains authoritative even
        // when its old coordinates no longer hit the button's current bounds.
        if let window, window.isVisible, statusItems().contains(where: {
            guard let button = $0.button,button.isEnabled else {return false}
            return button.window === window
        }) {return}
        // Screen hit testing is the fallback for windowless/global events.
        if statusItems().contains(where: { item in
            guard let button = item.button, let window = button.window,
                  window.isVisible, button.isEnabled else { return false }
            return window.convertToScreen(button.convert(button.bounds,to:nil)).contains(location)
        }) { return }
        if let contentWindow = popover.contentViewController?.view.window {
            var ancestor = window
            while let current = ancestor {
                if current === contentWindow { return }
                ancestor = current.parent ?? current.sheetParent
            }
            if contentWindow.frame.contains(location) { return }
        }
        close()
    }

    func stopMonitoring() {
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil; globalMonitor = nil
    }

    func popoverDidClose(_ notification:Notification) { stopMonitoring(); didClose() }

    deinit { stopMonitoring() }
}
