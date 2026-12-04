import AppKit

/// A local UI preference, independent of the system menu bar's contrast and
/// portable monitoring configuration. A nil appearance inherits system changes.
enum AppAppearance:String,CaseIterable,Identifiable {
    case system, dark, light
    static let preferenceKey = "PulseBar.appearance"
    var id:String {rawValue}
    var title:String {
        switch self {
        case .system:return L("跟随系统")
        case .dark:return L("黑色")
        case .light:return L("白色")
        }
    }
    var appearance:NSAppearance? {
        switch self {
        case .system:return nil
        case .dark:return NSAppearance(named:.darkAqua)
        case .light:return NSAppearance(named:.aqua)
        }
    }
}
