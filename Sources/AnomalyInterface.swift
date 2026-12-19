import SwiftUI
import UserNotifications

struct AnomalySettingsView: View {
    @ObservedObject var model: MonitorModel
    @State private var authorization: UNAuthorizationStatus?

    private var preferences: AnomalyPreferences { model.configuration.alerts ?? .init() }

    var body: some View {
        GroupBox(L("异常记录与通知")) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(AnomalyKind.allCases) { kind in
                    HStack(spacing: 12) {
                        Toggle(isOn: ruleBinding(kind, \.enabled)) {
                            Label(kind.title, systemImage: kind.icon)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: 12) {
                            thresholdField(kind)
                            HStack(spacing: 5) {
                                Text(L("持续秒数"))
                                TextField(L("持续秒数"), value: ruleBinding(kind, \.duration), format: .number)
                                    .labelsHidden().frame(width: 55)
                            }
                        }.disabled(!preferences[kind].enabled)
                    }
                }
                Divider()
                Toggle(L("发送本机通知"), isOn: Binding(
                    get: { preferences.notificationsEnabled },
                    set: { value in
                        var settings = preferences
                        settings.notificationsEnabled = value
                        model.configuration.alerts = settings
                        if value, authorization == .notDetermined { requestPermission() }
                    }
                ))
                if preferences.notificationsEnabled {
                    if authorization == .notDetermined {
                        Button(L("允许通知…"), action: requestPermission)
                    } else if authorization == .denied {
                        Text(L("请在系统设置的「通知」中允许 PulseBar。"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text(L("持续异常只记录一次。同类通知至少间隔 15 分钟。"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
        .onAppear(perform: refreshPermission)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermission()
        }
    }

    @ViewBuilder private func thresholdField(_ kind: AnomalyKind) -> some View {
        if kind == .memoryPressure {
            Picker(kind.thresholdTitle, selection: ruleBinding(kind, \.threshold)) {
                Text(L("警告")).tag(2.0)
                Text(L("严重")).tag(4.0)
            }.labelsHidden().accessibilityLabel(kind.thresholdTitle)
        } else {
            HStack(spacing: 5) {
                Text(kind.thresholdTitle)
                TextField(kind.thresholdTitle, value: ruleBinding(kind, \.threshold), format: .number)
                    .labelsHidden().frame(width: 65)
            }
        }
    }

    private func ruleBinding<Value>(_ kind: AnomalyKind, _ field: WritableKeyPath<AnomalyRule, Value>) -> Binding<Value> {
        Binding(
            get: { preferences[kind][keyPath: field] },
            set: { value in
                var settings = preferences
                settings[kind][keyPath: field] = value
                model.configuration.alerts = settings
            }
        )
    }

    private func refreshPermission() {
        AnomalyNotifications.shared.status { authorization = $0 }
    }

    private func requestPermission() {
        AnomalyNotifications.shared.requestAuthorization { authorization = $0 }
    }
}

struct AnomalyEventsView: View {
    @ObservedObject var model: MonitorModel

    var body: some View {
        let events = HistoryStore.shared.events()
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(L("异常事件"), systemImage: "waveform.path.ecg").font(.headline)
                Spacer()
                Button(L("告警设置")) { model.section = "settings" }
            }
            if events.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.circle").font(.system(size: 28))
                    Text(L("暂无异常事件"))
                    Text(L("超过设定阈值并持续达到设定时间时，PulseBar 会在本机记录事件。"))
                        .font(.caption)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let selected = events.first(where: { $0.id == model.selectedAnomalyID }) ?? events.first
                HStack(alignment: .top, spacing: 12) {
                    List(events, selection: $model.selectedAnomalyID) { event in
                        VStack(alignment: .leading, spacing: 4) {
                            Label(event.kind.title, systemImage: event.kind.icon)
                            Text(event.start.formatted(anomalyDateStyle))
                                .font(.caption).foregroundStyle(.secondary)
                        }.tag(event.id)
                    }.frame(minWidth: 235, idealWidth: 265, maxWidth: 310)
                    if let selected {
                        ScrollView { AnomalyEventDetail(event: selected) }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .onAppear {
                    if model.selectedAnomalyID == nil { model.selectedAnomalyID = events.first?.id }
                }
            }
        }
    }
}

private struct AnomalyEventDetail: View {
    let event: AnomalyEvent

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Label(event.kind.title, systemImage: event.kind.icon).font(.headline)
                    detail(L("开始时间"), event.start.formatted(anomalyDateStyle))
                    detail(L("最近观测"), event.lastSeen.formatted(anomalyDateStyle))
                    detail(L("持续秒数"), Int(event.duration).formatted(.number.locale(L10n.locale)))
                    detail(event.kind == .lowDisk ? L("最低可用空间") : L("异常峰值"), event.kind.formatValue(event.peak))
                    detail(L("观测时间"), event.peakTime.formatted(anomalyDateStyle))
                }.padding(5)
            }
            GroupBox(L("主要进程")) {
                VStack(alignment: .leading, spacing: 8) {
                    if let captured = event.processTime, !event.processes.isEmpty {
                        Text(L("进程采样时间：\(captured.formatted(anomalyDateStyle))"))
                            .font(.caption).foregroundStyle(.secondary)
                        ForEach(event.processes) { process in
                            HStack {
                                Text(process.title).fontWeight(.medium).lineLimit(1)
                                Text("PID \(process.id)").foregroundStyle(.secondary)
                                Spacer()
                                Text(event.kind.formatProcessValue(process.value)).monospacedDigit()
                                if process.estimated {
                                    Text(L("ps 估计")).foregroundStyle(.secondary)
                                }
                            }.font(.callout)
                        }
                        if event.kind == .lowDisk {
                            Text(L("进程按采样时的存储 I/O 排序，无法据此判断磁盘空间由哪个进程占用。"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        Text(L("此事件没有可用的进程读数。")).foregroundStyle(.secondary)
                    }
                }.padding(5).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func detail(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }.font(.callout)
    }
}

private var anomalyDateStyle: Date.FormatStyle {
    Date.FormatStyle(date: .abbreviated, time: .standard).locale(L10n.locale)
}
