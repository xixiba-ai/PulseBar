import Foundation

func runProcessSelfTests() -> Int32 {
    var failures = 0
    func check(_ condition: Bool, _ name: String) {
        print("\(condition ? "PASS" : "FAIL") \(name)")
        if !condition {failures += 1}
    }

    func process(_ pid: Int32, _ name: String, _ path: String, start: UInt64 = 1,
                 cpu: Double? = nil, memory: Double? = nil, fallback: Bool = false) -> ProcessRow {
        var raw = PBProcess()
        raw.pid = pid
        raw.identity_ok = start == 0 ? 0 : 1
        raw.start_sec = start
        raw.uid = getuid()
        withUnsafeMutableBytes(of: &raw.path) {buffer in
            for (index, byte) in path.utf8.enumerated() {buffer[index] = byte}
        }
        return ProcessRow(raw: raw, name: name, identity: Identity(raw),
                          fallbackCPU: fallback, fallbackMemory: fallback, cpu: cpu, gpu: nil,
                          memory: memory, upload: nil, download: nil, read: nil, write: nil)
    }

    let path = "/Applications/Example Tool.app"
    let main = process(41, "Tool", path + "/Contents/MacOS/Tool", cpu: 20, memory: 200)
    let helper = process(99, "Helper", path + "/Contents/Frameworks/Helper.app/Contents/MacOS/Helper", cpu: 105, fallback: true)
    let clone = process(53, "Tool", "/Other/Example Tool.app/Contents/MacOS/Tool", cpu: 12)
    let standalone = process(77, "Tool", "/usr/local/bin/tool", cpu: 0)
    let unavailable = process(88, "Missing", "", start: 0)
    let rows = [main, helper, clone, standalone, unavailable]
    let catalog = ProcessCatalog()
    func list(_ mode: ProcessListMode = .applications, _ search: String = "", sort: ProcessColumn = .cpu,
              ascending: Bool = false, expanded: Set<String> = []) -> ProcessList {
        catalog.list(rows: rows, mode: mode, search: search, sort: sort, ascending: ascending, expanded: expanded)
    }

    check(ProcessCatalog.applicationPath(for: helper.path) == path, "Nested helpers belong to the outer application")
    check(ProcessCatalog.applicationPath(for: "/tmp/tool.app/bin/Tool") == nil &&
          ProcessCatalog.applicationPath(for: "/tmp/tool.app.backup/Contents/MacOS/Tool") == nil,
          "Non-bundle lookalikes stay standalone")
    let collapsed = list()
    check(collapsed.applications == 2 && collapsed.rows.count == 4 && collapsed.matchingProcesses == 5,
          "Separate app copies stay separate and standalone processes stay visible")
    if case .application(let app) = collapsed.rows.first {
        check(app.path == path && app.memberCount == 2 && app.value(.cpu) == 125 && !app.isPartial(.cpu),
              "Application totals preserve multi-core CPU usage")
        check(app.value(.memory) == 200 && app.isPartial(.memory) && app.value(.gpu) == nil && app.includesPS,
              "Application totals distinguish partial metrics, missing metrics, and ps fallback")
    } else {
        check(false, "Groups sort by aggregate values")
    }
    let expanded = list(expanded: [path])
    check(expanded.rows.count == 6 && expanded.rows[1].id == .process(helper.id, helper.identity) &&
          expanded.rows[2].id == .process(main.id, main.identity), "Expanding an application sorts its child processes")
    let pidSearch = list(.applications, "99")
    check(pidSearch.rows.count == 2 && pidSearch.matchingProcesses == 1 && pidSearch.rows.last?.id == .process(helper.id, helper.identity),
          "Searching a PID reveals only the matching child")
    check(list(.applications, "example tool").matchingProcesses == 3 &&
          list(.applications, "frameworks/helper.app").matchingProcesses == 1,
          "Name and path queries reveal matching applications or children")
    let flat = list(.processes, sort: .cpu, ascending: true)
    check(flat.applications == 0 && flat.rows.first?.id == .process(standalone.id, standalone.identity) &&
          flat.rows.last?.id == .process(unavailable.id, nil), "Flat sorting keeps true zero and moves unavailable values to the end")

    let previousLanguage = L10n.language
    let suite = "PulseBar.process-tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer {
        defaults.removePersistentDomain(forName: suite)
        L10n.setLanguage(previousLanguage)
    }
    let model = MonitorModel(defaults: defaults)
    var snapshot = Snapshot()
    snapshot.rows = rows
    model.accept(snapshot)
    model.selectProcess(.application(path))
    check(model.selected == nil && model.selectedPID == nil, "Application selection cannot target any process for termination")
    model.selectedPID = helper.id
    check(model.expandedApplications.contains(path) && model.selected?.identity == helper.identity,
          "Explicit PID selection selects the individual process inside its app")
    snapshot.rows[1] = process(helper.id, helper.name, helper.path, start: 2)
    model.accept(snapshot)
    check(model.selectedPID == nil, "Selection is cleared if a PID is recycled")
    model.selectedPID = unavailable.id
    model.accept(snapshot)
    check(model.selectedPID == nil, "Unverified identities do not survive a sample boundary")
    model.selectedPID = main.id
    model.toggleApplication(path)
    check(model.selectedPID == nil, "Collapsing a group clears its hidden child selection")
    model.selectedPID = main.id
    model.search = "does not match"
    model.validateProcessSelection()
    check(model.selectedPID == nil, "Filtering clears hidden process selection")

    let diagnostics = PerformanceDiagnostics()
    diagnostics.recordError("进程网络", "测试")
    diagnostics.recordError("进程网络", "测试")
    check(diagnostics.recentErrors.count == 1, "Repeated diagnostic errors are coalesced")
    for number in 0..<25 {diagnostics.recordError("进程网络", "\(number) · 值")}
    check(diagnostics.recentErrors.count == 20 &&
          diagnostics.recentErrors.first?.id != diagnostics.recentErrors.last?.id, "Recent diagnostic errors are bounded")

    print(failures == 0 ? "ALL PROCESS TESTS PASSED" : "\(failures) PROCESS TESTS FAILED")
    return failures == 0 ? 0 : 1
}
