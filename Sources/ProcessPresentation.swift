import Foundation

enum ProcessListMode: String {
    case applications, processes
}

enum ProcessColumn: String, CaseIterable {
    case name, pid, cpu, gpu, memory, upload, download, read, write

    var title: String {
        switch self {
        case .name: L("进程名称")
        case .pid: "PID"
        case .cpu: "CPU %"
        case .gpu: "GPU %"
        case .memory: L("内存")
        case .upload: L("↑ 上传 /s")
        case .download: L("↓ 下载 /s")
        case .read: L("磁盘读 /s")
        case .write: L("磁盘写 /s")
        }
    }

    var width: CGFloat {
        switch self {
        case .name: 185
        case .pid: 52
        case .cpu, .gpu: 70
        case .memory: 80
        case .upload, .download, .read, .write: 76
        }
    }

    var sortsAscendingByDefault: Bool {self == .name || self == .pid}

    func value(_ row: ProcessRow) -> Double? {
        switch self {
        case .name: nil
        case .pid: Double(row.id)
        case .cpu: row.cpu
        case .gpu: row.gpu
        case .memory: row.memory
        case .upload: row.upload
        case .download: row.download
        case .read: row.read
        case .write: row.write
        }
    }

    func format(_ value: Double?, detail: Bool = false) -> String {
        guard let value else {return "—"}
        switch self {
        case .name: return ""
        case .pid: return String(Int(value))
        case .cpu, .gpu: return String(format:detail ? "%.1f%%" : "%.1f", value)
        case .memory: return byteText(value)
        default: return detail ? speedText(value) : byteText(value)
        }
    }

    static let resources = Array(allCases.dropFirst(2))
}

enum ProcessListID: Hashable {
    case application(String)
    case process(Int32, Identity?)
}

struct ProcessMember {
    let id: ProcessListID
    let index: Int
    let name: String
    let pid: Int32
    let path: String

    init(_ row: ProcessRow, index: Int) {
        id = .process(row.id, row.identity)
        self.index = index
        name = row.displayName
        pid = row.id
        path = row.path
    }

    func matches(_ query: String) -> Bool {
        name.localizedCaseInsensitiveContains(query) || String(pid).contains(query) || path.localizedCaseInsensitiveContains(query)
    }
}

struct ProcessApplication {
    struct Total {
        var value = 0.0
        var count = 0
    }

    let name: String
    let path: String
    let identifier: String?
    let memberCount: Int
    let totals: [ProcessColumn: Total]
    let includesPS: Bool
    var id: ProcessListID {.application(path)}
    var subtitle: String {L("\(memberCount) 个进程")}

    func matches(_ query: String) -> Bool {
        name.localizedCaseInsensitiveContains(query) || path.localizedCaseInsensitiveContains(query) ||
            identifier?.localizedCaseInsensitiveContains(query) == true
    }

    func value(_ column: ProcessColumn) -> Double? {totals[column]?.value}

    func isPartial(_ column: ProcessColumn) -> Bool {
        guard let total = totals[column] else {return false}
        return total.count < memberCount
    }
}

enum ProcessTableRow {
    case application(ProcessApplication)
    case process(ProcessMember, child: Bool)

    var id: ProcessListID {
        switch self {
        case .application(let app): app.id
        case .process(let member, _): member.id
        }
    }

    var name: String {
        switch self {
        case .application(let app): app.name
        case .process(let member, _): member.name
        }
    }

    func value(_ column: ProcessColumn, in rows: [ProcessRow]) -> Double? {
        switch self {
        case .application(let app): app.value(column)
        case .process(let member, _): column.value(rows[member.index])
        }
    }
}

struct ProcessList {
    var rows: [ProcessTableRow] = []
    var applications = 0
    var matchingProcesses = 0
    var allProcesses = 0

    func row(for id: ProcessListID?) -> ProcessTableRow? {
        guard let id else {return nil}
        return rows.first {$0.id == id}
    }
}

final class ProcessCatalog {
    private struct Options: Equatable {
        let mode: ProcessListMode
        let query: String
        let sort: ProcessColumn
        let ascending: Bool
        let expanded: Set<String>
        let language: AppLanguage
    }

    private struct BundleInfo {
        let name: String
        let identifier: String?
    }

    private struct Section {
        let row: ProcessTableRow
        var children: [ProcessTableRow] = []
    }

