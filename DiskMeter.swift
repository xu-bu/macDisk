import Cocoa
import IOKit

// Menu bar disk meter: ring icon + % used; hover tooltip shows read/write speed.

func fmtSize(_ b: Double) -> String {
    let gb = b / 1_000_000_000 // decimal GB, same as Finder
    return gb >= 1000 ? String(format: "%.2f TB", gb / 1000) : String(format: "%.0f GB", gb)
}

func diskUsedTotal() -> (used: Double, total: Double)? {
    guard let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
          let t = v.volumeTotalCapacity, let a = v.volumeAvailableCapacityForImportantUsage, t > 0 else { return nil }
    return (Double(t) - Double(a), Double(t))
}

func diskUsedFraction() -> Double {
    var st = statfs()
    guard statfs("/System/Volumes/Data", &st) == 0 || statfs("/", &st) == 0 else { return 0 }
    let total = Double(st.f_blocks) * Double(st.f_bsize)
    // Use "important usage" available (matches Finder, counts purgeable space as free).
    let url = URL(fileURLWithPath: "/")
    if let v = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
       let t = v.volumeTotalCapacity, let a = v.volumeAvailableCapacityForImportantUsage, t > 0 {
        return max(0, min(1, 1 - Double(a) / Double(t)))
    }
    let free = Double(st.f_bavail) * Double(st.f_bsize)
    return total > 0 ? 1 - free / total : 0
}

/// Cumulative bytes read/written across all physical block storage drivers.
func diskByteCounters() -> (read: UInt64, write: UInt64) {
    var r: UInt64 = 0, w: UInt64 = 0
    var it: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &it) == KERN_SUCCESS else { return (0, 0) }
    defer { IOObjectRelease(it) }
    while case let svc = IOIteratorNext(it), svc != 0 {
        defer { IOObjectRelease(svc) }
        if let p = IORegistryEntryCreateCFProperty(svc, "Statistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] {
            r += (p["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            w += (p["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
        }
    }
    return (r, w)
}

func fmtRate(_ bps: Double) -> String {
    let units = ["B/s", "KB/s", "MB/s", "GB/s"]
    var v = bps, i = 0
    while v >= 1024 && i < units.count - 1 { v /= 1024; i += 1 }
    return String(format: i == 0 ? "%.0f %@" : "%.1f %@", v, units[i])
}

func ringImage(fraction: Double) -> NSImage {
    let size = NSSize(width: 18, height: 18)
    let img = NSImage(size: size, flipped: false) { rect in
        let c = NSPoint(x: rect.midX, y: rect.midY)
        let radius: CGFloat = 6.5
        NSColor.black.withAlphaComponent(0.3).setStroke()
        let bg = NSBezierPath(); bg.lineWidth = 2.5
        bg.appendArc(withCenter: c, radius: radius, startAngle: 0, endAngle: 360)
        bg.stroke()
        NSColor.black.setStroke()
        let fg = NSBezierPath(); fg.lineWidth = 2.5; fg.lineCapStyle = .round
        fg.appendArc(withCenter: c, radius: radius, startAngle: 90, endAngle: 90 - CGFloat(360 * fraction), clockwise: true)
        fg.stroke()
        return true
    }
    img.isTemplate = true // adapts to light/dark menu bar
    return img
}

final class App: NSObject, NSApplicationDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var last = diskByteCounters()
    var lastTime = Date()
    var timer: Timer?
    let usedItem = NSMenuItem(), readItem = NSMenuItem(), writeItem = NSMenuItem()

    func applicationDidFinishLaunching(_ n: Notification) {
        let menu = NSMenu()
        for i in [usedItem, readItem, writeItem] { i.action = #selector(noop); i.target = self; menu.addItem(i) }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit DiskMeter", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        item.button?.imagePosition = .imageLeft
        tick()
        timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer!, forMode: .common)
    }

    @objc func noop() {}

    func tick() {
        let now = Date(), cur = diskByteCounters()
        let dt = max(now.timeIntervalSince(lastTime), 0.001)
        let rSpeed = Double(cur.read &- last.read) / dt
        let wSpeed = Double(cur.write &- last.write) / dt
        last = cur; lastTime = now

        let f = diskUsedFraction()
        let pct = Int((f * 100).rounded())
        if let u = diskUsedTotal() {
            usedItem.title = "Disk used: \(fmtSize(u.used)) / \(fmtSize(u.total)) (\(pct)%)"
        } else {
            usedItem.title = "Disk used: \(pct)%"
        }
        readItem.title = "Read:  \(fmtRate(rSpeed))"
        writeItem.title = "Write: \(fmtRate(wSpeed))"
        if let b = item.button {
            b.image = ringImage(fraction: f)
            b.title = String(format: " %.0f%%", f * 100)
            b.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            b.toolTip = "Disk used: \(Int((f * 100).rounded()))%\nRead:  \(fmtRate(rSpeed))\nWrite: \(fmtRate(wSpeed))"
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory) // no Dock icon
let delegate = App()
app.delegate = delegate
app.run()
