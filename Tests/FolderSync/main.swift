import Foundation
import AppKit
let suite = "PulseBar.folder-sync-test." + UUID().uuidString
let defaults = UserDefaults(suiteName:suite)!
defer {defaults.removePersistentDomain(forName:suite)}
var failures = 0
func check(_ value: Bool, _ name: String) { print("\(value ? "PASS" : "FAIL") \(name)"); if !value { failures += 1 } }
func pump(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
let config = AppConfiguration.preset("网络")
let payload = try ConfigurationStore.encode(config)
let envelope = FolderSyncEngine.Envelope(format: 1, writer: UUID().uuidString, revision: UUID().uuidString, modified: Date(), configuration: payload)
let bytes = try JSONEncoder().encode(envelope)
check((try FolderSyncEngine.decodeEnvelope(bytes)).configuration == payload, "Sync envelope round trip")
let future = FolderSyncEngine.Envelope(format:1,writer:envelope.writer,revision:envelope.revision,modified:Date().addingTimeInterval(7200),configuration:payload)
check((try? FolderSyncEngine.decodeEnvelope(JSONEncoder().encode(future))) == nil,"Far-future remote revision rejected")
check((try? FolderSyncEngine.decodeEnvelope(Data(repeating:0,count:1_500_001))) == nil,"Oversized sync input rejected")
let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PulseBarSyncTest-"+UUID().uuidString)
try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
defer { try? FileManager.default.removeItem(at:dir) }
let owned=dir.appendingPathComponent("PulseBar Settings")
try FileManager.default.createDirectory(at:owned,withIntermediateDirectories:true)
try bytes.write(to:owned.appendingPathComponent("settings-remote.json"))
var local=AppConfiguration();local.launchAtLogin=true;local.networkInterfaces=["en99"]
ConfigurationStore.save(local,defaults:defaults)
var received:AppConfiguration?
let engine=FolderSyncEngine(defaults:defaults)
try engine.start(folderURL:dir) { c in received=c; engine.publish(configuration:c) }
engine.publish(configuration:local)
pump(0.2)
check(received?.components == config.components,"Existing folder config is applied")
check(received?.launchAtLogin == true && received?.networkInterfaces == ["en99"],"Local startup and interface selections preserved")
check(try FileManager.default.contentsOfDirectory(atPath:owned.path).count == 1,"Initial publish and remote callback do not echo or overwrite remote")
var changed=config;changed.sampleInterval=5
engine.publish(configuration:changed)
pump(0.2)
let files=try FileManager.default.contentsOfDirectory(at:owned,includingPropertiesForKeys:nil)
check(files.count == 2,"Local changes use separate device-owned file")
let ownFile=files.first{$0.lastPathComponent != "settings-remote.json"}!
let ownEnvelope=try FolderSyncEngine.decodeEnvelope(Data(contentsOf:ownFile))
let ownConfiguration=try ConfigurationStore.decode(ownEnvelope.configuration)
check(ownConfiguration.sampleInterval == 5 && !ownConfiguration.launchAtLogin && ownConfiguration.networkInterfaces.isEmpty,"Published settings omit machine-specific startup and interfaces")
engine.stop()
check(FileManager.default.fileExists(atPath:ownFile.path),"Stopping sync preserves user files")
print("\(failures) failures")
exit(failures == 0 ? 0 : 1)
