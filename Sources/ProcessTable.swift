import AppKit
import SwiftUI

struct ProcessTable: NSViewRepresentable {
    let model: MonitorModel
    let list: ProcessList

    func makeCoordinator() -> Coordinator {Coordinator(model: model)}

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let table = ApplicationProcessTable()
        table.delegate = context.coordinator
        table.dataSource = context.coordinator
        table.rowHeight = 27
        table.intercellSpacing = NSSize(width: 8, height: 0)
        table.backgroundColor = .clear
        table.style = .plain
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = true
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        for key in ProcessColumn.allCases {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key.rawValue))
            column.title = key.title
            column.width = key.width
            column.minWidth = key == .name ? 100 : 45
            column.sortDescriptorPrototype = NSSortDescriptor(key: key.rawValue, ascending: key.sortsAscendingByDefault)
            table.addTableColumn(column)
        }
        table.sortDescriptors = [NSSortDescriptor(key: model.sortColumn.rawValue, ascending: model.ascending)]
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.doubleClick(_:))
        table.onDisclosureKey = { [weak coordinator = context.coordinator] expanded in
            coordinator?.discloseSelectedApplication(expanded: expanded) ?? false
        }
        scroll.documentView = table
        context.coordinator.table = table
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.model = model
        coordinator.rows = list.rows
        coordinator.processes = model.snapshot.rows
        guard let table = coordinator.table else {return}
        for column in table.tableColumns {
            if let key = ProcessColumn(rawValue: column.identifier.rawValue) {column.title = key.title}
        }
        table.setAccessibilityLabel(L("进程资源列表"))
        coordinator.updating = true
        table.sortDescriptors = [NSSortDescriptor(key: model.sortColumn.rawValue, ascending: model.ascending)]
        table.reloadData()
        if let index = list.rows.firstIndex(where: {$0.id == model.processSelection}) {
            table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        } else {
            table.deselectAll(nil)
        }
        coordinator.updating = false
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var model: MonitorModel
        var rows: [ProcessTableRow] = []
        var processes: [ProcessRow] = []
        weak var table: NSTableView?
        var updating = false

        init(model: MonitorModel) {self.model = model}

        func numberOfRows(in tableView: NSTableView) -> Int {rows.count}

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row index: Int) -> NSView? {
            guard rows.indices.contains(index), let column, let key = ProcessColumn(rawValue: column.identifier.rawValue) else {return nil}
            let row = rows[index]
            if key == .name {
                let cell = tableView.makeView(withIdentifier: column.identifier, owner: self) as? ProcessNameCell ?? ProcessNameCell()
                cell.identifier = column.identifier
                switch row {
                case .application(let app):
                    let expanded = model.expandedApplications.contains(app.path) || model.isSearchingProcesses
                    cell.configure(name: app.name, detail: app.subtitle, help: app.path, child: false,
                                   path: app.path, expanded: expanded, canToggle: !model.isSearchingProcesses)
                    cell.disclosure.target = self
                    cell.disclosure.action = #selector(toggleApplication(_:))
                case .process(let member, let child):
                    let process = processes[member.index]
                    cell.configure(name: member.name, detail: "", help: "PID \(member.pid) · \(process.state)\n\(member.path)",
                                   child: child)
                }
                return cell
            }

            let cell = tableView.makeView(withIdentifier: column.identifier, owner: self) as? NSTableCellView ?? {
                let cell = NSTableCellView()
                cell.identifier = column.identifier
                let field = NSTextField(labelWithString: "")
                field.translatesAutoresizingMaskIntoConstraints = false
                field.lineBreakMode = .byTruncatingTail
                field.alignment = .right
                field.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
                cell.addSubview(field)
                cell.textField = field
                NSLayoutConstraint.activate([
                    field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 3),
                    field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -3),
                    field.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
                ])
                return cell
            }()
            let value = row.value(key, in: processes)
            let partial: Bool
            if case .application(let app) = row {partial = app.isPartial(key)} else {partial = false}
            let formatted = key.format(value) + (partial ? "*" : "")
            cell.textField?.stringValue = formatted
            cell.textField?.textColor = value == nil ? .tertiaryLabelColor : (key == .cpu && (value ?? 0) > 50 ? .systemOrange : .labelColor)
            if partial {cell.toolTip = L("只有部分成员提供此指标")}
            else if key == .gpu {cell.toolTip = L("GPU 时间比例：驱动累计 GPU 时间的区间差值；并行队列可超过 100%。— 表示预热、驱动未公开、身份不可用或计数变化。")}
            else if value == nil && key != .pid {cell.toolTip = L("首轮预热、无连接、权限不足或数据过期")}
            else {cell.toolTip = nil}
            cell.setAccessibilityLabel(partial ? "\(column.title) · \(formatted) · \(L("只有部分成员提供此指标"))" : "\(column.title) · \(formatted)")
            return cell
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating, let index = table?.selectedRow else {return}
            model.selectProcess(rows.indices.contains(index) ? rows[index].id : nil)
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
            guard !updating, let descriptor = tableView.sortDescriptors.first, let key = descriptor.key,
                  let column = ProcessColumn(rawValue: key) else {return}
            if model.sortColumn != column {model.sortColumn = column}
            if model.ascending != descriptor.ascending {model.ascending = descriptor.ascending}
        }

        @objc func doubleClick(_ sender: NSTableView) {
            if let event = NSApp.currentEvent, event.type == .leftMouseUp || event.type == .leftMouseDown,
               event.clickCount == 2 {
                guard rows.indices.contains(sender.clickedRow), rows[sender.clickedRow].id == model.processSelection else {return}
            }
            if case .application(let path) = model.processSelection, !model.isSearchingProcesses {
                model.toggleApplication(path)
            } else {
                model.showProcessDetails(from: sender.window)
            }
        }

        @objc func toggleApplication(_ sender: NSButton) {
            guard let path = (sender.superview as? ProcessNameCell)?.path else {return}
            model.toggleApplication(path)
        }

        func discloseSelectedApplication(expanded: Bool) -> Bool {
            guard case .application(let path) = model.processSelection, !model.isSearchingProcesses else {return false}
            if model.expandedApplications.contains(path) != expanded {model.toggleApplication(path)}
            return true
        }
    }
}

