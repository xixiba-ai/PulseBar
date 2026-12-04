import Foundation

/// Opt-in settings exchange through a user-selected folder. Cloud upload is performed by
/// the folder's provider (for example iCloud Drive), never by PulseBar itself.
final class FolderSyncEngine {
    struct Envelope: Codable {
        let format: Int
        let writer: String
        let revision: String
        let modified: Date
        let configuration: Data
    }
    private static let bookmarkKey = "PulseBar.settingsFolder.bookmark"
    private static let writerKey = "PulseBar.settingsFolder.writer"
    private let queue = DispatchQueue(label: "PulseBar.settingsFolder", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var directory: URL?
    private var activeScope: URL?
    private var callback: ((AppConfiguration) -> Void)?
    private var latest: Envelope?
    private var lastPayload: Data?
    private var applyingRemote = false
    private var generation = UUID()
    private let writer: String
    private let defaults: UserDefaults
    private(set) var folderURL: URL?
    var onStatus: ((String) -> Void)?
    private var statusText: LocalizedText?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let saved = defaults.string(forKey: Self.writerKey), UUID(uuidString: saved) != nil {
            writer = saved
        } else {
            writer = UUID().uuidString
            defaults.set(writer, forKey: Self.writerKey)
        }
    }

    func start(folderURL: URL, onExternalConfiguration: @escaping (AppConfiguration) -> Void) throws {
        precondition(Thread.isMainThread)
        let accessed = folderURL.startAccessingSecurityScopedResource()
        let owned = folderURL.appendingPathComponent("PulseBar Settings", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: owned, withIntermediateDirectories: true)
            let bookmark = try folderURL.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            stopInternal(clearPreference: false)
            self.folderURL = folderURL
            activeScope = accessed ? folderURL : nil
            defaults.set(bookmark, forKey: Self.bookmarkKey)
            queue.sync {
                directory = owned; callback = onExternalConfiguration
                latest = nil; lastPayload = nil; applyingRemote = false; generation = UUID()
                scan()
                let source = DispatchSource.makeTimerSource(queue: queue)
                source.schedule(deadline: .now() + 10, repeating: 10, leeway: .seconds(1))
                source.setEventHandler { [weak self] in self?.scan() }
                timer = source; source.resume()
            }
            report("已连接配置文件夹；云端传输由文件夹服务负责")
        } catch {
            if accessed { folderURL.stopAccessingSecurityScopedResource() }
            throw error
        }
    }

    @discardableResult
    func restore(onExternalConfiguration: @escaping (AppConfiguration) -> Void) -> Bool {
        precondition(Thread.isMainThread)
        guard let data = defaults.data(forKey: Self.bookmarkKey) else { return false }
        do {
            var stale = false
            let url = try URL(resolvingBookmarkData: data, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)
            try start(folderURL: url, onExternalConfiguration: onExternalConfiguration)
            return true
        } catch {
            report("配置文件夹暂不可用：\(localizedErrorText(error))")
            return false
        }
    }

    func publish(configuration: AppConfiguration) {
        var portable = configuration
        // Login registration and interface names belong to this Mac, not to a display preset.
        portable.launchAtLogin = false
        portable.networkInterfaces = []
        queue.async { [weak self] in
            guard let self, let directory = self.directory, !self.applyingRemote else { return }
            do {
                let payload = try ConfigurationStore.encode(portable)
                guard payload != self.lastPayload else { return }
                let envelope = Envelope(format: 1, writer: self.writer, revision: UUID().uuidString,
                                        modified: Date(), configuration: payload)
                let data = try JSONEncoder().encode(envelope)
                let file = directory.appendingPathComponent("settings-\(self.writer).json")
                try data.write(to: file, options: .atomic)
                self.latest = envelope; self.lastPayload = payload
                self.report("配置已写入同步文件夹 · \(Date().formatted(date: .omitted, time: .shortened))")
            } catch { self.report("配置写入失败：\(localizedErrorText(error))") }
        }
    }

    func stop() {
        precondition(Thread.isMainThread)
        stopInternal(clearPreference: true)
        report("配置同步已关闭；文件夹中的已有文件保留")
    }

    private func stopInternal(clearPreference: Bool) {
        queue.sync {
            timer?.cancel(); timer = nil; directory = nil; callback = nil
            latest = nil; lastPayload = nil; applyingRemote = false; generation = UUID()
        }
        activeScope?.stopAccessingSecurityScopedResource(); activeScope = nil; folderURL = nil
        if clearPreference { defaults.removeObject(forKey: Self.bookmarkKey) }
    }

    private func report(_ message: LocalizedText) {
        DispatchQueue.main.async { [weak self] in
            self?.statusText = message
            self?.onStatus?(L(message))
        }
    }

    /// Called on the UI thread after changing the app language; no disk or sync work.
    func refreshLocalizedStatus() {
        precondition(Thread.isMainThread)
        if let statusText { onStatus?(L(statusText)) }
    }

    static func newer(_ a: Envelope, than b: Envelope) -> Bool {
        a.modified == b.modified ? a.revision > b.revision : a.modified > b.modified
    }

    static func decodeEnvelope(_ data: Data, now: Date = Date()) throws -> Envelope {
        guard data.count <= 1_500_000 else { throw syncError("同步文件超过大小限制") }
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        guard envelope.format == 1, UUID(uuidString: envelope.writer) != nil,
              UUID(uuidString: envelope.revision) != nil,
              envelope.modified.timeIntervalSince1970.isFinite,
              envelope.modified <= now.addingTimeInterval(300) else {
            throw syncError("同步文件版本或时间不受支持")
        }
        _ = try ConfigurationStore.decode(envelope.configuration)
        return envelope
    }

    private static func syncError(_ text: LocalizedText) -> AppLocalizationError {
        AppLocalizationError(message: text)
    }

    private func scan() {
        guard let directory, !applyingRemote else { return }
        do {
            let files = try FileManager.default.contentsOfDirectory(at: directory,
                includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]).filter { $0.lastPathComponent.hasPrefix("settings-") && $0.pathExtension == "json" }
            guard files.count <= 128 else { report("同步文件过多，请使用专门的 PulseBar 配置文件夹"); return }
            var winner = latest
            var invalid = 0
            for file in files {
                do {
                    let info = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
                    guard info.isRegularFile == true, info.isSymbolicLink != true,
                          let bytes = info.fileSize, bytes <= 1_500_000 else { continue }
                    let envelope = try Self.decodeEnvelope(Data(contentsOf: file))
                    if winner == nil || Self.newer(envelope, than: winner!) { winner = envelope }
                } catch { invalid += 1 }
            }
            guard let winner, winner.revision != latest?.revision else {
                if invalid > 0 { report("已忽略 \(invalid) 个无效同步文件；本机配置未改变") }
                return
            }
            latest = winner
            lastPayload = winner.configuration
            // Restore our own latest copy too: the folder may be newer than local defaults.
            var incoming = try ConfigurationStore.decode(winner.configuration)
            let local = ConfigurationStore.load(defaults:defaults)
            incoming.launchAtLogin = local.launchAtLogin
            incoming.networkInterfaces = local.networkInterfaces
            applyingRemote = true
            let token = generation
            let apply = callback
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let valid = self.queue.sync { self.generation == token && self.directory != nil }
                guard valid else { return }
                apply?(incoming)
                self.queue.async {
                    guard self.generation == token else { return }
                    self.applyingRemote = false
                    self.report("已采用同步文件夹中的最新配置")
                }
            }
        } catch { report("配置文件夹读取失败：\(localizedErrorText(error))") }
    }
}
