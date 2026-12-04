import Foundation
import Darwin

func clockTime() -> Double { ProcessInfo.processInfo.systemUptime }
func cString<T>(_ value: T) -> String {
    var copy = value
    return withUnsafePointer(to: &copy) { $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) { String(cString: $0) } }
}
func byteText(_ value: Double?) -> String {
    guard let value, value.isFinite, value >= 0 else { return "—" }
    let units = ["B", "KB", "MB", "GB", "TB"]
    var amount = value; var index = 0
    while amount >= 1024 && index < units.count - 1 { amount /= 1024; index += 1 }
    return String(format: amount >= 100 || index == 0 ? "%.0f %@" : "%.1f %@", amount, units[index])
}
func speedText(_ value: Double?) -> String { value == nil ? "—" : byteText(value) + "/s" }
func rate(_ now: UInt64, _ old: UInt64, _ seconds: Double) -> Double? {
    guard seconds > 0, seconds < 30, now >= old else { return nil }
    return Double(now - old) / seconds
}

struct Identity: Hashable {
    let pid: Int32; let uid: UInt32; let sec: UInt64; let usec: UInt64
    init?(_ raw: PBProcess) {
        guard raw.identity_ok != 0 else { return nil }
        pid = raw.pid; uid = raw.uid; sec = raw.start_sec; usec = raw.start_usec
    }
}
struct ProcessRow: Identifiable {
    var id: Int32 { raw.pid }
    let raw: PBProcess
    let name: String
    var isProtectedPlaceholder = false
    var displayName: String { isProtectedPlaceholder ? L("受保护进程") : name }
    let identity: Identity?
    let fallbackCPU: Bool, fallbackMemory: Bool
    let cpu: Double?, gpu: Double?, memory: Double?, upload: Double?, download: Double?, read: Double?, write: Double?
    var canTerminate: Bool { identity != nil && raw.pid > 1 && raw.pid != getpid() && raw.uid == getuid() && raw.uid != 0 && raw.flags & 1 == 0 }
    var path: String { cString(raw.path) }
    var state: String { (canTerminate ? L("用户进程") : (raw.uid == 0 && identity != nil ? L("系统 · 受保护") : L("受保护／身份不可用"))) + (fallbackCPU || fallbackMemory ? L(" · ps 平均 CPU / RSS") : "") }
}
struct Snapshot {
    var cpu: Double? = nil
    var memory: Double = 0, memoryTotal: Double = 0, compressed: Double = 0, swap: Double = 0
    var upload: Double? = nil, download: Double? = nil
    var storageTotal: Double = 0, storageFree: Double = 0
    var battery: Double? = nil; var charging = false
    var rows: [ProcessRow] = []
    var networkStatusText: LocalizedText = "正在启动进程网络采样…"
    var networkStatus: String { L(networkStatusText) }
    var networkHealthy = false
    var timestamp: Date = Date()
    var cpuHistory: [Double] = [], memoryHistory: [Double] = [], netHistory: [Double] = []
    var advanced = AdvancedSnapshot()
    var uptime = 0.0
    var todayIn = 0.0, todayOut = 0.0, sessionIn = 0.0, sessionOut = 0.0
    var vpnActive = false
    var networkScopeText: LocalizedText = "活动 en* 物理接口"
    var networkScope: String { L(networkScopeText) }
    var metricHistory:[String:[Double]] = [:]
}

