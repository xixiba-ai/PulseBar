import AppKit
import SwiftUI

func runLocalizationSelfTests() -> Int32 {
    let previous = L10n.language
    defer {L10n.setLanguage(previous)}
    let suite = "PulseBar.localization-test." + UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer {defaults.removePersistentDomain(forName:suite)}
    var failures = 0
    func check(_ value:Bool,_ name:String) {print("\(value ? "PASS" : "FAIL") \(name)");if !value {failures += 1}}
    check(L10n.resolve(.system,preferredLanguages:["fr-FR","zh-TW","en-US"]) == .simplifiedChinese,"Follow first supported system language")
    check(L10n.resolve(.system,preferredLanguages:["en-GB","zh-Hans"]) == .english,"English system preference")
    check(L10n.resolve(.system,preferredLanguages:["fr-FR","ja-JP"]) == .english,"Unsupported languages fall back to English")
    check(L10n.resolve(.simplifiedChinese,preferredLanguages:["en-US"]) == .simplifiedChinese,"Explicit choice overrides system")
    var values:[String:String] = [:],conflicts:[String] = [],invalid:[String] = []
    for catalog in L10n.catalogs {
        for (key,value) in catalog {
            if let old = values[key],old != value {conflicts.append(key)}
            values[key] = value
            if value.isEmpty || L10n.placeholderIndices(key).sorted() != L10n.placeholderIndices(value).sorted() {invalid.append(key)}
        }
    }
    check(conflicts.isEmpty,"Translation domains agree on shared keys: \(conflicts)")
    check(invalid.isEmpty,"All \(values.count) translations preserve placeholders: \(invalid)")
    func hasIdeographs(_ text:String) -> Bool {text.unicodeScalars.contains {(0x3400...0x9fff).contains($0.value) || (0xf900...0xfaff).contains($0.value)}}
    check(values.values.allSatisfy {!hasIdeographs($0)},"English catalog has no untranslated Chinese ideographs")
    L10n.setLanguage(.english)
    check(Metric.memory.title == "Memory used" && Metric.allCases.allSatisfy {!hasIdeographs($0.title)},"All metric titles available in English")
    let raw = "内存 {0} %@ 100% 😀"
    check(L(LocalizedText.verbatim(raw)) == raw,"Verbatim user content is not translated")
    check(L10n.format("{1} / {0}",arguments:[raw,"second"]) == "second / "+raw,"Placeholder reorder preserves braces and percent signs in content")
    let nested:LocalizedText = "CPU 温度"
    let template:LocalizedText = "\(nested): \(raw)"
    check(L(template) == "CPU temperature: "+raw,"Nested templates translate, user data stays literal")
    L10n.setLanguage(.simplifiedChinese)
    check(L(template) == "CPU 温度: "+raw,"Cached nested templates follow runtime language")
    let reading = SensorReading(id:"test",title:"CPU 温度",group:"传感器",detail:"CPU 温度")
    L10n.setLanguage(.english)
    check(reading.title == "CPU temperature" && reading.detail == "CPU temperature","Cached hardware descriptions follow runtime language")
    L10n.setLanguage(.simplifiedChinese)
    check(reading.title == "CPU 温度" && reading.group == "传感器","Translation preserves sensor identity and raw groups")
    let model = MonitorModel(defaults:defaults)
    var configuration = model.configuration
    configuration.components[0].customLabel = raw
    model.configuration = configuration
    let original = model.configuration
    let originalJSON = try! ConfigurationStore.encode(original)
    var configurationCallbacks = 0,languageCallbacks = 0
    model.onConfigurationChange = {_ in configurationCallbacks += 1}
    model.onLanguageChange = {languageCallbacks += 1}
    model.setAppLanguage(.english)
    check(model.appLanguage == .english && defaults.string(forKey:L10n.preferenceKey) == "en","English choice saved in isolated local preferences")
    check(L("配置状态栏") == "Configure Menu Bar","Native menu labels follow explicit language")
    check(model.configuration == original && configurationCallbacks == 0,"Language switch leaves monitor configuration and sync payload unchanged")
    check((try! ConfigurationStore.encode(model.configuration)) == originalJSON,"Language is excluded from exported configuration")
    check(model.configuration.components[0].customLabel == raw,"Custom status label survives language changes")
    model.setNotice(localizedErrorText(AppLocalizationError(message:"配置文件超过 1 MB")))
    check(model.notice == "Configuration file exceeds 1 MB","App errors use the selected language")
    model.setAppLanguage(.simplifiedChinese)
    check(model.appLanguage == .simplifiedChinese && Metric.memory.title == "已用内存" && languageCallbacks == 2,"Runtime switch triggers native refresh callback")
    check(model.notice == "配置文件超过 1 MB","Cached app error translates after switching")
    let reloaded = MonitorModel(defaults:defaults)
    check(reloaded.appLanguage == .simplifiedChinese,"Relaunch restores explicit language")
    defaults.set("invalid-language",forKey:L10n.preferenceKey)
    let invalidModel = MonitorModel(defaults:defaults)
    check(invalidModel.appLanguage == .system,"Invalid saved language safely follows system")
    let decoded = try! ConfigurationStore.decode(originalJSON)
    check(decoded == original,"Existing exported settings remain compatible")
    print(failures == 0 ? "ALL LOCALIZATION TESTS PASSED" : "\(failures) LOCALIZATION TESTS FAILED")
    return failures == 0 ? 0 : 1
}

/// Render test-only views with isolated preferences and no sampler or user data.
func renderLocalizationPreviews(directory:String) -> Int32 {
    _ = NSApplication.shared
    let previous = L10n.language
    let suite = "PulseBar.localization-preview." + UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer {defaults.removePersistentDomain(forName:suite);L10n.setLanguage(previous)}
    let folder = URL(fileURLWithPath:directory,isDirectory:true)
    do {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let model = MonitorModel(defaults:defaults)
        for language in [AppLanguage.english,.simplifiedChinese] {
            model.setAppLanguage(language)
            for section in ["settings","overview","diagnostics","processes"] {
                model.section = section
                let host = NSHostingView(rootView:Dashboard(model:model))
                host.frame = NSRect(x:0,y:0,width:1040,height:760)
                let window = NSWindow(contentRect:host.frame,styleMask:[.borderless],backing:.buffered,defer:false)
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                RunLoop.current.run(until:Date().addingTimeInterval(0.1))
                guard let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds) else {throw NSError(domain:"PulseBar.preview",code:1)}
                host.cacheDisplay(in:host.bounds,to:bitmap)
                guard let png = bitmap.representation(using:.png,properties:[:]) else {throw NSError(domain:"PulseBar.preview",code:2)}
                let file = folder.appendingPathComponent("\(section)-\(language.rawValue).png")
                try png.write(to:file)
                print(file.path)
                window.contentView = nil
            }
        }
        return 0
    } catch {fputs("Preview failed: \(error)\n",stderr);return 1}
}
