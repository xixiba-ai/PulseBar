import Foundation
import IOKit
import IOKit.ps

/// Store localization templates, not rendered strings, so cached hardware readings
/// respond to language changes without another hardware query.
struct SensorReading: Identifiable, Sendable {
    var id: String
    private var titleText: LocalizedText
    var value: Double?
    private var unitText: LocalizedText
    /// Stable sampler/UI grouping key. Never use the translated label for filtering.
    var group: String
    private var detailText: LocalizedText
    var title: String { L(titleText) }
    var unit: String { L(unitText) }
    var detail: String { L(detailText) }
    var localizedGroup: String {
        switch group {
        case "传感器": return L("传感器")
        case "内存": return L("内存")
        case "网络": return L("网络")
        case "存储": return L("存储")
        case "电池": return L("电池")
        case "蓝牙": return L("蓝牙")
        case "风扇": return L("风扇")
        default: return group
        }
    }
    init(id: String, title: LocalizedText, value: Double? = nil,
         unit: LocalizedText = "", group: String = "传感器", detail: LocalizedText = "") {
        self.id = id; titleText = title; self.value = value
        unitText = unit; self.group = group; detailText = detail
    }
}

struct VolumeReading: Identifiable, Sendable {
    var id: String
    var name: String
    var localizedName: String { path == "/" ? L("启动卷") : name }
    var path: String
    var totalBytes: Double
    var availableBytes: Double
    var isRemovable: Bool
}

struct InterfaceReading: Identifiable, Sendable {
    var id: String
    var name: String
    var address: String
    var isActive: Bool
    var receivedBytes: UInt64
    var sentBytes: UInt64
}

struct AdvancedSnapshot: Sendable {
    var readings: [SensorReading] = []
    var volumes: [VolumeReading] = []
    var interfaces: [InterfaceReading] = []
    /// Percent over the elapsed interval. Empty until two valid samples exist.
    var perCoreCPU: [Double] = []
    var gpuUsage: Double? = nil
    var cpuTemperature: Double? = nil
    var gpuTemperature: Double? = nil
    /// Fastest measured fan. Individual fans remain available in readings.
    var fanRPM: Double? = nil
    /// macOS publishes a category, not a pressure percentage. Intentionally nil.
    var memoryPressure: Double? = nil
    /// Native sysctl category: 1 normal, 2 warning, 4 critical; nil on failure.
    var memoryPressureLevel: Int? = nil
    var batteryHealth: Double? = nil
}

/// Call on the monitor's serial background sampling queue, never the UI thread.
/// No privileged helper, Bluetooth discovery or configuration reads. A narrowly
/// scoped System Information Bluetooth subprocess refreshes asynchronously.
final class AdvancedProvider {
    private var lastCores: [PBHWCore] = []
    private var connection: UInt32 = 0
    private var smcError: UInt32 = 0
    private var lastSMCAttempt = Date.distantPast
    private var keyIndex: UInt32 = 0
    private var keyCount: UInt32 = 0
    private var cpuKeys = Set<String>()
    private var gpuKeys = Set<String>()
    private var fanKeys = Set<String>()
    private var otherTemperatureKeys = Set<String>()
    private var lastDetailsUptime = -Double.infinity
    private var cachedDetails = AdvancedSnapshot()
    private var lastInventoryUptime = -Double.infinity
    private var cachedVolumes: [VolumeReading] = []
    private var cachedBluetooth: [SensorReading] = []
    private var inventoryErrors: [SensorReading] = []
    private var lastBluetoothProfilerUptime = -Double.infinity
    private var bluetoothProfilerPending = false
    private var profilerBluetooth: [SensorReading] = [SensorReading(id: "bluetooth.headphones", title: "耳机电量", unit: "%", group: "蓝牙", detail: "等待系统蓝牙电量缓存首次读取")]
    private let lock = NSLock()

    deinit { pb_hw_smc_close(connection) }

