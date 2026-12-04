import AppKit

/// Dashboard dialogs must stay attached to the monitor that opened them. An
/// application-modal alert can otherwise remain behind a toggled popover and
/// silently block every control in the application.
final class DashboardDialogs {
    var parentWindow:(() -> NSWindow?)?

    private func parent(_ source:NSWindow?) -> NSWindow? {
        guard let window = source ?? parentWindow?(),window.isVisible else {return nil}
        if Self.bringSheetForward(in:window) {return nil}
        return window
    }

    @discardableResult
    func present(_ alert:NSAlert,from source:NSWindow? = nil,completion:@escaping (NSApplication.ModalResponse) -> Void = {_ in}) -> Bool {
        guard let window = parent(source) else {return false}
        NSApp.activate(ignoringOtherApps:true)
        alert.beginSheetModal(for:window) { response in
            // AppKit may invoke the callback while the departing sheet is
            // still attached. Let it detach before a follow-up error dialog
            // (or a configuration-driven popover rebuild) is presented.
            DispatchQueue.main.async {completion(response)}
        }
        return true
    }

    @discardableResult
    func present(_ panel:NSSavePanel,from source:NSWindow? = nil,completion:@escaping (NSApplication.ModalResponse) -> Void) -> Bool {
        guard let window = parent(source) else {return false}
        NSApp.activate(ignoringOtherApps:true)
        panel.beginSheetModal(for:window) { response in
            DispatchQueue.main.async {completion(response)}
        }
        return true
    }

    @discardableResult
    static func bringSheetForward(in window:NSWindow?) -> Bool {
        guard let window,let sheet = window.attachedSheet else {return false}
        NSApp.activate(ignoringOtherApps:true)
        window.orderFront(nil)
        sheet.makeKeyAndOrderFront(nil)
        return true
    }

    static func cancelSheets(in window:NSWindow?) {
        guard let window,let sheet = window.attachedSheet else {return}
        cancelSheets(in:sheet)
        window.endSheet(sheet,returnCode:.cancel)
        sheet.orderOut(nil)
    }
}
