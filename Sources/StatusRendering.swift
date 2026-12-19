import AppKit

struct MetricPresentation {
    var text = "—", second = "", fraction:Double? = nil, threshold:Double? = nil
    var series:[Double] = [], bars:[Double] = []
    var detail = "", severity:Int? = nil
}
func configuredBytes(_ value:Double?,_ c:BarComponent,speed:Bool = false) -> String {
    guard let value,value.isFinite,value >= 0 else { return "—" }
    var amount = value,unit = "B"
    switch c.unit {
    case .automatic:
        let units = ["B","KB","MB","GB","TB"];var i = 0
        while amount >= 1024 && i < units.count-1 { amount /= 1024;i += 1 };unit = units[i]
    case .bytes:break
    case .kilobytes:amount /= 1024;unit = "KB"
    case .megabytes:amount /= 1_048_576;unit = "MB"
    case .gigabytes:amount /= 1_073_741_824;unit = "GB"
    case .bits:
        amount *= 8;let units = ["bit","Kbit","Mbit","Gbit"];var i = 0
        while amount >= 1000 && i < units.count-1 { amount /= 1000;i += 1 };unit = units[i]
    }
    return String(format:"%.*f%@%@",c.precision,amount,unit,speed ? "/s" : "")
}
func presentation(_ c:BarComponent,_ s:Snapshot) -> MetricPresentation {
    var p = MetricPresentation();let decimals = c.precision
    func percent(_ value:Double?) { p.text = value.map {String(format:"%.*f%%",decimals,$0)} ?? "—";p.fraction = value.map {$0/100};p.threshold = value }
    func hardware(_ value:Double?,suffix:String,maximum:Double) { p.text = value.map {String(format:"%.*f%@",decimals,$0,suffix)} ?? "—";p.fraction = value.map {$0/maximum};p.threshold = value }
    switch c.metric {
    case .cpu:percent(s.cpu);p.series = s.cpuHistory
    case .cpuCores:
        percent(s.cpu);p.bars = s.advanced.perCoreCPU.map {$0/100};p.series = s.cpuHistory
        p.detail = L("逐核心 ") + s.advanced.perCoreCPU.map {String(format:"%.0f%%",$0)}.joined(separator:" · ")
    case .memory:p.text = configuredBytes(s.memoryTotal > 0 ? s.memory : nil,c);p.fraction = s.memoryTotal > 0 ? s.memory/s.memoryTotal : nil;p.threshold = p.fraction.map {$0*100};p.series = s.memoryHistory
    case .memoryPercent:percent(s.memoryTotal > 0 ? s.memory/s.memoryTotal*100 : nil);p.series = s.memoryHistory
    case .memoryPressure:
        if let level = s.advanced.memoryPressureLevel {p.text = level == 1 ? L("正常") : (level == 2 ? L("警告") : L("严重"));p.severity = level == 1 ? 0 : (level == 2 ? 1 : 2)}
        p.detail = L("内核分类信号，非使用率百分比")
    case .swap:p.text = configuredBytes(s.swap,c);p.fraction = s.memoryTotal > 0 ? s.swap/s.memoryTotal : nil;p.threshold = p.fraction.map {$0*100}
    case .diskUsed,.diskFree:
        let volume = s.advanced.volumes.first {$0.path == c.volumePath}
        if volume == nil && c.volumePath != "/System/Volumes/Data" {p.detail = L("所选卷未挂载：")+c.volumePath;break}
        let total = volume?.totalBytes ?? s.storageTotal,free = volume?.availableBytes ?? s.storageFree
        let value = c.metric == .diskFree ? free : max(0,total-free)
        p.text = configuredBytes(total > 0 ? value : nil,c);p.fraction = total > 0 ? value/total : nil;p.threshold = p.fraction.map {$0*100};p.detail = volume?.path ?? "/System/Volumes/Data"
    case .upload,.download,.network,.networkActivity:
        let up = s.upload,down = s.download
        if c.metric == .upload {p.text = configuredBytes(up,c,speed:true)}
        else if c.metric == .download {p.text = configuredBytes(down,c,speed:true)}
        else if c.metric == .networkActivity {p.text = up == nil && down == nil ? "—" : ((up ?? 0)+(down ?? 0)>0 ? L("传输中") : L("空闲"))}
        else {p.text = "↑"+configuredBytes(up,c,speed:true);p.second = "↓"+configuredBytes(down,c,speed:true)}
        let total = up == nil && down == nil ? nil : (up ?? 0)+(down ?? 0)
        let plotted = c.metric == .upload ? up : (c.metric == .download ? down : total)
        p.fraction = plotted.map {$0/c.graphScale};p.threshold = p.fraction.map {$0*100}
        p.series = (c.metric == .upload || c.metric == .download ? (s.metricHistory[c.metric.rawValue+"BPS"] ?? []) : s.netHistory).map {$0/c.graphScale};p.detail = L("统计接口：")+s.networkScope
        if c.metric == .network {p.bars = [up,down].compactMap {$0.map {$0/c.graphScale}};p.detail += " · ↑ \(speedText(up)) · ↓ \(speedText(down))"}
    case .vpn:p.text = s.vpnActive ? L("隧道活跃") : L("无活动隧道");p.detail = L("依据 utun / ipsec / ppp 活动接口。隧道可能属于 VPN、私密中继或其他服务，不证明 VPN 服务连接状态。")
    case .todayTraffic:p.text = configuredBytes(s.todayIn+s.todayOut,c);p.detail = L("今日运行监测期间：↑ \(byteText(s.todayOut)) · ↓ \(byteText(s.todayIn))")
    case .sessionTraffic:p.text = configuredBytes(s.sessionIn+s.sessionOut,c);p.detail = L("本次启动：↑ \(byteText(s.sessionOut)) · ↓ \(byteText(s.sessionIn))")
    case .uptime:
        let minutes = Int(s.uptime/60),days = minutes/1440
        p.text = days > 0 ? L("\(days)天 \(minutes%1440/60)时") : L("\(minutes/60)时 \(minutes%60)分")
    case .gpu:percent(s.advanced.gpuUsage)
    case .cpuTemperature:hardware(s.advanced.cpuTemperature,suffix:"℃",maximum:100)
    case .gpuTemperature:hardware(s.advanced.gpuTemperature,suffix:"℃",maximum:100)
    case .fan:hardware(s.advanced.fanRPM,suffix:"rpm",maximum:6000)
    case .battery:percent(s.battery.map {$0*100})
    case .batteryHealth:percent(s.advanced.batteryHealth)
    case .bluetooth:
        let reading = c.sensorID.isEmpty ? (s.advanced.readings.first {$0.group == "蓝牙" && $0.value != nil} ?? s.advanced.readings.first {$0.group == "蓝牙"}) : s.advanced.readings.first {$0.id == c.sensorID}
        percent(reading?.value);p.detail = reading.map {$0.title+" · "+$0.detail} ?? L("所选设备未连接或未公开电量")
        if let id = reading?.id {p.series = s.metricHistory["bluetooth:"+id] ?? []}
    case .label:p.text = c.customLabel.isEmpty ? "PulseBar" : c.customLabel
    }
    let historyKey = c.metric == .diskUsed || c.metric == .diskFree ? c.metric.rawValue+":"+c.volumePath : c.metric.rawValue
    if p.series.isEmpty {p.series = s.metricHistory[historyKey] ?? []}
    if p.bars.isEmpty,let fraction = p.fraction {p.bars = [fraction]}
    let sensorIDs:[Metric:String] = [.gpu:"gpu.usage",.cpuTemperature:"cpu.temperature",.gpuTemperature:"gpu.temperature",.fan:"fans.rpm",.battery:"battery.charge",.batteryHealth:"battery.health",.memoryPressure:"memory.pressure"]
    if let sensorID = sensorIDs[c.metric],let reading = s.advanced.readings.first(where:{$0.id == sensorID}) {p.detail = reading.detail}
    if p.detail.isEmpty {p.detail = c.metric.title}
    return p
}
enum StatusRenderer {
    static func color(_ c:BarComponent,_ p:MetricPresentation) -> NSColor {
        if c.automaticColor {
            let warning = c.warningColor.flatMap(NSColor.init(hex:)) ?? .systemOrange
            let critical = c.criticalColor.flatMap(NSColor.init(hex:)) ?? .systemRed
            if let severity = p.severity {
                if severity == 2 { return critical }
                if severity == 1 { return warning }
            } else if let value = p.threshold {
                if c.reverseThreshold ? value <= c.critical : value >= c.critical { return critical }
                if c.reverseThreshold ? value <= c.warning : value >= c.warning { return warning }
            }
        }
        return NSColor(hex:c.colorHex) ?? .systemTeal
    }
    static func image(components:[BarComponent],snapshot:Snapshot,monochrome:Bool = true) -> NSImage {
        let enabled = components.filter {$0.enabled}
        let width = max(22,enabled.reduce(0) {$0+$1.width}+Double(max(0,enabled.count-1))*2)
        let image = NSImage(size:NSSize(width:width,height:22));image.lockFocus()
        var offset = 0.0
        if enabled.isEmpty,let symbol = NSImage(systemSymbolName:"waveform.path.ecg",accessibilityDescription:"PulseBar") {symbol.draw(in:NSRect(x:3,y:3,width:16,height:16))}
        for component in enabled {
            draw(component,presentation(component,snapshot),in:NSRect(x:offset,y:0,width:component.width,height:22),monochrome:monochrome);offset += component.width+2
        }
        image.unlockFocus();image.isTemplate = monochrome;return image
    }
    private static func text(_ value:String,in rect:NSRect,font:NSFont,color:NSColor,alignment:NSTextAlignment = .center) {
        let paragraph = NSMutableParagraphStyle();paragraph.alignment = alignment;paragraph.lineBreakMode = .byTruncatingTail
        let attributed = NSAttributedString(string:value,attributes:[.font:font,.foregroundColor:color,.paragraphStyle:paragraph])
        let height = ceil(attributed.size().height)
        let y = ((rect.midY-height/2)*2).rounded()/2
        attributed.draw(in:NSRect(x:rect.minX,y:y,width:rect.width,height:height))
    }
    private static func draw(_ c:BarComponent,_ p:MetricPresentation,in rect:NSRect,monochrome:Bool) {
        let color = monochrome ? NSColor.black : color(c,p),font = NSFont.monospacedDigitSystemFont(ofSize:c.fontSize,weight:.medium)
        let label = c.customLabel.isEmpty ? c.metric.shortLabel : c.customLabel
        let value = c.showLabel && !label.isEmpty && c.metric != .label ? label+" "+p.text : p.text
        func number(in area:NSRect) {
            if p.second.isEmpty {text(value,in:area,font:font,color:color)}else {
                let small = NSFont.monospacedDigitSystemFont(ofSize:min(10,c.fontSize),weight:.medium)
                text(value,in:NSRect(x:area.minX,y:11,width:area.width,height:11),font:small,color:color)
                text(p.second,in:NSRect(x:area.minX,y:0,width:area.width,height:11),font:small,color:color)
            }
        }
        switch c.style {
        case .text:text(p.second.isEmpty ? value : value+" "+p.second,in:rect,font:font,color:color)
        case .iconValue:
            if let icon = NSImage(systemSymbolName:c.metric.icon,accessibilityDescription:nil) {
                let iconRect = NSRect(x:rect.minX,y:4,width:14,height:14)
                let tinted = NSImage(size:iconRect.size);tinted.lockFocus();icon.draw(in:NSRect(origin:.zero,size:iconRect.size));color.setFill();NSRect(origin:.zero,size:iconRect.size).fill(using:.sourceAtop);tinted.unlockFocus();tinted.draw(in:iconRect)
            }
            number(in:NSRect(x:rect.minX+18,y:rect.minY,width:rect.width-18,height:rect.height))
        case .twoLine:
            let small = NSFont.monospacedDigitSystemFont(ofSize:min(10,c.fontSize),weight:.medium)
            text(p.second.isEmpty ? (label.isEmpty ? c.metric.title : label) : value,in:NSRect(x:rect.minX,y:11,width:rect.width,height:11),font:small,color:color)
            text(p.second.isEmpty ? p.text : p.second,in:NSRect(x:rect.minX,y:0,width:rect.width,height:11),font:small,color:color)
        case .ring:
            let center = NSPoint(x:rect.minX+10,y:11),radius:CGFloat = 8
            let track = NSBezierPath(ovalIn:NSRect(x:center.x-radius,y:center.y-radius,width:16,height:16));track.lineWidth = 2;color.withAlphaComponent(0.22).setStroke();track.stroke()
            if let value = p.fraction {let arc = NSBezierPath();arc.lineWidth = 2.2;arc.lineCapStyle = .round;arc.appendArc(withCenter:center,radius:radius,startAngle:90,endAngle:90-CGFloat(min(1,max(0,value)))*360,clockwise:true);color.setStroke();arc.stroke()}
            number(in:NSRect(x:rect.minX+23,y:0,width:rect.width-23,height:22))
        case .sparkline:
            let plot = NSRect(x:rect.minX,y:3,width:min(40,rect.width*0.4),height:16)
            if p.series.count > 1 {
                let path = NSBezierPath();path.lineWidth = 1.4
                for (i,v) in p.series.suffix(40).enumerated() {let point = NSPoint(x:plot.minX+CGFloat(i)/CGFloat(min(40,p.series.count)-1)*plot.width,y:plot.minY+CGFloat(min(1,max(0,v)))*plot.height);if i == 0 {path.move(to:point)}else {path.line(to:point)}}
                color.setStroke();path.stroke()
            }
            number(in:NSRect(x:plot.maxX+5,y:0,width:rect.maxX-plot.maxX-5,height:22))
        case .bars:
            let values = Array(p.bars.prefix(64)),count = max(1,values.count),gap = min(2,rect.width/Double(count)*0.25),width = max(0.1,(rect.width-Double(count-1)*gap)/Double(count))
            if values.isEmpty {text("—",in:rect,font:font,color:color)}
            for (i,v) in values.enumerated() {let x = rect.minX+Double(i)*(width+gap);color.withAlphaComponent(0.16).setFill();NSBezierPath(roundedRect:NSRect(x:x,y:2,width:width,height:18),xRadius:1,yRadius:1).fill();color.setFill();NSBezierPath(roundedRect:NSRect(x:x,y:2,width:width,height:max(1,min(1,max(0,v))*18)),xRadius:1,yRadius:1).fill()}
        }
    }
}