    func sample(hardwareInterval: Double = 0, inventoryInterval: Double = 15, bluetoothInterval: Double = 60) -> AdvancedSnapshot {
        lock.lock()
        defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        var snapshot = AdvancedSnapshot()
        sampleCores(into: &snapshot)
        samplePressure(into: &snapshot)
        sampleInterfaces(into: &snapshot)
        if now - lastDetailsUptime >= hardwareInterval {
            lastDetailsUptime = now
            var details = AdvancedSnapshot()
            sampleGPU(into: &details)
            sampleBattery(into: &details)
            sampleSMC(into: &details)
            cachedDetails = details
        }
        snapshot.readings += cachedDetails.readings
        snapshot.gpuUsage = cachedDetails.gpuUsage
        snapshot.cpuTemperature = cachedDetails.cpuTemperature
        snapshot.gpuTemperature = cachedDetails.gpuTemperature
        snapshot.fanRPM = cachedDetails.fanRPM
        snapshot.batteryHealth = cachedDetails.batteryHealth
        if now - lastInventoryUptime >= inventoryInterval {
            lastInventoryUptime = now
            inventoryErrors = []
            cachedVolumes = sampleVolumes()
            cachedBluetooth = sampleBluetooth()
        }
        snapshot.volumes = cachedVolumes
        requestBluetoothProfilerRefresh(now: now, interval: bluetoothInterval)
        let hid = profilerBluetooth.contains { $0.value != nil } ? cachedBluetooth.filter { $0.id != "bluetooth.battery" } : cachedBluetooth
        snapshot.readings += hid + profilerBluetooth.filter { row in !hid.contains { $0.title == row.title && $0.value != nil } } + inventoryErrors
        return snapshot
    }

    private func sampleCores(into snapshot: inout AdvancedSnapshot) {
        var cores = [PBHWCore](repeating: PBHWCore(), count: 512)
        let count = cores.withUnsafeMutableBufferPointer { pb_hw_cores($0.baseAddress, Int32($0.count)) }
        guard count > 0 else {
            lastCores = []
            snapshot.readings.append(SensorReading(id: "cpu.cores", title: "逐核 CPU 使用率", group: "CPU", detail: "无法读取内核逐核统计（host_processor_info：\(count)）"))
            return
        }
        cores = Array(cores.prefix(Int(count)))
        if lastCores.count == cores.count {
            var values: [Double] = []
            for (index, core) in cores.enumerated() {
                let old = lastCores[index]
                // The kernel exports 32-bit tick counters; subtraction handles rollover.
                let busy = UInt64(core.user &- old.user) + UInt64(core.system &- old.system) + UInt64(core.nice &- old.nice)
                let total = busy + UInt64(core.idle &- old.idle)
                guard total > 0 else { values = []; break }
                values.append(min(100, Double(busy) / Double(total) * 100))
            }
            snapshot.perCoreCPU = values
            for (index, value) in values.enumerated() {
                snapshot.readings.append(SensorReading(id: "cpu.core.\(index)", title: "CPU 核心 \(index + 1)", value: value, unit: "%", group: "CPU", detail: "内核逻辑核心 · 根据两次 CPU 时钟计数差计算"))
            }
        }
        if snapshot.perCoreCPU.isEmpty {
            snapshot.readings.append(SensorReading(id: "cpu.cores", title: "逐核 CPU 使用率", group: "CPU", detail: "等待下一次 CPU 计数采样"))
        }
        lastCores = cores
    }

    private func samplePressure(into snapshot: inout AdvancedSnapshot) {
        var level: Int32 = 0
        let error = pb_hw_pressure(&level)
        let names: [Int: LocalizedText] = [1: "正常", 2: "警告", 4: "严重"]
        let detail: LocalizedText
        if error == 0, let name = names[Int(level)] {
            snapshot.memoryPressureLevel = Int(level)
            detail = "\(name) · 内核压力等级 \(level)；macOS 不提供压力百分比"
        } else if error == 0 {
            detail = "未知内核压力等级 \(level)"
        } else {
            detail = "内核内存压力等级不可用：\(String(cString: strerror(error)))"
        }
        snapshot.readings.append(SensorReading(id: "memory.pressure", title: "内存压力", group: "内存", detail: detail))
    }

