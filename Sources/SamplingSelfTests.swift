import Foundation

func runSamplingSelfTests() -> Int32 {
    var failures = 0
    func check(_ result: @autoclosure () -> Bool, _ name: String) {
        if result() { print("PASS \(name)") }
        else { print("FAIL \(name)"); failures += 1 }
    }
    var configuration = AppConfiguration()
    configuration.smartSampling = nil
    configuration.batterySaving = nil
    let hidden = SamplingPolicy(configuration: configuration, visible: false, onBattery: false)
    let battery = SamplingPolicy(configuration: configuration, visible: false, onBattery: true)
    let visible = SamplingPolicy(configuration: configuration, visible: true, onBattery: false)
    let visibleOnBattery = SamplingPolicy(configuration: configuration, visible: true, onBattery: true)
    check(!hidden.realtimeProcesses && visible.realtimeProcesses, "Legacy settings enable visibility-based sampling")
    check(!hidden.samplesProcesses(now: 14, last: 0, capturingAnomaly: false) &&
          hidden.samplesProcesses(now: 15, last: 0, capturingAnomaly: false) &&
          hidden.samplesProcesses(now: 1, last: 0, capturingAnomaly: true), "Background process cadence and anomaly override")
    check(battery.backgroundProcessInterval > hidden.backgroundProcessInterval &&
          battery.hardwareInterval > hidden.hardwareInterval &&
          battery.bluetoothInterval > hidden.bluetoothInterval, "Battery throttles nonessential background work")
    check(visibleOnBattery.samplesProcesses(now: 1, last: 0, capturingAnomaly: false) &&
          visibleOnBattery.processGPUInterval > visible.processGPUInterval &&
          visibleOnBattery.psInterval > visible.psInterval, "Battery preserves foreground process rows while throttling expensive providers")
    configuration.smartSampling = false
    check(SamplingPolicy(configuration: configuration, visible: false, onBattery: true).realtimeProcesses,
          "Disabling smart sampling restores foreground process cadence")
    configuration.batterySaving = false
    check(!SamplingPolicy(configuration: configuration, visible: false, onBattery: true).savesBattery,
          "Disabling battery savings restores power-independent provider cadence")

    var anomaly = AnomalySamplingWindow()
    check(anomaly.update(at: 1, breached: [.cpu], needsProcesses: true), "Anomaly starts a scan window immediately")
    check(anomaly.update(at: 12, breached: [.cpu], needsProcesses: true) &&
          !anomaly.update(at: 13, breached: [.cpu], needsProcesses: true), "Persistent condition releases the high-frequency window")
    check(!anomaly.update(at: 14, breached: [.cpu], needsProcesses: true) &&
          anomaly.update(at: 14, breached: [.cpu, .network], needsProcesses: true), "A new anomaly can capture during another condition's cooldown")
    check(!anomaly.update(at: 15, breached: [.cpu, .network], needsProcesses: false),
          "Completed attribution releases the scan window")
    check(anomaly.update(at: 31, breached: [.cpu], needsProcesses: true), "Missing attribution can retry after cooldown")

    configuration = AppConfiguration()
    configuration.sampleInterval = 1
    var alerts = AnomalyPreferences()
    for kind in AnomalyKind.allCases { alerts[kind].enabled = false }
    configuration.alerts = alerts
    let history = HistoryStore(persistent: false)
    let lock = NSLock(), available = DispatchSemaphore(value: 0)
    var snapshots: [Snapshot] = []
    let sampler = Sampler(configuration: configuration, initiallyVisible: false, history: history) { snapshot in
        lock.lock()
        snapshots.append(snapshot)
        lock.unlock()
        available.signal()
    }
    func nextSnapshot() -> Snapshot? {
        guard available.wait(timeout: .now() + 4) == .success else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return snapshots.removeFirst()
    }
    sampler.start()
    defer { sampler.stop() }
    let first = nextSnapshot()
    let idle = nextSnapshot()
    check(first?.rows.isEmpty == false && idle?.rows.isEmpty == true && idle?.cpu != nil &&
          idle?.memoryTotal ?? 0 > 0 && idle?.diagnostics?.nettopEnabled == false && idle?.diagnostics?.psEnabled == false,
          "Hidden sampler keeps system metrics streaming while idle process providers pause")
    configuration.sampleInterval = 10
    sampler.update(configuration: configuration)
    sampler.setMonitorVisible(true)
    let opened = nextSnapshot()
    check(opened?.rows.isEmpty == false && opened?.diagnostics?.nettopEnabled == true &&
          opened?.diagnostics?.psEnabled == true && opened?.diagnostics?.effectiveInterval == 10,
          "Opening the monitor triggers an immediate foreground sample")
    sampler.setMonitorVisible(false)
    configuration.sampleInterval = 1
    sampler.update(configuration: configuration)
    let closed = nextSnapshot()
    check(closed?.rows.isEmpty == true && closed?.diagnostics?.nettopEnabled == false &&
          closed?.diagnostics?.psEnabled == false, "Closing the monitor resumes background sampling")
    return failures == 0 ? 0 : 1
}
