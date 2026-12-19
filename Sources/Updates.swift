import AppKit
import CryptoKit
import Darwin
import Security

struct ReleaseVersion:Comparable {
    let text:String
    private let numbers:[Int]

    init?(_ value:String) {
        let text = value.hasPrefix("v") ? String(value.dropFirst()) : value
        let parts = text.split(separator:".",omittingEmptySubsequences:false)
        guard parts.count == 3,
              parts.allSatisfy({!$0.isEmpty && $0.count <= 9 && $0.utf8.allSatisfy { (48...57).contains($0) }}) else {return nil}
        self.text = text
        numbers = parts.compactMap {Int($0)}
    }

    static func == (lhs:Self,rhs:Self) -> Bool {lhs.numbers == rhs.numbers}
    static func < (lhs:Self,rhs:Self) -> Bool {lhs.numbers.lexicographicallyPrecedes(rhs.numbers)}
}

struct PulseBarRelease:Decodable {
    static let repository = "xixiba-ai/PulseBar"
    static let releasesURL = URL(string:"https://github.com/\(repository)/releases")!
    static let latestURL = URL(string:"https://api.github.com/repos/\(repository)/releases/latest")!

    var body: String? = nil
    var notes: String? {
        guard let text = body?.trimmingCharacters(in:.whitespacesAndNewlines), !text.isEmpty else { return nil }
        return String(text.prefix(12000))
    }
    let tag_name:String
    let draft:Bool
    let prerelease:Bool
    let assets:[Asset]
    struct Asset:Decodable {
        let name:String
        let size:Int
    }

    var version:ReleaseVersion? {draft || prerelease ? nil : ReleaseVersion(tag_name)}
    var zipName:String? {version.map {"PulseBar-\($0.text).zip"}}
    var page:URL {Self.releasesURL.appendingPathComponent("tag").appendingPathComponent(tag_name)}

    func assetURL(_ name:String,maximumBytes:Int) -> URL? {
        guard version != nil,
              assets.contains(where:{$0.name == name && (1...maximumBytes).contains($0.size)}) else {return nil}
        return Self.releasesURL.appendingPathComponent("download").appendingPathComponent(tag_name).appendingPathComponent(name)
    }
}

enum UpdateFailure:Error {
    case download, package, install
}

final class UpdateRedirects:NSObject,URLSessionTaskDelegate {
    static func allows(_ url:URL?) -> Bool {
        guard let url,url.scheme == "https",url.user == nil,url.password == nil,
              url.port == nil || url.port == 443,let host = url.host else {return false}
        return ["api.github.com","github.com","release-assets.githubusercontent.com","objects.githubusercontent.com"].contains(host)
    }

    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping (URLRequest?) -> Void) {
        completionHandler(Self.allows(request.url) ? request : nil)
    }
}

enum UpdateTransport {
    private static let session:URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 180
        return URLSession(configuration:configuration,delegate:UpdateRedirects(),delegateQueue:nil)
    }()

    static func download(_ url:URL,maximumBytes:Int) async throws -> Data {
        let (file,response) = try await session.download(from:url)
        defer {try? FileManager.default.removeItem(at:file)}
        guard let http = response as? HTTPURLResponse,http.statusCode == 200,UpdateRedirects.allows(http.url),
              let size = try file.resourceValues(forKeys:[.fileSizeKey]).fileSize,(1...maximumBytes).contains(size) else {
            throw UpdateFailure.download
        }
        return try Data(contentsOf:file)
    }

    static func latest() async throws -> PulseBarRelease {
        let data = try await download(PulseBarRelease.latestURL,maximumBytes:1_048_576)
        return try JSONDecoder().decode(PulseBarRelease.self,from:data)
    }
}

enum UpdateInstaller {
    static let zipLimit = 64 * 1024 * 1024
    static let checksumLimit = 32 * 1024
    static let checksumName = "SHA256SUMS.txt"
    static let bundleID = "local.pulsebar.monitor"

