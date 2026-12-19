import Foundation

enum AppLanguage:String,CaseIterable,Identifiable {
    case system, english = "en", simplifiedChinese = "zh-Hans"
    var id:String { rawValue }
    var displayName:String {
        switch self {
        case .system:return "跟随系统 / Follow System"
        case .english:return "English"
        case .simplifiedChinese:return "简体中文"
        }
    }
}

/// App-owned text is a stable template. Interpolated user data is never looked
/// up in the catalog, even if it happens to equal a translated UI label.
struct LocalizedText:ExpressibleByStringLiteral,ExpressibleByStringInterpolation,Equatable,Sendable {
    indirect enum Argument:Equatable,Sendable {
        case verbatim(String), localized(LocalizedText)
    }
    let key:String
    let arguments:[Argument]
    private let isVerbatim:Bool
    init(stringLiteral value:String) {key = value;arguments = [];isVerbatim = false}
    init(stringInterpolation value:StringInterpolation) {key = value.key;arguments = value.arguments;isVerbatim = false}
    private init(verbatim value:String) {key = value;arguments = [];isVerbatim = true}
    static func verbatim(_ value:String) -> Self {Self(verbatim:value)}
    struct StringInterpolation:StringInterpolationProtocol {
        var key = ""
        var arguments:[Argument] = []
        init(literalCapacity:Int,interpolationCount:Int) {key.reserveCapacity(literalCapacity);arguments.reserveCapacity(interpolationCount)}
        mutating func appendLiteral(_ literal:String) {key += literal}
        mutating func appendInterpolation(_ value:LocalizedText) {key += "{\(arguments.count)}";arguments.append(.localized(value))}
        mutating func appendInterpolation<T>(_ value:T) {key += "{\(arguments.count)}";arguments.append(.verbatim(String(describing:value)))}
    }
    func resolved(language:AppLanguage) -> String {
        if isVerbatim {return key}
        let template = language == .simplifiedChinese ? key : (L10n.english[key] ?? key)
        return L10n.format(template,arguments:arguments.map {
            switch $0 {case .verbatim(let value):return value;case .localized(let text):return text.resolved(language:language)}
        })
    }
}

enum L10n {
    static let preferenceKey = "PulseBar.language"
    private static let lock = NSLock()
    private static var selection:AppLanguage = .system
    static var language:AppLanguage {lock.lock();defer {lock.unlock()};return selection}
    static func setLanguage(_ language:AppLanguage) {lock.lock();selection = language;lock.unlock()}
    static func resolve(_ language:AppLanguage,preferredLanguages:[String] = Locale.preferredLanguages) -> AppLanguage {
        guard language == .system else {return language}
        for identifier in preferredLanguages {
            let code = identifier.lowercased().replacingOccurrences(of:"_",with:"-")
            if code == "zh" || code.hasPrefix("zh-") {return .simplifiedChinese}
            if code == "en" || code.hasPrefix("en-") {return .english}
        }
        return .english
    }
    static var resolvedLanguage:AppLanguage {resolve(language)}
    static var locale:Locale {Locale(identifier:resolvedLanguage == .simplifiedChinese ? "zh_Hans" : "en_US")}
    static let catalogs = [LocalizationCore.english,LocalizationUI.english,LocalizationMonitoring.english,
                           LocalizationEvents.english,LocalizationProcesses.english]
    static let english = catalogs.reduce(into:[String:String]()) {result,catalog in
        for (key,value) in catalog {result[key] = value}
    }
    private static let placeholder = try! NSRegularExpression(pattern:#"\{([0-9]+)\}"#)
    static func placeholderIndices(_ template:String) -> [Int] {
        let string = template as NSString
        return placeholder.matches(in:template,range:NSRange(location:0,length:string.length)).compactMap {Int(string.substring(with:$0.range(at:1)))}
    }
    static func format(_ template:String,arguments:[String]) -> String {
        let result = NSMutableString(string:template)
        let matches = placeholder.matches(in:template,range:NSRange(location:0,length:result.length))
        // Replace from the end once: braces and percent signs in user content
        // are opaque, never a new format string or recursive substitution.
        for match in matches.reversed() {
            let index = Int((template as NSString).substring(with:match.range(at:1)))!
            if arguments.indices.contains(index) {result.replaceCharacters(in:match.range,with:arguments[index])}
        }
        return result as String
    }
}

func L(_ text:LocalizedText) -> String {text.resolved(language:L10n.resolvedLanguage)}

struct AppLocalizationError:LocalizedError {
    let message:LocalizedText
    var errorDescription:String? {L(message)}
}
func localizedErrorText(_ error:Error) -> LocalizedText {
    (error as? AppLocalizationError)?.message ?? .verbatim(error.localizedDescription)
}
