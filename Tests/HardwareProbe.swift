import Foundation

@main
struct HardwareProbe {
    static func main() {
        checkBluetoothParser()
        let provider = AdvancedProvider()
        var peakDuration = 0.0
        var result = AdvancedSnapshot()
        for index in 0..<30 {
            let start = ProcessInfo.processInfo.systemUptime
            result = provider.sample()
            peakDuration = max(peakDuration, ProcessInfo.processInfo.systemUptime - start)
            assert(result.perCoreCPU.allSatisfy { $0.isFinite && (0...100).contains($0) })
            assert(result.gpuUsage.map { (0...100).contains($0) } ?? true)
            assert(result.batteryHealth.map { (0...100).contains($0) } ?? true)
            assert(result.memoryPressure == nil, "A category must never become a fabricated percentage")
            assert(result.memoryPressureLevel.map { [1, 2, 4].contains($0) } ?? true)
            assert(Set(result.interfaces.map(\.id)).count == result.interfaces.count)
            assert(Set(result.volumes.map(\.id)).count == result.volumes.count)
            assert(result.volumes.allSatisfy { $0.totalBytes > 0 && $0.availableBytes <= $0.totalBytes })
            assert(result.readings.allSatisfy { $0.value?.isFinite ?? true })
            if index == 0 { assert(result.perCoreCPU.isEmpty, "First CPU sample is only a baseline") }
            if index < 29 { Thread.sleep(forTimeInterval: 0.1) }
        }
        assert(!result.perCoreCPU.isEmpty, "Two valid samples should expose logical core usage")
        print("cores=\(result.perCoreCPU.count) gpu=\(String(describing: result.gpuUsage)) cpuTemp=\(String(describing: result.cpuTemperature)) gpuTemp=\(String(describing: result.gpuTemperature)) fan=\(String(describing: result.fanRPM)) pressureLevel=\(String(describing: result.memoryPressureLevel))")
        print("interfaces=\(result.interfaces.count) volumes=\(result.volumes.count) readings=\(result.readings.count) peakSampleMs=\(String(format: "%.2f", peakDuration * 1000))")
        let bluetooth = result.readings.filter { $0.group == "蓝牙" }
        print("bluetoothBatteryValues=\(bluetooth.compactMap(\.value)) unavailableParts=\(bluetooth.filter { $0.value == nil }.count)")
        for reading in result.readings where ["cpu.temperature", "gpu.temperature", "fans.rpm", "battery.health", "bluetooth.battery", "memory.pressure"].contains(reading.id) {
            print("\(reading.id): \(reading.value.map { String(format: "%.1f", $0) } ?? "unavailable") \(reading.unit) · \(reading.detail)")
        }
    }

    private static func checkBluetoothParser() {
        let fixture = #"{"SPBluetoothDataType":[{"controller_properties":{},"device_connected":[{"Test AirPods Pro":{"device_minorType":"Headphones","device_batteryLevelLeft":"0%","device_batteryLevelRight":"90%","device_batteryLevelCase":"120%"}}],"device_not_connected":[{"Disconnected AirPods":{"device_batteryLevelRight":"99%"}}]}]}"#
        let rows = BluetoothBatteryProfiler.parse(Data(fixture.utf8))
        assert(rows.count == 3)
        assert(rows.first { $0.id.hasSuffix(".Left") }?.value == 0, "Real empty battery must be retained")
        assert(rows.first { $0.id.hasSuffix(".Right") }?.value == 90)
        assert(rows.first { $0.id.hasSuffix(".Case") }?.value == nil, "Out-of-range percentages must be unavailable")
        assert(!rows.contains { $0.title.contains("Disconnected") })
        let empty = BluetoothBatteryProfiler.parse(Data(#"{"SPBluetoothDataType":[{}]}"#.utf8))
        assert(empty.count == 1 && empty[0].value == nil && !empty[0].detail.isEmpty)
        assert(BluetoothBatteryProfiler.parse(Data("invalid".utf8)).allSatisfy { $0.value == nil })
    }
}
