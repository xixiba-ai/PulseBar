import AppKit

enum PulseBarAbout {
    static var isDevelopment: Bool {
        Bundle.main.object(forInfoDictionaryKey:"PulseBarChannel") as? String == "development"
    }
    static var channel: String { isDevelopment ? L("开发版") : L("正式版") }

    static func versionText(bundle:Bundle = .main) -> String? {
        let version = bundle.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String
        let build = bundle.object(forInfoDictionaryKey:"CFBundleVersion") as? String
        switch (version.flatMap {$0.isEmpty ? nil : $0},build.flatMap {$0.isEmpty ? nil : $0}) {
        case let (version?,build?):return L("版本 \(version)（构建 \(build)）") + " · " + channel
        case let (version?,nil):return L("版本 \(version)")
        case let (nil,build?):return L("构建 \(build)")
        case (nil,nil):return nil
        }
    }

    static func alert() -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.icon = NSApp.applicationIconImage
        alert.messageText = "PulseBar"
        alert.window.title = L("关于 PulseBar")
        let description = L("在状态栏查看 Mac 的实时资源使用情况、进程与历史图表。")
        let data = L("监测数据来自本机，历史记录保存在本机。可选的配置文件夹同步仅包含设置，不含历史和进程数据；云端传输由所选文件夹服务负责。")
        alert.informativeText = [versionText(),description,data].compactMap {$0}.joined(separator:"\n\n")
        alert.addButton(withTitle:L("关闭"))
        return alert
    }
}
