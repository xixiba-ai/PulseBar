import AppKit
import SwiftUI

final class AppUpdates:ObservableObject {
    private static let preferenceKey = "PulseBar.automaticUpdateChecks"
    private static let lastCheckKey = "PulseBar.lastAutomaticUpdateCheck"
    private static let successKey = "PulseBar.lastSuccessfulCheck"
    @Published private(set) var lastSuccess: Date?
    private let defaults:UserDefaults
    private var timer:Timer?
    @Published var automaticallyChecks:Bool {
        didSet {
            defaults.set(automaticallyChecks,forKey:Self.preferenceKey)
            if automaticallyChecks {checkIfDue()}
        }
    }
    @Published private(set) var release:PulseBarRelease?
    @Published private(set) var busy = false
    @Published private(set) var message:LocalizedText?

    init(defaults:UserDefaults) {
        self.defaults = defaults
        lastSuccess = defaults.object(forKey:Self.successKey) as? Date
        automaticallyChecks = defaults.object(forKey:Self.preferenceKey) as? Bool ?? true
    }

    func start() {
        guard timer == nil else {return}
        let timer = Timer(timeInterval:3600,repeats:true) { [weak self] _ in self?.checkIfDue() }
        timer.tolerance = 300
        RunLoop.main.add(timer,forMode:.common)
        self.timer = timer
        checkIfDue()
    }

    deinit {timer?.invalidate()}

    private func checkIfDue() {
        let last = defaults.double(forKey:Self.lastCheckKey)
        let elapsed = Date().timeIntervalSince1970-last
        if automaticallyChecks && (elapsed >= 86400 || elapsed < 0) {check(manual:false)}
    }

    func check(manual:Bool = true) {
        guard !busy else {return}
        guard let currentText = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String,
              let current = ReleaseVersion(currentText) else {
            if manual {message = "无法读取当前版本"}
            return
        }
        busy = true
        if manual {message = "正在检查更新…"}
        defaults.set(Date().timeIntervalSince1970,forKey:Self.lastCheckKey)
        Task { @MainActor in
            defer {busy = false}
            do {
                let latest = try await UpdateTransport.latest()
                lastSuccess = Date()
                defaults.set(lastSuccess,forKey:Self.successKey)
                release = latest.version.map { $0 > current || ($0 == current && PulseBarAbout.isDevelopment) } == true ? latest : nil
                message = release == nil && manual ? "已是最新版本" : nil
            } catch {
                PerformanceDiagnostics.shared.recordError("软件更新", "无法检查更新，请稍后重试。")
                if manual {message = "无法检查更新，请稍后重试。"}
            }
        }
    }

    func offerInstallation(using dialogs:DashboardDialogs) {
        guard !busy,let release,let version = release.version,let zipName = release.zipName,
              let zipURL = release.assetURL(zipName,maximumBytes:UpdateInstaller.zipLimit),
              let checksumURL = release.assetURL(UpdateInstaller.checksumName,maximumBytes:UpdateInstaller.checksumLimit) else {return}
        let alert = NSAlert()
        alert.messageText = L("安装 PulseBar \(version.text)？")
        alert.informativeText = L("PulseBar 将下载并验证更新，然后退出并重新打开。")
        alert.addButton(withTitle:L("安装并重启"))
        alert.addButton(withTitle:L("取消"))
        dialogs.present(alert) { [weak self] answer in
            guard let self,answer == .alertFirstButtonReturn,!self.busy,
                  self.release?.version == version else {return}
            self.install(zipURL:zipURL,checksumURL:checksumURL,zipName:zipName,version:version)
        }
    }