    private func sampleInterfaces(into snapshot: inout AdvancedSnapshot) {
        var rows = [PBHWInterface](repeating: PBHWInterface(), count: 256)
        let count = rows.withUnsafeMutableBufferPointer { pb_hw_interfaces($0.baseAddress, Int32($0.count)) }
        guard count >= 0 else {
            snapshot.readings.append(SensorReading(id: "network.interfaces", title: "网络接口", group: "网络", detail: "无法读取网络接口计数：\(String(cString: strerror(-count)))"))
            return
        }
        snapshot.interfaces = rows.prefix(Int(count)).map { row in
            let name = hwCString(row.name)
            return InterfaceReading(id: name, name: name, address: hwCString(row.address), isActive: row.active != 0, receivedBytes: row.received, sentBytes: row.sent)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func sampleVolumes() -> [VolumeReading] {
        var rows = [PBHWVolume](repeating: PBHWVolume(), count: 256)
        let count = rows.withUnsafeMutableBufferPointer { pb_hw_volumes($0.baseAddress, Int32($0.count)) }
        guard count >= 0 else {
            inventoryErrors.append(SensorReading(id: "storage.volumes", title: "已挂载卷", group: "存储", detail: "无法读取已挂载卷统计：\(String(cString: strerror(-count)))"))
            return []
        }
        return rows.prefix(Int(count)).map { row in
            let path = hwCString(row.path)
            let name = path == "/" ? "启动卷" : URL(fileURLWithPath: path).lastPathComponent
            return VolumeReading(id: path, name: name, path: path, totalBytes: Double(row.total), availableBytes: min(Double(row.available), Double(row.total)), isRemovable: row.removable != 0)
        }.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    private func sampleGPU(into snapshot: inout AdvancedSnapshot) {
        let services = hwServices("IOAccelerator")
        defer { services.forEach { IOObjectRelease($0) } }
        for (index, service) in services.enumerated() {
            guard let stats = hwProperty(service, "PerformanceStatistics") as? [String: Any] else { continue }
            let model = hwProperty(service, "model") as? String ?? "GPU \(index + 1)"
            let utilizationTitles: [(String, LocalizedText)] = [("Device Utilization %", "GPU 使用率"), ("Renderer Utilization %", "GPU 渲染器"), ("Tiler Utilization %", "GPU 平铺器")]
            for (key, title) in utilizationTitles {
                guard let value = hwNumber(stats[key]), (0...100).contains(value) else { continue }
                if snapshot.gpuUsage == nil, key == "Device Utilization %" { snapshot.gpuUsage = value }
                snapshot.readings.append(SensorReading(id: "gpu.\(index).\(key)", title: title, value: value, unit: "%", group: "GPU", detail: "\(model) · IOAccelerator PerformanceStatistics"))
            }
            for key in ["In use system memory", "Alloc system memory"] {
                if let value = hwNumber(stats[key]), value >= 0 {
                    snapshot.readings.append(SensorReading(id: "gpu.\(index).\(key)", title: key == "In use system memory" ? "GPU 已用内存" : "GPU 已分配内存", value: value, unit: "B", group: "GPU", detail: "\(model) · 驱动报告的共享／系统内存"))
                }
            }
        }
        if snapshot.gpuUsage == nil {
            snapshot.readings.append(SensorReading(id: "gpu.usage", title: "GPU 使用率", unit: "%", group: "GPU", detail: "此 Mac 的 IOAccelerator 未公开 GPU 使用率（Device Utilization %）"))
        }
    }

    private func sampleBattery(into snapshot: inout AdvancedSnapshot) {
        var source: [String: Any]?
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for item in list {
                if let d = IOPSGetPowerSourceDescription(info, item)?.takeUnretainedValue() as? [String: Any], d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType {
                    source = d; break
                }
            }
        }
        guard let source else {
            snapshot.readings.append(SensorReading(id: "battery.health", title: "电池健康", unit: "%", group: "电池", detail: "IOPowerSources 未报告内置电池"))
            return
        }
        let rawState = source[kIOPSPowerSourceStateKey] as? String ?? ""
        let state: LocalizedText = rawState == kIOPSACPowerValue ? "电源适配器供电" : rawState == kIOPSBatteryPowerValue ? "电池供电" : "未知供电状态"
        if let current = hwNumber(source[kIOPSCurrentCapacityKey]), let max = hwNumber(source[kIOPSMaxCapacityKey]), max > 0 {
            snapshot.readings.append(SensorReading(id: "battery.charge", title: "电池电量", value: min(100, current / max * 100), unit: "%", group: "电池", detail: state))
        }
        let batteries = hwServices("AppleSmartBattery")
        defer { batteries.forEach { IOObjectRelease($0) } }
        var healthDetail: LocalizedText = "此电池未公开满充容量与设计容量"
        for service in batteries {
            if let cycles = hwNumber(hwProperty(service, "CycleCount")) {
                snapshot.readings.append(SensorReading(id: "battery.cycles", title: "电池循环次数", value: cycles, unit: "次", group: "电池", detail: "AppleSmartBattery CycleCount"))
            }
            if let full = hwNumber(hwProperty(service, "AppleRawMaxCapacity")), let design = hwNumber(hwProperty(service, "DesignCapacity")), full > 0, design > 0 {
                snapshot.batteryHealth = min(100, full / design * 100)
                healthDetail = "满充容量／设计容量 · \(Int(full))/\(Int(design)) mAh"
                break
            }
        }
        if snapshot.batteryHealth == nil, let full = hwNumber(source[kIOPSMaxCapacityKey]), let design = hwNumber(source[kIOPSDesignCapacityKey]), design > 100, full > 100 {
            snapshot.batteryHealth = min(100, full / design * 100)
            healthDetail = "IOPowerSources 满充容量／设计容量"
        }
        let condition = source[kIOPSBatteryHealthKey] as? String ?? source[kIOPSBatteryHealthConditionKey] as? String
        if let condition { healthDetail = "\(healthDetail) · \(condition)" }
        snapshot.readings.append(SensorReading(id: "battery.health", title: "电池健康", value: snapshot.batteryHealth, unit: "%", group: "电池", detail: healthDetail))
    }

    private func sampleBluetooth() -> [SensorReading] {
        var result: [SensorReading] = []
        var seen = Set<String>()
        // The connected HID registry is readable without invoking Bluetooth APIs/TCC.
        for cls in ["IOHIDDevice", "AppleDeviceManagementHIDEventService", "AppleBluetoothHIDKeyboard", "AppleBluetoothHIDMouse"] {
            let services = hwServices(cls)
            defer { services.forEach { IOObjectRelease($0) } }
            for service in services {
                let transport = hwProperty(service, "Transport") as? String ?? ""
                let address = hwProperty(service, "DeviceAddress") as? String ?? hwProperty(service, "BluetoothDeviceAddress") as? String
                guard transport.lowercased().contains("bluetooth") || cls.contains("Bluetooth") || address != nil else { continue }
                guard let percent = hwNumber(hwProperty(service, "BatteryPercent")), (0...100).contains(percent) else { continue }
                let name: LocalizedText = (hwProperty(service, "Product") as? String).map(LocalizedText.verbatim) ?? "蓝牙设备"
                var registryID: UInt64 = 0
                IORegistryEntryGetRegistryEntryID(service, &registryID)
                let id = address ?? "\(registryID)"
                guard seen.insert(id).inserted else { continue }
                result.append(SensorReading(id: "bluetooth.\(id)", title: name, value: percent, unit: "%", group: "蓝牙", detail: "已连接 HID 驱动的电量缓存"))
            }
        }
        if result.isEmpty {
            result.append(SensorReading(id: "bluetooth.battery", title: "蓝牙 HID 电量", unit: "%", group: "蓝牙", detail: "未发现公开 BatteryPercent 的已连接蓝牙 HID 设备"))
        }
        return result
    }

    private func requestBluetoothProfilerRefresh(now: Double, interval: Double) {
        guard !bluetoothProfilerPending, now - lastBluetoothProfilerUptime >= interval else { return }
        lastBluetoothProfilerUptime = now
        bluetoothProfilerPending = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let rows = BluetoothBatteryProfiler.read()
            guard let self else { return }
            self.lock.lock()
            self.profilerBluetooth = rows
            self.bluetoothProfilerPending = false
            self.lock.unlock()
        }
    }

    private func sampleSMC(into snapshot: inout AdvancedSnapshot) {
        if connection == 0, Date().timeIntervalSince(lastSMCAttempt) >= 60 {
            lastSMCAttempt = Date()
            connection = pb_hw_smc_open(&smcError)
            if connection != 0 {
                keyIndex = 0
                keyCount = UInt32(min(8192, max(0, smcRead("#KEY") ?? 0)))
                cpuKeys = Set(["TC0D", "TC0P", "TCAD"])
                gpuKeys = Set(["TG0D", "TG0P", "TCGC"])
                fanKeys = Set(["F0Ac", "F1Ac"])
            }
        }
        if connection != 0 {
            // Spread key discovery over samples, bounded to 128 keys / 20 ms.
            let start = ProcessInfo.processInfo.systemUptime
            for _ in 0..<128 where keyIndex < keyCount {
                var chars = [CChar](repeating: 0, count: 5)
                let error = chars.withUnsafeMutableBufferPointer { pb_hw_smc_key(connection, keyIndex, $0.baseAddress) }
                keyIndex += 1
                if error == 0 {
                    let key = String(cString: chars)
                    #if arch(arm64)
                    if key.hasPrefix("Tp") || key.hasPrefix("Te") || key.hasPrefix("Tf") { if cpuKeys.count < 48 { cpuKeys.insert(key) } }
                    else if key.hasPrefix("Tg") { if gpuKeys.count < 24 { gpuKeys.insert(key) } }
                    else if key.hasPrefix("T"), otherTemperatureKeys.count < 48 { otherTemperatureKeys.insert(key) }
                    #else
                    if key.hasPrefix("TC"), key != "TCGC", cpuKeys.count < 48 { cpuKeys.insert(key) }
                    else if key.hasPrefix("TG"), gpuKeys.count < 24 { gpuKeys.insert(key) }
                    else if key.hasPrefix("T"), otherTemperatureKeys.count < 48 { otherTemperatureKeys.insert(key) }
                    #endif
                    if key.hasPrefix("F"), key.hasSuffix("Ac"), fanKeys.count < 8 { fanKeys.insert(key) }
                }
                if ProcessInfo.processInfo.systemUptime - start > 0.02 { break }
            }
        }
        var cpu: [Double] = [], gpu: [Double] = [], fans: [Double] = []
        for (keys, group) in [(cpuKeys, "CPU"), (gpuKeys, "GPU"), (fanKeys, "Fans"), (otherTemperatureKeys, "Sensors")] {
            for key in keys.sorted() {
                guard let value = smcRead(key) else { continue }
                let isFan = group == "Fans"
                guard isFan ? (0...30000).contains(value) : (1...130).contains(value) else { continue }
                if group == "CPU" { cpu.append(value) }
                if group == "GPU" { gpu.append(value) }
                if isFan { fans.append(value) }
                let label = group == "Fans" ? "风扇" : group == "Sensors" ? "传感器" : group
                let title: LocalizedText = isFan ? "风扇 \((Int(key.dropFirst().prefix(1)) ?? 0) + 1)" : group == "Sensors" ? "温度传感器 \(key)" : "\(label) 传感器 \(key)"
                snapshot.readings.append(SensorReading(id: "smc.\(key)", title: title, value: value, unit: isFan ? "RPM" : "°C", group: label, detail: "只读 AppleSMC 键 \(key) · 传感器对应关系依机型而异"))
            }
        }
        snapshot.cpuTemperature = cpu.isEmpty ? nil : cpu.reduce(0, +) / Double(cpu.count)
        snapshot.gpuTemperature = gpu.isEmpty ? nil : gpu.reduce(0, +) / Double(gpu.count)
        snapshot.fanRPM = fans.max()
        let missing: LocalizedText = connection == 0 ? "AppleSMC 读取接口不可用（\(String(format: "0x%08x", smcError))）；未安装特权辅助程序" : "此 Mac 未公开可读取的有效传感器键"
        snapshot.readings.append(SensorReading(id: "cpu.temperature", title: "CPU 温度", value: snapshot.cpuTemperature, unit: "°C", group: "CPU", detail: cpu.isEmpty ? missing : "\(cpu.count) 个可读 CPU SMC 传感器的平均温度"))
        snapshot.readings.append(SensorReading(id: "gpu.temperature", title: "GPU 温度", value: snapshot.gpuTemperature, unit: "°C", group: "GPU", detail: gpu.isEmpty ? missing : "\(gpu.count) 个可读 GPU SMC 传感器的平均温度"))
        snapshot.readings.append(SensorReading(id: "fans.rpm", title: "风扇转速", value: snapshot.fanRPM, unit: "RPM", group: "风扇", detail: fans.isEmpty ? missing : "\(fans.count) 个可读风扇测速器中的最高转速"))
    }

    private func smcRead(_ key: String) -> Double? {
        guard connection != 0 else { return nil }
        var value: Double = 0
        return key.withCString { pb_hw_smc_read(connection, $0, &value) } == 0 ? value : nil
    }
}

/// Reads only connected-device names and battery percentages. Raw JSON is never
/// persisted or logged; disconnected devices and serial numbers are ignored.
enum BluetoothBatteryProfiler {
    private static func unavailable(_ detail: LocalizedText) -> [SensorReading] {
        [SensorReading(id: "bluetooth.headphones", title: "耳机电量", unit: "%", group: "蓝牙", detail: detail)]
    }