    static func checksum(_ manifest:Data,for filename:String) -> String? {
        guard let text = String(data:manifest,encoding:.utf8) else {return nil}
        let matches = text.split(whereSeparator:\.isNewline).compactMap { line -> String? in
            let fields = line.split(maxSplits:1,whereSeparator:\.isWhitespace)
            guard fields.count == 2,
                  fields[0].utf8.count == 64,fields[0].utf8.allSatisfy({(48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)}) else {return nil}
            let name = fields[1].trimmingCharacters(in:.whitespaces)
            guard name == filename || name == "*"+filename else {return nil}
            return fields[0].lowercased()
        }
        return matches.count == 1 ? matches[0] : nil
    }

    static func extract(_ zip:Data,checksum expected:String,version:ReleaseVersion,into directory:URL) throws -> URL {
        let actual = SHA256.hash(data:zip).map {String(format:"%02x",$0)}.joined()
        guard actual == expected else {throw UpdateFailure.package}
        let archive = directory.appendingPathComponent("PulseBar.zip")
        let unpacked = directory.appendingPathComponent("Unpacked",isDirectory:true)
        try zip.write(to:archive)
        try run("/usr/bin/ditto",["-x","-k",archive.path,unpacked.path],failure:.package)
        let app = unpacked.appendingPathComponent("PulseBar.app",isDirectory:true)
        try verify(app,version:version)
        return app
    }

    static func verify(_ app:URL,version:ReleaseVersion,team:String? = nil) throws {
        let values = try app.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
        guard values.isDirectory == true,values.isSymbolicLink == false,let bundle = Bundle(url:app),
              bundle.bundleIdentifier == bundleID,
              bundle.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String == version.text,
              bundle.object(forInfoDictionaryKey:"CFBundleExecutable") as? String == "PulseBar",
              let executable = bundle.executableURL,FileManager.default.isExecutableFile(atPath:executable.path),
              bundle.executableArchitectures?.contains(NSNumber(value:CPU_TYPE_ARM64)) == true else {
            throw UpdateFailure.package
        }
        var requirement = "identifier \"\(bundleID)\""
        if let team {
            requirement += " and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        }
        try run("/usr/bin/codesign",["--verify","--deep","--strict","-R="+requirement,app.path],failure:.package)
    }

    static func installedTeam(at app:URL) throws -> String? {
        var code:SecStaticCode?
        var information:CFDictionary?
        guard SecStaticCodeCreateWithPath(app as CFURL,[],&code) == errSecSuccess,let code,
              SecCodeCopySigningInformation(code,SecCSFlags(rawValue:kSecCSSigningInformation),&information) == errSecSuccess,
              let values = information as? [String:Any],let flags = values[kSecCodeInfoFlags as String] as? UInt32 else {
            throw UpdateFailure.install
        }
        if flags & 0x2 != 0 {return nil} // CS_ADHOC
        guard let team = values[kSecCodeInfoTeamIdentifier as String] as? String,
              team.range(of:"^[A-Z0-9]{10}$",options:.regularExpression) != nil else {throw UpdateFailure.install}
        return team
    }

    static func stage(_ app:URL,for installed:URL,version:ReleaseVersion) throws -> URL {
        let manager = FileManager.default
        let parent = installed.deletingLastPathComponent()
        let values = try installed.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
        guard installed.pathExtension == "app",values.isDirectory == true,values.isSymbolicLink == false,
              !installed.pathComponents.contains("AppTranslocation"),manager.isWritableFile(atPath:parent.path) else {
            throw UpdateFailure.install
        }
        let team = try installedTeam(at:installed)
        let directory = try manager.url(for:.itemReplacementDirectory,in:.userDomainMask,appropriateFor:installed,create:true)
        do {
            let replacement = directory.appendingPathComponent("PulseBar.app",isDirectory:true)
            try manager.copyItem(at:app,to:replacement)
            try verify(replacement,version:version,team:team)
            return replacement
        } catch {
            try? manager.removeItem(at:directory)
            throw error
        }
    }

    static func exchange(_ installed:URL,_ replacement:URL) throws {
        guard renamex_np(installed.path,replacement.path,UInt32(RENAME_SWAP)) == 0 else {throw UpdateFailure.install}
    }

    static func installAndRelaunch(_ replacement:URL,at installed:URL) throws {
        let directory = replacement.deletingLastPathComponent()
        // Keep the old bundle alive until its process releases the sampler and flushes history.
        do {try exchange(installed,replacement)} catch {
            try? FileManager.default.removeItem(at:directory)
            throw error
        }
        let ticket = UUID().uuidString
        let launcher = Process()
        launcher.executableURL = replacement.appendingPathComponent("Contents/MacOS/PulseBar")
        launcher.arguments = ["--watch-update", String(getpid()), installed.path, ticket]
        do {
            try Data(installed.standardizedFileURL.path.utf8).write(to:directory.appendingPathComponent(ticket),options:.withoutOverwriting)
            try launcher.run()
        } catch {
            try exchange(installed,replacement)
            try? FileManager.default.removeItem(at:directory)
            throw UpdateFailure.install
        }
    }

    private static func run(_ program:String,_ arguments:[String],failure:UpdateFailure) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath:program)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {throw failure}
    }
}

