import Foundation

/// The extension has no App Group and cannot read the app's language preference.
/// Resolve the first supported system language independently of the main app.
enum WidgetLanguage {
    case simplifiedChinese, english
    static func resolve(_ preferredLanguages: [String]) -> WidgetLanguage {
        for identifier in preferredLanguages {
            let language = identifier.lowercased().replacingOccurrences(of: "_", with: "-")
            if language == "zh" || language.hasPrefix("zh-") { return .simplifiedChinese }
            if language == "en" || language.hasPrefix("en-") { return .english }
        }
        return .english
    }
    static var current: WidgetLanguage { resolve(Locale.preferredLanguages) }
}

struct WidgetLocalizedText: ExpressibleByStringLiteral, ExpressibleByStringInterpolation {
    let key: String
    let arguments: [String]
    init(stringLiteral value: String) { key = value; arguments = [] }
    init(stringInterpolation: StringInterpolation) {
        key = stringInterpolation.key; arguments = stringInterpolation.arguments
    }
    struct StringInterpolation: StringInterpolationProtocol {
        var key = ""
        var arguments: [String] = []
        init(literalCapacity: Int, interpolationCount: Int) {
            key.reserveCapacity(literalCapacity)
            arguments.reserveCapacity(interpolationCount)
        }
        mutating func appendLiteral(_ value: String) { key += value }
        mutating func appendInterpolation<T>(_ value: T) {
            key += "{\(arguments.count)}"
            arguments.append(String(describing: value))
        }
    }
}

func WL(_ text: WidgetLocalizedText) -> String {
    let template = WidgetLanguage.current == .english ? WidgetLocalization.english[text.key] ?? text.key : text.key
    // Parse the original template once, so device/metric arguments containing
    // braces are preserved instead of being interpreted as another placeholder.
    var result = "", index = template.startIndex
    while index < template.endIndex {
        if template[index] == "{", let end = template[index...].firstIndex(of: "}"),
           let number = Int(template[template.index(after: index)..<end]), text.arguments.indices.contains(number) {
            result += text.arguments[number]
            index = template.index(after: end)
        } else {
            result.append(template[index])
            index = template.index(after: index)
        }
    }
    return result
}

private enum WidgetLocalization {
    static let english: [String: String] = [
        "系统概览": "System overview",
        "内存": "Memory",
        "存储": "Storage",
        "网络": "Network",
        "电池": "Battery",
        "等待系统采样": "Waiting for system sample",
        "采样": "Sampled",
        "不可用": "Unavailable",
        "无电池": "No battery",
        "系统按需刷新": "Refreshed by the system",
        "所有核心 · 0.3秒采样": "All cores · 0.3-second sample",
        "系统未提供读数": "System reading unavailable",
        "Data 卷可用空间": "Available space on the Data volume",
        "↑{0} · 短时采样": "↑{0} · Short sample",
        "使用外接电源的 Mac": "Mac using external power",
        "正在充电": "Charging",
        "未充电": "Not charging",
        "真实系统快照。由 macOS 按需刷新，显示上次采样时间。": "Live system snapshots. Refreshed as needed by macOS, with the last sample time shown.",
    ]
}
