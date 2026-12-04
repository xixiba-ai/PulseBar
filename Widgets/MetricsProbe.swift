import Foundation

@main
struct MetricsProbe {
    static func main() async throws {
        let metrics = await WidgetMetrics.sample()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        print(String(decoding: try encoder.encode(metrics), as: UTF8.self))
        guard let cpu = metrics.cpuPercent, (0...100).contains(cpu),
              let used = metrics.memoryUsed, let total = metrics.memoryTotal, total > 0, used <= total,
              let received = metrics.networkReceiveBytesPerSecond, received >= 0,
              let sent = metrics.networkSendBytesPerSecond, sent >= 0,
              let free = metrics.storageAvailable, let disk = metrics.storageTotal, disk > 0, free <= disk else {
            throw NSError(domain: "PulseBarWidgetProbe", code: 1, userInfo: [NSLocalizedDescriptionKey: "One or more system readings are unavailable."])
        }
    }
}