// nettop emits a repeated CSV header for each frame. Preserve quoted names and split PID at the last dot.
struct NetEntry { let pid: Int32; let name: String; let input: UInt64; let output: UInt64 }
struct LineBuffer {
    var pending = Data()
    mutating func append(_ data: Data) -> [String] {
        pending.append(data); var lines: [String] = []
        while let end = pending.firstIndex(of: 10) {
            lines.append(String(decoding:pending[..<end],as:UTF8.self)); pending.removeSubrange(...end)
        }
        return lines
    }
}
struct NetCSVParser {
    var inputIndex: Int?, outputIndex: Int?
    static func fields(_ line: String) -> [String] {
        var fields: [String] = [], current = "", quoted = false
        let chars = Array(line); var i = 0
        while i < chars.count {
            let char = chars[i]
            if char == "\"" {
                if quoted && i + 1 < chars.count && chars[i + 1] == "\"" { current.append("\""); i += 1 }
                else { quoted.toggle() }
            } else if char == "," && !quoted { fields.append(current); current = "" }
            else { current.append(char) }
            i += 1
        }
        fields.append(current)
        return fields
    }
    mutating func consume(_ line: String) -> (header: Bool, entry: NetEntry?) {
        let f = Self.fields(line.trimmingCharacters(in: .newlines))
        if let input = f.firstIndex(of: "bytes_in"), let output = f.firstIndex(of: "bytes_out") {
            inputIndex = input; outputIndex = output; return (true, nil)
        }
        guard let inputIndex, let outputIndex, f.count > max(inputIndex, outputIndex), let label = f.first,
              let dot = label.lastIndex(of: "."), let pid = Int32(label[label.index(after: dot)...]), pid >= 0,
              let input = UInt64(f[inputIndex].trimmingCharacters(in: .whitespaces)),
              let output = UInt64(f[outputIndex].trimmingCharacters(in: .whitespaces)) else { return (false, nil) }
        return (false, NetEntry(pid: pid, name: String(label[..<dot]), input: input, output: output))
    }
}
struct NetCounters { let entry: NetEntry; let identity: Identity?; let time: Double }
struct NetRate { let identity: Identity?; let name: String; let input: Double?; let output: Double?; let time: Double }
struct PSRow {
    let uid: UInt32; let cpu: Double; let memory: Double; let name: String
    static func parse(_ text: String) -> [Int32:PSRow] {
        var rows: [Int32:PSRow] = [:]
        for line in text.split(separator:"\n") {
            let f = line.split(maxSplits:4,omittingEmptySubsequences:true,whereSeparator: { $0 == " " || $0 == "\t" })
            guard f.count == 5, let pid = Int32(f[0]), let uid = UInt32(f[1]), let cpu = Double(f[2]), let rss = Double(f[3]) else { continue }
            let path = String(f[4]).trimmingCharacters(in:.whitespaces)
            rows[pid] = PSRow(uid:uid,cpu:cpu,memory:rss*1024,name:URL(fileURLWithPath:path).lastPathComponent)
        }
        return rows
    }
}

/// Rate baselines need counters only, not each process's 4 KB executable path.
struct ProcessCounters {
    let cpu:UInt64, read:UInt64, write:UInt64
    let time:Double
    init(_ process:PBProcess, at time:Double) {
        cpu = process.cpu_ns;read = process.read_bytes;write = process.write_bytes;self.time = time
    }
}

