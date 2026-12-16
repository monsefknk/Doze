import AppKit
import DozeKit
import SwiftUI

/// `Doze -snapshot <folder>` renders the README images from sample data and exits.
@MainActor
enum Snapshots {
    static func render(to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let now = Date()
        func a(_ pid: Int32, _ p: String, _ type: String, _ name: String, _ ago: TimeInterval) -> PowerAssertion {
            PowerAssertion(pid: pid, process: p, type: type, name: name, started: now - ago)
        }
        let busy = SleepStatus([
            a(101, "Safari", "PreventUserIdleDisplaySleep", "Playing video", 47 * 60),
            a(102, "caffeinate", "PreventUserIdleSystemSleep", "caffeinate command-line tool", 2 * 3600 + 14 * 60),
            a(103, "Music", "PreventUserIdleSystemSleep", "com.apple.audio.context", 12 * 60),
            a(104, "apsd", "ApplePushServiceTask", "push", 5),
        ])
        let cal = Calendar.current
        func at(_ daysAgo: Int, _ h: Int, _ m: Int) -> Date {
            cal.date(bySettingHour: h, minute: m, second: 0, of: cal.date(byAdding: .day, value: -daysAgo, to: now)!)!
        }
        let sessions = [
            SleepSession(start: at(1, 23, 42), end: at(0, 7, 15), startCharge: 81, endCharge: 74, onBatteryThroughout: true,
                         darkWakes: 38, causes: [("Scheduled background work", 21), ("Wi-Fi or Bluetooth", 12), ("Maintenance (Power Nap, network upkeep)", 5)], wokeBy: "Lid opened"),
            SleepSession(start: at(1, 13, 5), end: at(1, 14, 20), startCharge: 64, endCharge: 64, onBatteryThroughout: true,
                         darkWakes: 2, causes: [("Scheduled background work", 2)], wokeBy: "Lid opened"),
            SleepSession(start: at(2, 22, 58), end: at(1, 8, 2), startCharge: 90, endCharge: 77, onBatteryThroughout: true,
                         darkWakes: 61, causes: [("Network traffic (Wi-Fi)", 40), ("Scheduled background work", 21)], wokeBy: "Lid opened"),
            SleepSession(start: at(3, 23, 30), end: at(2, 7, 40), startCharge: 55, endCharge: 100, onBatteryThroughout: false,
                         darkWakes: 44, causes: [("Maintenance (Power Nap, network upkeep)", 30)], wokeBy: "Lid opened"),
        ]
        let shots: [(String, MenuContent)] = [
            ("busy", MenuContent(status: busy, sessions: sessions, readingLog: false, now: now)),
            ("calm", MenuContent(status: SleepStatus([]), sessions: sessions, readingLog: false, now: now)),
        ]
        for (name, content) in shots {
            for dark in [false, true] {
                let view = MenuView(content: content, canQuit: { $0.process != "caffeinate" })
                    .background(dark ? Color(white: 0.16) : Color(white: 0.96))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .environment(\.colorScheme, dark ? .dark : .light)
                let url = folder.appending(path: "\(name)-\(dark ? "dark" : "light").png")
                write(view, dark: dark, to: url)
            }
        }
    }

    /// Draws through a real (off-screen) window. ImageRenderer dims text in an agent app that is never active.
    private static func write(_ view: some View, dark: Bool, to url: URL) {
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // Render at 2x for a crisp README image.
        let big = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        big.size = size
        host.cacheDisplay(in: host.bounds, to: big)
        try? big.representation(using: .png, properties: [:])?.write(to: url)
    }
}
