import Foundation

func runUpdateSelfTests(releaseFolder:String?) -> Int32 {
    var failures = 0
    func check(_ condition:@autoclosure () -> Bool,_ name:String) {
        let passed = condition()
        if !passed {failures += 1}
        print("\(passed ? "PASS" : "FAIL") \(name)")
    }

    let fixture = Data("""
        {"tag_name":"v2.10.1","body":"  New features  ","draft":false,"prerelease":false,"assets":[
          {"name":"PulseBar-2.10.1.zip","size":5432},{"name":"SHA256SUMS.txt","size":80}
        ]}
        """.utf8)
    check(ReleaseVersion("2.9.99")! < ReleaseVersion("v2.10.0")!,"Versions compare numerically")
    check(ReleaseVersion("2.2.3-beta") == nil && ReleaseVersion("v../2.2.3") == nil,"Prerelease and malformed tags are rejected")
    let release = try? JSONDecoder().decode(PulseBarRelease.self,from:fixture)
    check(release?.notes == "New features","Release notes are trimmed for display")
    check(UpdateInstaller.watchUpdate(arguments:["PulseBar","--watch-update","0","/Applications/PulseBar.app"]) != 0,"Missing update handoff is rejected")
    let asset = release?.assetURL("PulseBar-2.10.1.zip",maximumBytes:UpdateInstaller.zipLimit)
    check(asset?.absoluteString == "https://github.com/xixiba-ai/PulseBar/releases/download/v2.10.1/PulseBar-2.10.1.zip","Stable ZIP is fetched from the project release")
    check(release?.assetURL("PulseBar-2.10.1.zip",maximumBytes:100) == nil,"Oversized release assets are refused")
    let prerelease = try? JSONDecoder().decode(PulseBarRelease.self,from:Data(String(decoding:fixture,as:UTF8.self).replacingOccurrences(of:"\"prerelease\":false",with:"\"prerelease\":true").utf8))
    check(prerelease?.version == nil,"Prerelease API flag excludes numeric tags")
    check(!UpdateRedirects.allows(URL(string:"http://github.com/test")) &&
          !UpdateRedirects.allows(URL(string:"https://github.com.example.com/test")) &&
          UpdateRedirects.allows(URL(string:"https://release-assets.githubusercontent.com/test")),"Download redirects require HTTPS and a GitHub release host")
    let digest = String(repeating:"a",count:64)
    let standardChecksum = Data("\(digest)  PulseBar-2.10.1.zip\n".utf8)
    check(UpdateInstaller.checksum(standardChecksum,for:"PulseBar-2.10.1.zip") == digest,"Standard two-space shasum lines are accepted")

    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PulseBar-update-test-"+UUID().uuidString,isDirectory:true)
    defer {try? FileManager.default.removeItem(at:directory)}
    do {
        let manager = FileManager.default
        try manager.createDirectory(at:directory,withIntermediateDirectories:false)
        let installed = directory.appendingPathComponent("Stable.app",isDirectory:true)
        let candidate = directory.appendingPathComponent("Candidate.app",isDirectory:true)
        try manager.createDirectory(at:installed,withIntermediateDirectories:false)
        try manager.createDirectory(at:candidate,withIntermediateDirectories:false)
        let marker = "OldVersion"
        try Data().write(to:installed.appendingPathComponent(marker))
        try UpdateInstaller.exchange(installed,candidate)
        check(!manager.fileExists(atPath:installed.appendingPathComponent(marker).path) &&
              manager.fileExists(atPath:candidate.appendingPathComponent(marker).path),"Atomic exchange preserves the old bundle as a backup")
        try UpdateInstaller.exchange(installed,candidate)
        check(manager.fileExists(atPath:installed.appendingPathComponent(marker).path),"Atomic rollback restores the old bundle")
        if let releaseFolder {
            let folder = URL(fileURLWithPath:releaseFolder,isDirectory:true)
            guard let version = ReleaseVersion(folder.lastPathComponent) else {throw UpdateFailure.package}
            let zipName = "PulseBar-\(version.text).zip"
            let manifest = try Data(contentsOf:folder.appendingPathComponent(UpdateInstaller.checksumName))
            let zip = try Data(contentsOf:folder.appendingPathComponent(zipName))
            guard let checksum = UpdateInstaller.checksum(manifest,for:zipName) else {throw UpdateFailure.package}
            check(UpdateInstaller.checksum(manifest + manifest,for:zipName) == nil,"Duplicate checksum records are rejected")
            let result = try? UpdateInstaller.extract(zip + Data([0]),checksum:checksum,version:version,into:directory)
            check(result == nil && !manager.fileExists(atPath:directory.appendingPathComponent("PulseBar.zip").path),"Modified bytes are rejected before extraction")
            let app = try UpdateInstaller.extract(zip,checksum:checksum,version:version,into:directory)
            let staged = try UpdateInstaller.stage(app,for:app,version:version)
            defer {try? manager.removeItem(at:staged.deletingLastPathComponent())}
            check(manager.fileExists(atPath:staged.path),"Local release checksum, bundle, signature, architecture and staging validated")
        }
    } catch {
        print("FAIL Update installation fixture: \(error)")
        failures += 1
    }
    return failures == 0 ? 0 : 1
}