private final class ApplicationProcessTable: NSTableView {
    var onDisclosureKey: ((Bool) -> Bool)?

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123, 124:
            guard onDisclosureKey?(event.keyCode == 124) == true else {super.keyDown(with: event); return}
        default:
            super.keyDown(with: event)
        }
    }
}

private final class ProcessNameCell: NSTableCellView {
    let disclosure = NSButton(frame: .zero)
    private let nameField = NSTextField(labelWithString: "")
    private let detailField = NSTextField(labelWithString: "")
    private var nameLeading: NSLayoutConstraint!
    private(set) var path: String?

    init() {
        super.init(frame: .zero)
        for view in [disclosure, nameField, detailField] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        disclosure.isBordered = false
        disclosure.imagePosition = .imageOnly
        detailField.font = .systemFont(ofSize: 9)
        detailField.textColor = .secondaryLabelColor
        detailField.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        nameField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameField.lineBreakMode = .byTruncatingTail
        textField = nameField
        nameLeading = nameField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3)
        NSLayoutConstraint.activate([
            disclosure.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
            disclosure.centerYAnchor.constraint(equalTo: centerYAnchor),
            disclosure.widthAnchor.constraint(equalToConstant: 16),
            disclosure.heightAnchor.constraint(equalToConstant: 20),
            nameLeading,
            nameField.centerYAnchor.constraint(equalTo: centerYAnchor),
            detailField.leadingAnchor.constraint(greaterThanOrEqualTo: nameField.trailingAnchor, constant: 4),
            detailField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
            detailField.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {nil}

    func configure(name: String, detail: String, help: String, child: Bool,
                   path: String? = nil, expanded: Bool = false, canToggle: Bool = false) {
        self.path = path
        nameLeading.constant = child ? 28 : (path == nil ? 3 : 20)
        nameField.stringValue = name
        nameField.font = .systemFont(ofSize: 11, weight: path == nil ? .regular : .semibold)
        detailField.stringValue = detail
        detailField.isHidden = detail.isEmpty
        disclosure.isHidden = path == nil
        disclosure.isEnabled = canToggle
        if path != nil {
            let action = expanded ? L("折叠应用进程") : L("展开应用进程")
            disclosure.image = NSImage(systemSymbolName: expanded ? "chevron.down" : "chevron.right", accessibilityDescription: action)?
                .withSymbolConfiguration(.init(pointSize: 8, weight: .semibold))
            disclosure.toolTip = canToggle ? action : L("搜索时显示匹配的成员进程")
            disclosure.setAccessibilityLabel(action)
            disclosure.setAccessibilityValue(expanded ? 1 : 0)
        }
        toolTip = help
        setAccessibilityLabel(detail.isEmpty ? name : "\(name) · \(detail)")
    }
}