    private func install(zipURL:URL,checksumURL:URL,zipName:String,version:ReleaseVersion) {
        busy = true
        message = "正在下载并验证更新…"
        let installed = Bundle.main.bundleURL
        Task { @MainActor in
            do {
                let staged = try await Task.detached(priority:.utility) {
                    let manifest = try await UpdateTransport.download(checksumURL,maximumBytes:UpdateInstaller.checksumLimit)
                    guard let checksum = UpdateInstaller.checksum(manifest,for:zipName) else {throw UpdateFailure.package}
                    let zip = try await UpdateTransport.download(zipURL,maximumBytes:UpdateInstaller.zipLimit)
                    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PulseBar-update-"+UUID().uuidString,isDirectory:true)
                    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
                    defer {try? FileManager.default.removeItem(at:directory)}
                    let app = try UpdateInstaller.extract(zip,checksum:checksum,version:version,into:directory)
                    if version == ReleaseVersion(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "") {
                        guard let candidate = Bundle(url:app),
                              candidate.object(forInfoDictionaryKey:"PulseBarChannel") as? String != "development",
                              let next = candidate.object(forInfoDictionaryKey:"CFBundleVersion") as? String,
                              let current = Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String,
                              let newBuild = Int(next), let oldBuild = Int(current), newBuild > oldBuild else {
                            throw UpdateFailure.package
                        }
                    }
                    return try UpdateInstaller.stage(app,for:installed,version:version)
                }.value
                guard !NSRunningApplication.runningApplications(withBundleIdentifier:UpdateInstaller.bundleID)
                    .contains(where:{$0.processIdentifier != getpid() && $0.bundleURL?.resolvingSymlinksInPath() == installed.resolvingSymlinksInPath()}) else {
                    try? FileManager.default.removeItem(at:staged.deletingLastPathComponent())
                    throw UpdateFailure.install
                }
                try UpdateInstaller.installAndRelaunch(staged,at:installed)
                NSApp.terminate(nil)
            } catch {
                switch error {
                case UpdateFailure.package:message = "更新包验证失败。请查看 GitHub 发布页。"
                case UpdateFailure.install:message = "无法替换当前应用。请关闭同一路径的其他实例，或从发布页手动安装。"
                default:message = "更新未完成，请重试或打开发布页。"
                }
                if let message { PerformanceDiagnostics.shared.recordError("软件更新",message) }
                busy = false
            }
        }
    }

    var hasInstallAssets:Bool {
        guard let release,let zip = release.zipName else {return false}
        return release.assetURL(zip,maximumBytes:UpdateInstaller.zipLimit) != nil &&
            release.assetURL(UpdateInstaller.checksumName,maximumBytes:UpdateInstaller.checksumLimit) != nil
    }
}

struct UpdateControls:View {
    @ObservedObject var updates:AppUpdates
    let dialogs:DashboardDialogs
    var settings = false

    var body:some View {
        if settings || updates.release != nil || updates.message != nil {
            if settings {
                HStack {
                    Text(PulseBarAbout.versionText() ?? "PulseBar")
                    Spacer()
                    if let date = updates.lastSuccess {
                        Text(L("上次成功检查 \(date.formatted(date:.abbreviated,time:.shortened))"))
                    }
                }.font(.callout).foregroundStyle(.secondary)
            }
            HStack(spacing:10) {
                if settings {
                    Toggle(L("自动检查更新"),isOn:$updates.automaticallyChecks)
                    Button(L("检查更新")) {updates.check()}.disabled(updates.busy)
                }
                if let message = updates.message {
                    Text(L(message)).font(.system(size:11)).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
                if let release = updates.release,let version = release.version {
                    Text(L("PulseBar \(version.text) 可用")).font(.system(size:11))
                    if let notes = release.notes {
                        Button(L("更新日志")) {
                            let alert = NSAlert()
                            alert.messageText = "PulseBar " + version.text
                            let scroll = NSTextView.scrollableTextView()
                            scroll.frame = NSRect(x:0,y:0,width:420,height:240)
                            if let view = scroll.documentView as? NSTextView {
                                view.isEditable = false
                                view.font = .systemFont(ofSize:13)
                                view.string = notes
                            }
                            alert.accessoryView = scroll
                            alert.addButton(withTitle:L("关闭"))
                            dialogs.present(alert)
                        }
                    }
                    if updates.hasInstallAssets {
                        Button(L("安装更新…")) {updates.offerInstallation(using:dialogs)}.disabled(updates.busy)
                    }
                    Button(L("查看发布页")) {NSWorkspace.shared.open(release.page)}
                } else if settings {
                    Button(L("查看发布页")) {NSWorkspace.shared.open(PulseBarRelease.releasesURL)}
                }
            }
        }
    }
}
