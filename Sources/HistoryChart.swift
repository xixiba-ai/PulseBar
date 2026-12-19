import SwiftUI

struct HistoryChartSeries {
    struct Reading {
        let value: Double
        let peak: HistoryPeak?
    }

    struct PlotPoint {
        let minute: Double
        let value: Double
        let count: Int
    }

    struct Peak {
        let sample: HistoryPeak
        let isMinuteValue: Bool
    }

    var readings: [Double: Reading] = [:]
    var segments: [[PlotPoint]] = []
    var domain: Range<Double>?
    var peak: Peak?
    var minimum = 0.0
    var maximum = 1.0

    init(points: [HistoryPoint] = [], key: String = "", selection: Range<Double>? = nil) {
        let selected = points.filter { selection?.contains($0.minute) ?? true }.sorted { $0.minute < $1.minute }
        guard let first = selected.first?.minute, let last = selected.last?.minute else { return }
        let range = selection ?? first..<(last + 60)
        domain = range
        let minutesPerBucket = max(1, ceil((range.upperBound - range.lowerBound) / (60 * 500)))
        let bucketWidth = 60 * minutesPerBucket
        var priorMinute = -Double.infinity
        for point in selected {
            guard let value = point.values[key], value.isFinite else { continue }
            let sample = point.peaks?[key]
            readings[point.minute] = Reading(value: value, peak: sample)
            minimum = min(minimum, value)
            maximum = max(maximum, value, sample?.value ?? value)
            let candidate = sample ?? HistoryPeak(value: value, timestamp: point.minute)
            if candidate.value > (peak?.sample.value ?? -.infinity) {
                peak = Peak(sample: candidate, isMinuteValue: sample == nil)
            }
            if point.minute - priorMinute > 60 {
                segments.append([])
            }
            let bucket = floor((point.minute - range.lowerBound) / bucketWidth)
            let segment = segments.count - 1
            if let prior = segments[segment].last,
               floor((prior.minute - range.lowerBound) / bucketWidth) == bucket {
                let count = prior.count + 1
                segments[segment][segments[segment].count - 1] = PlotPoint(
                    minute: prior.minute, value: prior.value + (value - prior.value) / Double(count), count: count
                )
            } else {
                segments[segment].append(PlotPoint(minute: point.minute, value: value, count: 1))
            }
            priorMinute = point.minute
        }
    }

    func selection(from start: Double, to end: Double) -> Range<Double>? {
        guard let domain else { return nil }
        let left = max(domain.lowerBound, floor(min(start, end) / 60) * 60)
        let right = min(domain.upperBound, ceil(max(start, end) / 60) * 60)
        guard right > left, left > domain.lowerBound || right < domain.upperBound else { return nil }
        return left..<right
    }
}

struct HistoryChart: View {
    let series: HistoryChartSeries
    let key: String
    let style: String
    let color: Color
    let onSelect: (Range<Double>) -> Void

