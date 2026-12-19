import Foundation
import AppKit

enum Metric: String, CaseIterable, Codable, Identifiable {
    case cpu, cpuCores, memory, memoryPercent, memoryPressure, swap, diskUsed, diskFree, upload, download, network, networkActivity, vpn, todayTraffic, sessionTraffic, uptime, gpu, cpuTemperature, gpuTemperature, fan, battery, batteryHealth, bluetooth, label
    var id: String { rawValue }
    var title: String {
        switch self {
        case .cpu:return L("CPU 总使用率"); case .cpuCores:return L("每核心 CPU"); case .memory:return L("已用内存"); case .memoryPercent:return L("内存使用率"); case .memoryPressure:return L("内存压力"); case .swap:return L("交换内存")
        case .diskUsed:return L("磁盘已用"); case .diskFree:return L("磁盘可用"); case .upload:return L("上传速度"); case .download:return L("下载速度"); case .network:return L("上传 / 下载"); case .networkActivity:return L("网络活动"); case .vpn:return L("VPN 状态"); case .todayTraffic:return L("今日流量"); case .sessionTraffic:return L("本次会话流量"); case .uptime:return L("系统运行时间")
        case .gpu:return L("GPU 使用率"); case .cpuTemperature:return L("CPU 温度"); case .gpuTemperature:return L("GPU 温度"); case .fan:return L("风扇转速"); case .battery:return L("电池电量"); case .batteryHealth:return L("电池健康");case .bluetooth:return L("蓝牙设备电量"); case .label:return L("自定义文字")
        }
    }
    var shortLabel: String {
        switch self { case .cpu,.cpuCores:return "CPU"; case .memory,.memoryPercent:return "RAM"; case .memoryPressure:return L("压力"); case .swap:return "SWAP"; case .diskUsed,.diskFree:return "DISK"; case .upload:return "↑"; case .download:return "↓"; case .network,.networkActivity:return "NET"; case .vpn:return "VPN"; case .todayTraffic:return L("今日"); case .sessionTraffic:return L("本次"); case .uptime:return L("运行"); case .gpu:return "GPU"; case .cpuTemperature:return "CPU"; case .gpuTemperature:return "GPU"; case .fan:return "FAN"; case .battery:return L("电池"); case .batteryHealth:return L("健康");case .bluetooth:return "BT"; case .label:return "" }
    }
    var icon: String {
        switch self { case .cpu,.cpuCores:return "cpu"; case .memory,.memoryPercent,.memoryPressure,.swap:return "memorychip"; case .diskUsed,.diskFree:return "internaldrive"; case .upload:return "arrow.up"; case .download:return "arrow.down"; case .network,.networkActivity,.todayTraffic,.sessionTraffic:return "network"; case .vpn:return "lock.shield"; case .uptime:return "clock"; case .gpu:return "display"; case .cpuTemperature,.gpuTemperature:return "thermometer.medium"; case .fan:return "fanblades"; case .battery,.batteryHealth:return "battery.100percent"; case .bluetooth:return "headphones";case .label:return "textformat" }
    }
}
enum ComponentStyle: String, CaseIterable, Codable, Identifiable {
    case text, iconValue, twoLine, sparkline, bars, ring
    var id:String { rawValue }
    var title:String { switch self { case .text:return L("文字");case .iconValue:return L("图标 + 数值");case .twoLine:return L("双行");case .sparkline:return L("折线 + 数值");case .bars:return L("柱形");case .ring:return L("圆环 + 数值") } }
}
enum UnitChoice: String, CaseIterable, Codable, Identifiable {
    case automatic, bytes, kilobytes, megabytes, gigabytes, bits
    var id:String { rawValue }
    var title:String { switch self {case .automatic:return L("自动 (1024)");case .bytes:return "B";case .kilobytes:return "KB";case .megabytes:return "MB";case .gigabytes:return "GB";case .bits:return L("bit / s（网络速度）")} }
}
struct BarComponent: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var metric:Metric = .cpu
    var enabled = true
    var style:ComponentStyle = .iconValue
    var width = 60.0
    var fontSize = 11.0
    var showLabel = false
    var customLabel = ""
    var colorHex = "#22B8A6"
    var automaticColor = false
    var warningColor: String?
    var criticalColor: String?
    var warning = 70.0, critical = 90.0
    var reverseThreshold = false
    var precision = 0
    var unit:UnitChoice = .automatic
    var sensorID = ""
    var volumePath = "/System/Volumes/Data"
    var graphScale = 10_485_760.0
    mutating func validate() {
        width = width.isFinite ? min(240,max(28,width)) : 60
        fontSize = fontSize.isFinite ? min(16,max(8,fontSize)) : 11
        precision = min(3,max(0,precision)); customLabel = String(customLabel.prefix(32))
        if !warning.isFinite { warning = 70 }; if !critical.isFinite { critical = 90 }
        graphScale = graphScale.isFinite ? min(1e12,max(1,graphScale)) : 10_485_760
        if [.label,.vpn,.uptime,.memoryPressure,.todayTraffic,.sessionTraffic].contains(metric) && [.bars,.ring,.sparkline].contains(style) {style = .text}
        if let warningColor, NSColor(hex:warningColor) == nil { self.warningColor = nil }
        if let criticalColor, NSColor(hex:criticalColor) == nil { self.criticalColor = nil }
        if NSColor(hex:colorHex) == nil { colorHex = "#22B8A6" }
    }
}
enum PopupModule: String, CaseIterable, Codable, Identifiable {
    case cpu,memory,network,storage,hardware,battery
    case gpu,cpuTemperature,gpuTemperature,fan,memoryPercent,memoryPressure,swap,diskUsed,diskFree
    case upload,download,networkActivity,vpn,todayTraffic,sessionTraffic,uptime,batteryHealth,bluetooth
    var id:String { rawValue }
    static let summaries:[Self] = [.cpu,.memory,.network,.storage,.hardware,.battery]
    var detailMetric:Metric? { Self.summaries.contains(self) ? nil : Metric(rawValue:rawValue) }
    var title:String {
        switch self {
        case .cpu:return "CPU"
        case .memory:return L("内存")
        case .network:return L("网络")
        case .storage:return L("存储卷")
        case .hardware:return L("硬件传感器")
        case .battery:return L("电池")
        default:return detailMetric?.title ?? rawValue
        }
    }
}
struct AppConfiguration: Codable, Equatable {
    var version = 2
    var combinedItems = true
    var monochrome:Bool? = true // Optional keeps older exported configurations readable.
    var components:[BarComponent] = [BarComponent(metric:.cpu,style:.twoLine,width:34,fontSize:10),BarComponent(metric:.memory,style:.twoLine,width:44,fontSize:10),BarComponent(metric:.network,style:.twoLine,width:64,fontSize:10)]
    var popupModules:[PopupModule] = [.cpu,.memory,.network,.storage]
    var smartSampling: Bool? = true
    var batterySaving: Bool? = true
    var alerts: AnomalyPreferences?
    var layout: MenuBarLayout?
    var fixedBarWidth: Double?
    var sampleInterval = 2.0
    var historyDays = 7
    var graphStyle = "line"
    var graphColor = "#22B8A6"
    var networkInterfaces:[String] = [] // Empty means active physical en* only.
    var launchAtLogin = false
    mutating func validate() {
        alerts?.validate()
        if let width = fixedBarWidth {
            fixedBarWidth = width.isFinite ? min(960, max(80, width.rounded())) : nil
        }
        version = 2; sampleInterval = [1.0,2,5,10].contains(sampleInterval) ? sampleInterval : 2
        historyDays = [1,7,30].contains(historyDays) ? historyDays : 7
        if !["line","area","bars"].contains(graphStyle) { graphStyle = "line" }
        if NSColor(hex:graphColor) == nil { graphColor = "#22B8A6" }
        components = Array(components.prefix(16)); var ids = Set<String>()
        for index in components.indices {
            components[index].validate()
            if !ids.insert(components[index].id).inserted { components[index].id = UUID().uuidString }
        }
        popupModules = popupModules.reduce(into:[]) { if !$0.contains($1) { $0.append($1) } }
        networkInterfaces = Array(Set(networkInterfaces.filter { !$0.isEmpty && $0.count < 32 })).sorted()
    }
    static func preset(_ name:String) -> AppConfiguration {
        var c = AppConfiguration()
        if name == "紧凑" { c.components = [BarComponent(metric:.cpu,style:.text,width:53,showLabel:true),BarComponent(metric:.memoryPercent,style:.text,width:56,showLabel:true,colorHex:"#9B72E8")] }
        if name == "图形" { c.components = [BarComponent(metric:.cpuCores,style:.bars,width:70,automaticColor:true),BarComponent(metric:.memoryPercent,style:.ring,width:66,colorHex:"#9B72E8"),BarComponent(metric:.network,style:.sparkline,width:100,colorHex:"#429CF3")] }
        if name == "硬件" { c.components = [BarComponent(metric:.cpu,style:.ring,width:67,automaticColor:true),BarComponent(metric:.gpu,style:.bars,width:70,colorHex:"#429CF3"),BarComponent(metric:.cpuTemperature,style:.iconValue,width:70,colorHex:"#ED9851",automaticColor:true),BarComponent(metric:.battery,style:.iconValue,width:62,colorHex:"#6DBF6D",automaticColor:true,warning:25,critical:10,reverseThreshold:true)] }
        if name == "网络" { c.components = [BarComponent(metric:.network,style:.twoLine,width:100,colorHex:"#429CF3"),BarComponent(metric:.todayTraffic,style:.text,width:90,showLabel:true,colorHex:"#429CF3"),BarComponent(metric:.vpn,style:.iconValue,width:76,colorHex:"#9B72E8")] }
        if name == "开发" {
            c.components = [
                BarComponent(metric:.cpu,style:.sparkline,width:84,automaticColor:true),
                BarComponent(metric:.memoryPressure,style:.text,width:56,automaticColor:true),
                BarComponent(metric:.gpu,style:.ring,width:64,colorHex:"#429CF3"),
                BarComponent(metric:.network,style:.twoLine,width:76,fontSize:10)
            ]
        }
        if name == "移动办公" {
            c.components = [
                BarComponent(metric:.battery,style:.iconValue,width:64,automaticColor:true,warning:25,critical:10,reverseThreshold:true),
                BarComponent(metric:.network,style:.twoLine,width:72,fontSize:10),
                BarComponent(metric:.vpn,style:.iconValue,width:68)
            ]
        }
        return c
    }
}
extension NSColor {
    convenience init?(hex:String) {
        let text = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard text.count == 6,let value = UInt32(text,radix:16) else { return nil }
        self.init(srgbRed:CGFloat((value>>16)&255)/255,green:CGFloat((value>>8)&255)/255,blue:CGFloat(value&255)/255,alpha:1)
    }
    var hexString:String {
        let c = usingColorSpace(.sRGB) ?? .systemTeal
        return String(format:"#%02X%02X%02X",Int(c.redComponent*255),Int(c.greenComponent*255),Int(c.blueComponent*255))
    }
}
enum ConfigurationStore {
    static let key = "PulseBar.configuration.v2"
    static func load(defaults:UserDefaults = .standard) -> AppConfiguration {
        if let data = defaults.data(forKey:key), var result = try? JSONDecoder().decode(AppConfiguration.self,from:data) { result.validate(); return result }
        return AppConfiguration()
    }
    static func encode(_ c:AppConfiguration) throws -> Data { let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys];return try encoder.encode(c) }
    static func decode(_ data:Data) throws -> AppConfiguration {
        guard data.count <= 1_048_576 else { throw AppLocalizationError(message:"配置文件超过 1 MB") }
        var c = try JSONDecoder().decode(AppConfiguration.self,from:data); c.validate(); return c
    }
    static func save(_ c:AppConfiguration,defaults:UserDefaults = .standard) { if let data = try? encode(c) { defaults.set(data,forKey:key) } }
}