final class Sampler {
    private let queue = DispatchQueue(label: "PulseBar.sampling", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var previous: [Identity: ProcessCounters] = [:]
    private var oldSystem: (PBSystem, Double)?
    private var historyCPU: [Double] = [], historyMemory: [Double] = [], historyNet: [Double] = []
    private var netProcess: Process?
    private var netOutput: FileHandle?, netError: Pipe?
    private var netLifetime:FileHandle?
    private var parser = NetCSVParser(), lines = LineBuffer(), errors = ""
    private var netErrorText: LocalizedText?
    private var frame: [Int32: NetEntry] = [:], frameTime = 0.0
    private var netBaseline: [Int32: NetCounters] = [:], netRates: [Int32: NetRate] = [:]
    private var lastNetFrame = 0.0, nextNetRetry = 0.0
    private var stopped = false
    private var psProcess: Process?, psRows: [Int32:PSRow] = [:], psTime = 0.0, nextPS = 0.0
    private var configuration:AppConfiguration
    private let advancedProvider = AdvancedProvider()
    private let processGPUProvider = ProcessGPUProvider()
    private var previousNetworkScope = ""
    private var metricHistory:[String:[Double]] = [:]
    private let callback: (Snapshot) -> Void
    init(configuration:AppConfiguration = AppConfiguration(),callback: @escaping (Snapshot) -> Void) { self.configuration = configuration;self.callback = callback }
    func update(configuration:AppConfiguration) {
        queue.async {
            let intervalChanged = self.configuration.sampleInterval != configuration.sampleInterval
            self.configuration = configuration
            if intervalChanged { self.timer?.schedule(deadline:.now()+configuration.sampleInterval,repeating:configuration.sampleInterval,leeway:.milliseconds(100)) }
        }
    }
    func resetTotals(today:Bool,session:Bool) { queue.async { HistoryStore.shared.resetTotals(today:today,session:session) } }
    func start() {
        queue.async { [self] in
            self.launchNet()
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now(), repeating: configuration.sampleInterval, leeway: .milliseconds(150))
            timer.setEventHandler { [weak self] in self?.sample() }
            self.timer = timer; timer.resume()
        }
    }
    func stop() {
        queue.sync {
            stopped = true; timer?.cancel(); timer = nil
            netOutput?.readabilityHandler = nil
            netError?.fileHandleForReading.readabilityHandler = nil
            try? netLifetime?.close();netLifetime = nil
            if netProcess?.isRunning == true { netProcess?.waitUntilExit() }
            if psProcess?.isRunning == true { psProcess?.terminate() }
            netProcess = nil
            HistoryStore.shared.flush()
        }
    }
    private func launchPS() {
        nextPS = clockTime()+6
        guard psProcess?.isRunning != true else { return }
        let process = Process(), pipe = Pipe(); process.executableURL = URL(fileURLWithPath:"/bin/ps")
        process.environment = ProcessInfo.processInfo.environment.merging(["LC_ALL":"C"],uniquingKeysWith: { _,new in new })
        process.arguments = ["-axo","pid=,uid=,pcpu=,rss=,comm="]; process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
        do {
            try process.run(); psProcess = process
            queue.asyncAfter(deadline:.now()+3) { if process.isRunning { process.terminate() } }
            DispatchQueue.global(qos:.utility).async { [weak self] in
                let data = pipe.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
                self?.queue.async {
                    guard let self, !self.stopped else { return }
                    if process.terminationStatus == 0 { self.psRows = PSRow.parse(String(decoding:data,as:UTF8.self)); self.psTime = clockTime() }
                    else { self.psRows = [:]; self.psTime = 0 }
                }
            }
        } catch { psRows = [:]; psTime = 0 }
    }
    private func launchNet() {
        guard !stopped else { return }
        let task = Process();task.executableURL = Bundle.main.executableURL
        task.arguments = ["--nettop-helper"]
        // libc block-buffers nettop stdout on a pipe. A PTY keeps one persistent process while flushing each CSV line.
        var master: Int32 = -1, slave: Int32 = -1
        let ptyError = pb_openpty(&master,&slave)
        guard ptyError == 0 else { netErrorText = "无法启动 nettop 终端：\(String(cString:strerror(ptyError)))"; nextNetRetry = clockTime()+30; return }
        let out = FileHandle(fileDescriptor:master,closeOnDealloc:true), terminal = FileHandle(fileDescriptor:slave,closeOnDealloc:true), err = Pipe(), lifetime = Pipe()
        // Only this app retains the write end. A crash/SIGKILL closes it too.
        for handle in [lifetime.fileHandleForReading,lifetime.fileHandleForWriting] { _ = fcntl(handle.fileDescriptor,F_SETFD,FD_CLOEXEC) }
        task.standardOutput = terminal;task.standardError = err;task.standardInput = lifetime.fileHandleForReading
        parser = NetCSVParser(); lines = LineBuffer(); errors = ""; netErrorText = nil; frame = [:]; netBaseline = [:]; netRates = [:]; lastNetFrame = 0
        out.readabilityHandler = { [weak self] handle in
            // Foundation read(upToCount:) may wait to fill its requested length. One nonblocking POSIX read drains only available bytes.
            var buffer = [UInt8](repeating:0,count:65_536)
            let count = Darwin.read(handle.fileDescriptor,&buffer,buffer.count)
            if count < 0 && (errno == EAGAIN || errno == EINTR) { return }
            guard count > 0 else { handle.readabilityHandler = nil; return }
            let data = Data(buffer.prefix(count))
            self?.queue.async { self?.receive(data) }
        }
        err.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            self?.queue.async { self?.errors = String((self?.errors ?? "").appending(String(decoding: data, as: UTF8.self)).suffix(500)) }
        }
        task.terminationHandler = { [weak self] task in
            self?.queue.async {
                guard let self, !self.stopped,self.netProcess === task else { return }
                try? self.netLifetime?.close();self.netLifetime = nil
                self.netRates = [:]; self.netBaseline = [:]; self.nextNetRetry = clockTime() + 30
                if self.errors.isEmpty && self.netErrorText == nil { self.netErrorText = "nettop 已退出（\(task.terminationStatus)）" }
            }
        }
        do {
            try task.run();try? terminal.close();try? lifetime.fileHandleForReading.close()
            netProcess = task;netLifetime = lifetime.fileHandleForWriting;netOutput = out;netError = err
        } catch {
            try? terminal.close();try? lifetime.fileHandleForReading.close();try? lifetime.fileHandleForWriting.close()
            out.readabilityHandler = nil;errors = error.localizedDescription;nextNetRetry = clockTime()+30
        }
    }
    private func receive(_ data: Data) {
        for line in lines.append(data) {
            let parsed = parser.consume(line)
            if parsed.header {
                if frameTime > 0 { commitFrame() }
                frame = [:]; frameTime = clockTime()
            } else if let entry = parsed.entry { frame[entry.pid] = entry }
        }
        if lines.pending.count > 128_000 { lines = LineBuffer(); netErrorText = "nettop 输出无法解析" }
    }
    private func commitFrame() {
        var baseline: [Int32: NetCounters] = [:], rates: [Int32: NetRate] = [:]
        for entry in frame.values {
            var p = PBProcess(); _ = pb_process(entry.pid, &p)
            let identity = Identity(p)
            var input: Double?, output: Double?
            if let old = netBaseline[entry.pid], old.identity == identity, old.entry.name == entry.name {
                let dt = frameTime - old.time
                input = rate(entry.input, old.entry.input, dt); output = rate(entry.output, old.entry.output, dt)
            }
            baseline[entry.pid] = NetCounters(entry: entry, identity: identity, time: frameTime)
            rates[entry.pid] = NetRate(identity: identity, name: entry.name, input: input, output: output, time: frameTime)
        }
        netBaseline = baseline; netRates = rates; lastNetFrame = clockTime()
    }
    private func sample() {
        let now = clockTime()
        if now >= nextPS { launchPS() }
        if netProcess?.isRunning != true && now >= nextNetRetry { launchNet() }
        var system = PBSystem(); _ = pb_system(&system)
        var s = Snapshot()
        s.advanced = advancedProvider.sample();s.uptime = now
        s.vpnActive = s.advanced.interfaces.contains { ($0.name.hasPrefix("utun") || $0.name.hasPrefix("ipsec") || $0.name.hasPrefix("ppp")) && $0.isActive && !$0.address.isEmpty }
        let activeNames = s.advanced.interfaces.filter { $0.isActive && (configuration.networkInterfaces.isEmpty ? $0.name.hasPrefix("en") : configuration.networkInterfaces.contains($0.id)) }.map {$0.id}.sorted()
        let scope = (configuration.networkInterfaces.isEmpty ? "auto:" : "custom:")+activeNames.joined(separator:",")
        if !configuration.networkInterfaces.isEmpty {
            let interfaces = s.advanced.interfaces.filter { configuration.networkInterfaces.contains($0.id) && $0.isActive }
            system.net_in = interfaces.reduce(0) {$0 &+ $1.receivedBytes};system.net_out = interfaces.reduce(0) {$0 &+ $1.sentBytes};system.net_ok = interfaces.isEmpty ? 0 : 1
            s.networkScopeText = .verbatim(configuration.networkInterfaces.joined(separator:" + "))
        }
        var received = 0.0, sent = 0.0
        if let (old, then) = oldSystem {
            let current = [system.cpu_user,system.cpu_system,system.cpu_idle,system.cpu_nice]
            let prior = [old.cpu_user,old.cpu_system,old.cpu_idle,old.cpu_nice]
            let deltas = zip(current,prior).map { Double(UInt32(truncatingIfNeeded: $0) &- UInt32(truncatingIfNeeded: $1)) }
            let total = deltas.reduce(0,+)
            if total > 0 { s.cpu = max(0,min(100,(total-deltas[2])/total*100)) }
            if system.net_ok != 0 && old.net_ok != 0 && scope == previousNetworkScope {
                s.upload = rate(system.net_out,old.net_out,now-then); s.download = rate(system.net_in,old.net_in,now-then)
                if s.download != nil { received = Double(system.net_in-old.net_in) };if s.upload != nil { sent = Double(system.net_out-old.net_out) }
            }
        }
        oldSystem = (system,now)
        previousNetworkScope = scope
        s.memory = Double(system.memory_used); s.memoryTotal = Double(system.memory_total)
        s.compressed = Double(system.memory_compressed); s.swap = Double(system.memory_swap)
        s.storageTotal = Double(system.storage_total); s.storageFree = Double(system.storage_free)
        s.battery = system.battery >= 0 ? system.battery : nil; s.charging = system.battery_charging != 0
        let healthy = netProcess?.isRunning == true && lastNetFrame > 0 && now-lastNetFrame < 8
        s.networkHealthy = healthy
        if healthy { s.networkStatusText = "进程网络已连接 · 2 秒采样" }
        else if !errors.isEmpty || netErrorText != nil { s.networkStatusText = "进程网络不可用：\(netErrorText ?? .verbatim(errors.trimmingCharacters(in: .whitespacesAndNewlines)))" }
        else if lastNetFrame > 0 { s.networkStatusText = "进程网络数据过期 · 等待 nettop" }
        else { s.networkStatusText = "进程网络预热中…" }
        var pids = [Int32](repeating: 0, count: max(4096,Int(pb_pids(nil,0))+512))
        let count = min(pids.count, Int(pb_pids(&pids,Int32(pids.count))))
        let processGPU = processGPUProvider.sample()
        var next: [Identity: ProcessCounters] = [:]
        if count > 0 {
            for pid in Set(pids.prefix(count)) where pid >= 0 {
                var raw = PBProcess(); _ = pb_process(pid,&raw)
                let identity = Identity(raw)
                let rawName = cString(raw.name)
                let ps = now-psTime < 12 ? psRows[pid] : nil
                let name = rawName.isEmpty ? (ps?.name ?? netRates[pid]?.name ?? (pid == 0 ? "kernel_task" : "受保护进程")) : rawName
                var cpu: Double?, read: Double?, write: Double?
                if let identity, raw.usage_ok != 0 {
                    if let old = previous[identity] {
                        cpu = rate(raw.cpu_ns,old.cpu,now-old.time).map { $0/10_000_000 }
                        read = rate(raw.read_bytes,old.read,now-old.time); write = rate(raw.write_bytes,old.write,now-old.time)
                    }
                    next[identity] = ProcessCounters(raw,at:now)
                }
                let net = healthy ? netRates[pid] : nil
                let matches = net != nil && net?.identity == identity && (identity != nil || name.hasPrefix(net!.name) || net!.name.hasPrefix(name))
                let fallbackCPU = cpu == nil && raw.usage_ok == 0 && ps != nil
                let fallbackMemory = raw.usage_ok == 0 && ps != nil
                s.rows.append(ProcessRow(raw: raw, name: name, isProtectedPlaceholder: rawName.isEmpty && ps?.name == nil && netRates[pid]?.name == nil && pid != 0, identity: identity, fallbackCPU:fallbackCPU,fallbackMemory:fallbackMemory,cpu:fallbackCPU ? ps?.cpu : cpu,
                    gpu: identity.flatMap { processGPU[$0] }, memory: raw.usage_ok != 0 ? Double(raw.memory) : ps?.memory,
                    upload: matches ? net?.output : nil, download: matches ? net?.input : nil, read: read, write: write))
            }
        }
        previous = next
        if let cpu = s.cpu {historyCPU.append(cpu/100)};if s.memoryTotal > 0 {historyMemory.append(s.memory/s.memoryTotal)}
        if let upload = s.upload,let download = s.download {historyNet.append(upload+download)}
        historyCPU = Array(historyCPU.suffix(60)); historyMemory = Array(historyMemory.suffix(60)); historyNet = Array(historyNet.suffix(60))
        s.cpuHistory = historyCPU; s.memoryHistory = historyMemory; s.netHistory = historyNet
        var values:[String:Double] = ["memory_bytes":s.memory,"memory_percent":s.memoryTotal > 0 ? s.memory/s.memoryTotal*100 : 0,"swap_bytes":s.swap,"disk_used_percent":s.storageTotal > 0 ? (1-s.storageFree/s.storageTotal)*100 : 0]
        values["cpu_percent"] = s.cpu;values["upload_bps"] = s.upload;values["download_bps"] = s.download
        values["gpu_percent"] = s.advanced.gpuUsage;values["cpu_temperature_c"] = s.advanced.cpuTemperature;values["gpu_temperature_c"] = s.advanced.gpuTemperature;values["fan_rpm"] = s.advanced.fanRPM
        values["battery_percent"] = s.battery.map {$0*100};values["battery_health_percent"] = s.advanced.batteryHealth
        if let pressure = s.advanced.memoryPressureLevel { values["memory_pressure_level"] = Double(pressure) }
        for (index,usage) in s.advanced.perCoreCPU.enumerated() { values["cpu_core_\(index)_percent"] = usage }
        HistoryStore.shared.append(date:s.timestamp,values:values,received:received,sent:sent,retentionDays:configuration.historyDays)
        let totals = HistoryStore.shared.totals();s.todayIn = totals.todayIn;s.todayOut = totals.todayOut;s.sessionIn = totals.sessionIn;s.sessionOut = totals.sessionOut
        var short:[String:Double] = [:]
        short["uploadBPS"] = s.upload;short["downloadBPS"] = s.download
        short["gpu"] = s.advanced.gpuUsage.map {$0/100};short["cpuTemperature"] = s.advanced.cpuTemperature.map {$0/100};short["gpuTemperature"] = s.advanced.gpuTemperature.map {$0/100};short["fan"] = s.advanced.fanRPM.map {$0/6000};short["battery"] = s.battery;short["batteryHealth"] = s.advanced.batteryHealth.map {$0/100}
        if s.memoryTotal > 0 {short["swap"] = s.swap/s.memoryTotal}
        for volume in s.advanced.volumes where volume.totalBytes > 0 {short["diskUsed:"+volume.path] = 1-volume.availableBytes/volume.totalBytes;short["diskFree:"+volume.path] = volume.availableBytes/volume.totalBytes}
        if s.storageTotal > 0 {short["diskUsed:/System/Volumes/Data"] = 1-s.storageFree/s.storageTotal;short["diskFree:/System/Volumes/Data"] = s.storageFree/s.storageTotal}
        for reading in s.advanced.readings where reading.group == "蓝牙" {if let value = reading.value {short["bluetooth:"+reading.id] = value/100}}
        for (key,value) in short {metricHistory[key,default:[]].append(value);metricHistory[key] = Array(metricHistory[key]!.suffix(60))}
        s.metricHistory = metricHistory
        callback(s)
    }
}