    @State private var hoverX: CGFloat?
    @State private var dragRange: ClosedRange<CGFloat>?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                peakLabel
                Spacer()
                if !series.readings.isEmpty { Text(L("拖动框选时间段")).foregroundStyle(.secondary) }
            }
            .font(.caption)
            GeometryReader { geometry in
                ZStack(alignment: .topLeading) {
                    Canvas { context, size in
                        drawGrid(context: context, size: size)
                        guard let domain = series.domain else { return }
                        drawSeries(context: context, size: size, domain: domain)
                    }
                    if series.readings.isEmpty {
                        Text(L("所选指标尚无可读取的历史数据"))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let domain = series.domain {
                        overlay(domain: domain, size: geometry.size)
                    }
                }.clipped()
            }
            .accessibilityLabel(L("历史指标图表"))
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private var peakLabel: some View {
        if let peak = series.peak {
            let value = format(peak.sample.value)
            let time = chartTime(peak.sample.timestamp, exact: !peak.isMinuteValue)
            Label(peak.isMinuteValue ? L("最高分钟值 \(value) · \(time)") : L("采样峰值 \(value) · \(time)"),
                  systemImage: "diamond.fill")
                .monospacedDigit()
        }
    }

    private func overlay(domain: Range<Double>, size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            if let dragRange {
                let left = max(0, dragRange.lowerBound)
                let right = min(size.width, dragRange.upperBound)
                Rectangle().fill(color.opacity(0.16))
                    .overlay(Rectangle().strokeBorder(color.opacity(0.55), lineWidth: 1))
                    .frame(width: max(0, right - left), height: size.height)
                    .offset(x: left)
                    .allowsHitTesting(false)
            } else if let hoverX {
                let timestamp = time(at: hoverX, width: size.width, domain: domain)
                let minute = min(domain.upperBound - 60, floor(timestamp / 60) * 60)
                let reading = series.readings[minute]
                let x = position(minute, value: reading?.value ?? 0, size: size, domain: domain).x
                Rectangle().fill(.secondary.opacity(0.55)).frame(width: 1, height: size.height).offset(x: x)
                if let reading {
                    Circle().fill(color).frame(width: 7, height: 7)
                        .position(position(minute, value: reading.value, size: size, domain: domain))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(chartTime(minute)).foregroundStyle(.secondary)
                    if let reading {
                        let value = format(reading.value)
                        Text(key == "memory_pressure_level" ? L("分钟最高压力 \(value)") : L("分钟均值 \(value)"))
                        if let peak = reading.peak, key != "memory_pressure_level" {
                            Text(L("分钟内采样峰值 \(format(peak.value))"))
                        }
                    } else {
                        Text(L("该分钟暂无数据"))
                    }
                }
                .font(.caption)
                .monospacedDigit()
                .padding(8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7))
                .frame(width: 165, alignment: .leading)
                .offset(x: min(max(0, size.width - 165), x + 10), y: 8)
                .allowsHitTesting(false)
            }
            Color.clear.contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point): hoverX = point.x
                    case .ended: hoverX = nil
                    }
                }
                .gesture(DragGesture(minimumDistance: 6)
                    .onChanged { gesture in
                        let start = gesture.startLocation.x, end = gesture.location.x
                        dragRange = min(start, end)...max(start, end)
                    }
                    .onEnded { gesture in
                        dragRange = nil
                        hoverX = nil
                        let start = time(at: gesture.startLocation.x, width: size.width, domain: domain)
                        let end = time(at: gesture.location.x, width: size.width, domain: domain)
                        if let selection = series.selection(from: start, to: end) { onSelect(selection) }
                    })
        }
    }

    private func drawGrid(context: GraphicsContext, size: CGSize) {
        var grid = Path()
        for index in 0...4 {
            let y = size.height * CGFloat(index) / 4
            grid.move(to: CGPoint(x: 0, y: y))
            grid.addLine(to: CGPoint(x: size.width, y: y))
        }
        context.stroke(grid, with: .color(.primary.opacity(0.08)), lineWidth: 1)
    }

    private func drawSeries(context: GraphicsContext, size: CGSize, domain: Range<Double>) {
        let baseline = position(domain.lowerBound, value: 0, size: size, domain: domain).y
        let barWidth = max(1, size.width / max(1, (domain.upperBound - domain.lowerBound) / 60) * 0.75)
        var bars = Path(), line = Path(), area = Path(), isolated = Path()
        for segment in series.segments {
            let positions = segment.map { position($0.minute, value: $0.value, size: size, domain: domain) }
            guard let first = positions.first, let last = positions.last else { continue }
            if style == "bars" {
                for (sample, point) in zip(segment, positions) {
                    bars.addRect(CGRect(x: point.x, y: min(point.y, baseline),
                                        width: barWidth * CGFloat(sample.count), height: abs(point.y - baseline)))
                }
            } else {
                line.move(to: first)
                area.move(to: CGPoint(x: first.x, y: baseline))
                for point in positions {
                    line.addLine(to: point)
                    area.addLine(to: point)
                }
                area.addLine(to: CGPoint(x: last.x, y: baseline))
                area.closeSubpath()
                if positions.count == 1 {
                    isolated.addEllipse(in: CGRect(x: first.x - 2, y: first.y - 2, width: 4, height: 4))
                }
            }
        }
        if style == "area" { context.fill(area, with: .color(color.opacity(0.15))) }
        context.fill(bars, with: .color(color.opacity(0.8)))
        context.fill(isolated, with: .color(color))
        context.stroke(line, with: .color(color), lineWidth: 2)
        if let peak = series.peak {
            let point = position(peak.sample.timestamp, value: peak.sample.value, size: size, domain: domain)
            var marker = Path()
            marker.move(to: CGPoint(x: point.x, y: point.y - 5))
            marker.addLine(to: CGPoint(x: point.x + 5, y: point.y))
            marker.addLine(to: CGPoint(x: point.x, y: point.y + 5))
            marker.addLine(to: CGPoint(x: point.x - 5, y: point.y))
            marker.closeSubpath()
            context.fill(marker, with: .color(.primary))
        }
    }

    private func position(_ time: Double, value: Double, size: CGSize, domain: Range<Double>) -> CGPoint {
        let x = 6 + CGFloat((time - domain.lowerBound) / (domain.upperBound - domain.lowerBound)) * max(0, size.width - 12)
        let y = 6 + CGFloat((series.maximum - value) / (series.maximum - series.minimum)) * max(0, size.height - 12)
        return CGPoint(x: x, y: y)
    }

    private func time(at x: CGFloat, width: CGFloat, domain: Range<Double>) -> Double {
        let fraction = max(0, min(1, (x - 6) / max(1, width - 12)))
        return domain.lowerBound + Double(fraction) * (domain.upperBound - domain.lowerBound)
    }

    private func format(_ value: Double) -> String {
        if key == "memory_pressure_level" { return AnomalyKind.memoryPressure.formatValue(value) }
        if key.hasSuffix("_bps") { return speedText(value) }
        if key.hasSuffix("_bytes") { return byteText(value) }
        let number = value.formatted(.number.precision(.fractionLength(1)).locale(L10n.locale))
        if key.hasSuffix("_percent") { return number + "%" }
        if key.hasSuffix("_rpm") { return number + " RPM" }
        if key.hasSuffix("_c") { return number + " ℃" }
        return number
    }
}

func chartTime(_ timestamp: Double, exact: Bool = false) -> String {
    Date(timeIntervalSince1970: timestamp)
        .formatted(Date.FormatStyle(date: .abbreviated, time: exact ? .standard : .shortened).locale(L10n.locale))
}