enum MenuBarLayout: String, Codable, CaseIterable {
    case custom, compact, fixed
}

extension AppConfiguration {
    // Preserve component IDs, ordering and editor values across temporary layout changes.
    var displayComponents: [BarComponent] {
        var result = components.filter(\.enabled)
        guard !result.isEmpty else { return [] }
        switch layout ?? .custom {
        case .custom:
            break
        case .compact:
            for i in result.indices {
                let network = result[i].metric == .network
                if result[i].style != .bars { result[i].style = .twoLine }
                result[i].fontSize = min(10, result[i].fontSize)
                result[i].width = min(network ? 68 : 48, result[i].width)
                result[i].showLabel = false
            }
        case .fixed:
            let gaps = Double(result.count - 1) * 2
            let minimum = 28.0
            let space = max(0, (fixedBarWidth ?? 180) - gaps - minimum * Double(result.count))
            let total = result.reduce(0) { $0 + $1.width }
            for i in result.indices {
                result[i].width = minimum + space * result[i].width / total
                if result[i].width < 54 && [.iconValue,.ring,.sparkline].contains(result[i].style) {
                    result[i].style = .twoLine
                }
            }
        }
        return result
    }

    var minimumBarWidth: Double {
        max(80, Double(components.filter(\.enabled).count * 30 - 2))
    }
}