    static func read() -> [SensorReading] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json", "-detailLevel", "mini", "-timeout", "2"]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        let descriptor = pipe.fileHandleForReading.fileDescriptor
        let flags = fcntl(descriptor, F_GETFL)
        guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0 else {
            return unavailable("无法创建系统蓝牙信息读取通道")
        }
        defer {
            try? pipe.fileHandleForReading.close()
            try? pipe.fileHandleForWriting.close()
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        do { try process.run() } catch { return unavailable("系统蓝牙信息不可用：\(error.localizedDescription)") }
        var data = Data()
        var bytes = [UInt8](repeating: 0, count: 8192)
        while ProcessInfo.processInfo.systemUptime < deadline {
            let count = bytes.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
            if count > 0 {
                if data.count + count > 256 * 1024 {
                    if process.isRunning { process.terminate(); if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
                    return unavailable("系统蓝牙信息超过读取大小限制")
                }
                data.append(contentsOf: bytes.prefix(count))
                continue
            }
            if !process.isRunning {
                guard process.terminationStatus == 0 else { return unavailable("系统蓝牙信息读取失败（\(process.terminationStatus)）") }
                return parse(data)
            }
            if count < 0 && errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR {
                process.terminate()
                return unavailable("系统蓝牙信息通道读取失败")
            }
            // Runs only on the utility queue; the monitor never waits for this.
            usleep(10_000)
        }
        if process.isRunning { process.terminate(); if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        return unavailable("系统蓝牙信息读取超时（3 秒）；将在下次缓存刷新重试")
    }

    static func parse(_ data: Data) -> [SensorReading] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let reports = root["SPBluetoothDataType"] as? [[String: Any]] else {
            return unavailable("系统蓝牙信息格式不可用")
        }
        var rows: [SensorReading] = []
        var occurrences: [String: Int] = [:]
        var hasController = false
        for report in reports {
            hasController = hasController || report["controller_properties"] != nil
            guard let devices = report["device_connected"] as? [[String: Any]] else { continue }
            for device in devices.prefix(128) {
                for (name, raw) in device.sorted(by: { $0.key < $1.key }) {
                    guard let values = raw as? [String: Any] else { continue }
                    let occurrence = occurrences[name, default: 0]
                    occurrences[name] = occurrence + 1
                    let id = "bluetooth.profiler.\(name).\(occurrence)"
                    let headphone = (values["device_minorType"] as? String)?.lowercased().contains("headphone") == true || name.lowercased().contains("airpods")
                    let components: [(String, LocalizedText)] = headphone ? [("Left", "左耳"), ("Right", "右耳"), ("Case", "充电盒"), ("Main", "整体")] : [("Main", "")]
                    for (key, label) in components {
                        let rawPercent = values["device_batteryLevel\(key)"] ?? (key == "Main" ? values["device_batteryLevel"] : nil)
                        let percent: Double?
                        if let number = rawPercent as? NSNumber { percent = number.doubleValue }
                        else if let string = rawPercent as? String { percent = Double(string.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "%")))) }
                        else { percent = nil }
                        let valid = percent.flatMap { $0.isFinite && (0...100).contains($0) ? $0 : nil }
                        if valid == nil && (!headphone || key == "Main") { continue }
                        rows.append(SensorReading(id: "\(id).\(key)", title: label.key.isEmpty ? .verbatim(name) : "\(name) · \(label)", value: valid, unit: "%", group: "蓝牙", detail: valid != nil ? "已连接设备 · 系统信息电量缓存；可能是上次连接报告的电量" : "已连接设备，系统未公开\(label)电量；打开充电盒或连接耳机后系统可能更新"))
                    }
                }
            }
        }
        return rows.isEmpty ? unavailable(hasController ? "系统未公开已连接蓝牙设备电量" : "系统未提供蓝牙控制器信息，可能受权限或设备状态限制") : rows
    }
}

private func hwCString<T>(_ value: T) -> String {
    var copy = value
    return withUnsafePointer(to: &copy) {
        $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) { String(cString: $0) }
    }
}

private func hwServices(_ cls: String) -> [io_service_t] {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(cls), &iterator) == KERN_SUCCESS else { return [] }
    defer { IOObjectRelease(iterator) }
    var result: [io_service_t] = []
    while result.count < 256 {
        let service = IOIteratorNext(iterator)
        if service == 0 { break }
        result.append(service)
    }
    return result
}

private func hwProperty(_ entry: io_registry_entry_t, _ key: String) -> Any? {
    IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
}

private func hwNumber(_ value: Any?) -> Double? {
    guard let number = value as? NSNumber else { return nil }
    let result = number.doubleValue
    return result.isFinite ? result : nil
}