// Runs from the exchanged old bundle. Keep it until Launch Services has
// finished opening the new application and the process has stayed alive.
extension UpdateInstaller {
    static func watchUpdate(arguments: [String]) -> Int32 {
        guard arguments.count == 5, UUID(uuidString:arguments[4]) != nil, let parent = Int32(arguments[2]), parent > 1 else { return 1 }
        let old = Bundle.main.bundleURL.standardizedFileURL
        let target = URL(fileURLWithPath: arguments[3]).standardizedFileURL
        let ticket = old.deletingLastPathComponent().appendingPathComponent(arguments[4])
        guard (try? Data(contentsOf:ticket)) == Data(target.path.utf8),
              old != target, old.lastPathComponent == "PulseBar.app",
              target.pathExtension == "app", Bundle.main.bundleIdentifier == bundleID,
              let candidate = Bundle(url:target), candidate.bundleIdentifier == bundleID,
              let identity = try? target.resourceValues(forKeys:[.fileResourceIdentifierKey]).fileResourceIdentifier,
              let versionText = candidate.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String,
              let version = ReleaseVersion(versionText) else { return 1 }
        do {
            try FileManager.default.removeItem(at:ticket)
            try verify(target,version:version,team:installedTeam(at:old))
            for _ in 0..<120 where kill(parent,0) == 0 { Thread.sleep(forTimeInterval:0.5) }
            guard kill(parent,0) != 0 else { return 1 }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance = true
            configuration.activates = false
            var finished = false
            var launched: NSRunningApplication?
            NSWorkspace.shared.openApplication(at:target, configuration:configuration) { application, _ in
                DispatchQueue.main.async {
                    launched = application
                    finished = true
                }
            }
            let deadline = Date().addingTimeInterval(45)
            while !finished && Date() < deadline { RunLoop.current.run(until:Date().addingTimeInterval(0.1)) }
            guard finished else { return 1 }
            if let launched {
                for _ in 0..<50 {
                    if launched.isTerminated { break }
                    RunLoop.current.run(until:Date().addingTimeInterval(0.1))
                }
                if !launched.isTerminated {
                    try? FileManager.default.removeItem(at:old)
                    return 0
                }
            }
            // Another installer may already have changed the destination.
            let current = try target.resourceValues(forKeys:[.fileResourceIdentifierKey])
            guard identity.isEqual(current.fileResourceIdentifier),
                  !NSRunningApplication.runningApplications(withBundleIdentifier:bundleID)
                    .contains(where: { $0.bundleURL?.standardizedFileURL == target && !$0.isTerminated }) else { return 1 }
            try exchange(target,old)
            try run("/usr/bin/open",["-n",target.path],failure:.install)
            return 0
        } catch {
            return 1
        }
    }
}