    private var result: (Options, ProcessList)?
    private var bundles: [String: BundleInfo] = [:]

    func invalidateSample() {result = nil}

    static func applicationPath(for executable: String) -> String? {
        guard executable.hasPrefix("/") else {return nil}
        var from = executable.startIndex
        while let range = executable.range(of: ".app/Contents/", options: .caseInsensitive, range: from..<executable.endIndex) {
            let end = executable.index(range.lowerBound, offsetBy: 4)
            let nameStart = executable[..<range.lowerBound].lastIndex(of: "/")
            if let nameStart, executable.index(after: nameStart) < range.lowerBound {
                return String(executable[..<end])
            }
            from = range.upperBound
        }
        return nil
    }

    func list(rows: [ProcessRow], mode: ProcessListMode, search: String, sort: ProcessColumn,
              ascending: Bool, expanded: Set<String>) -> ProcessList {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let options = Options(mode: mode, query: query, sort: sort, ascending: ascending, expanded: expanded, language: L10n.resolvedLanguage)
        if let result, result.0 == options {return result.1}

        let members = rows.enumerated().map {ProcessMember($0.element, index: $0.offset)}
        var grouped: [String: [ProcessMember]] = [:]
        var sections: [Section] = []
        var list = ProcessList(allProcesses: rows.count)

        for member in members {
            if mode == .applications, let path = Self.applicationPath(for: member.path) {
                grouped[path, default: []].append(member)
            } else if query.isEmpty || member.matches(query) {
                sections.append(Section(row: .process(member, child: false)))
                list.matchingProcesses += 1
            }
        }

        if mode == .applications {bundles = bundles.filter {grouped[$0.key] != nil}}
        for (path, members) in grouped {
            let bundle = bundleInfo(path)
            let app = application(path: path, bundle: bundle, members: members, rows: rows)
            let matches = query.isEmpty || app.matches(query) ? members : members.filter {$0.matches(query)}
            guard !matches.isEmpty else {continue}
            list.applications += 1
            list.matchingProcesses += matches.count
            var section = Section(row: .application(app))
            if expanded.contains(path) || !query.isEmpty {
                section.children = matches.map {.process($0, child: true)}.sorted(by: ordered)
            }
            sections.append(section)
        }
        list.rows = sections.sorted {ordered($0.row, $1.row)}.flatMap {[$0.row] + $0.children}
        result = (options, list)
        return list

        func ordered(_ a: ProcessTableRow, _ b: ProcessTableRow) -> Bool {
            if sort == .name {
                let comparison = a.name.localizedStandardCompare(b.name)
                if comparison != .orderedSame {return ascending ? comparison == .orderedAscending : comparison == .orderedDescending}
            } else {
                switch (a.value(sort, in: rows), b.value(sort, in: rows)) {
                case (let av?, let bv?) where av != bv: return ascending ? av < bv : av > bv
                case (_?, nil): return true
                case (nil, _?): return false
                default: break
                }
            }
            switch (a.id, b.id) {
            case (.application(let ap), .application(let bp)): return ap < bp
            case (.application, .process): return true
            case (.process, .application): return false
            case (.process(let ap, _), .process(let bp, _)): return ap < bp
            }
        }
    }

    private func bundleInfo(_ path: String) -> BundleInfo {
        if let info = bundles[path] {return info}
        let url = URL(fileURLWithPath: path, isDirectory: true)
        let bundle = Bundle(url: url)
        let name = [bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
                    bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String]
            .compactMap {$0}.first {!$0.isEmpty} ?? url.deletingPathExtension().lastPathComponent
        let info = BundleInfo(name: name, identifier: bundle?.bundleIdentifier)
        bundles[path] = info
        return info
    }

    private func application(path: String, bundle: BundleInfo, members: [ProcessMember], rows: [ProcessRow]) -> ProcessApplication {
        var totals: [ProcessColumn: ProcessApplication.Total] = [:]
        var includesPS = false
        for member in members {
            let row = rows[member.index]
            includesPS = includesPS || row.fallbackCPU || row.fallbackMemory
            for column in ProcessColumn.resources {
                if let value = column.value(row) {
                    totals[column, default: .init()].value += value
                    totals[column, default: .init()].count += 1
                }
            }
        }
        return ProcessApplication(name: bundle.name, path: path, identifier: bundle.identifier,
                                  memberCount: members.count, totals: totals, includesPS: includesPS)
    }
}
