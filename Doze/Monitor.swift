import AppKit
import DozeKit
import IOKit.pwr_mgt
import Observation
import ServiceManagement

/// Reads power assertions and the sleep log, and keeps them fresh without waking the Mac needlessly.
@MainActor @Observable
final class Monitor {
    private(set) var status = SleepStatus([])
    private(set) var sessions: [SleepSession] = []
    private(set) var readingLog = false
    private(set) var now = Date()
    private var logReadAt: Date?
    private var timer: Timer?

    /// True while the menu is on screen: refresh every 5 s instead of every 60 s.
    var isOpen = false {
        didSet {
            guard isOpen != oldValue else { return }
            if isOpen { refresh(); readLogIfStale() }
            schedule()
        }
    }

    init() {
        refresh()
        schedule()
    }

    private func schedule() {
        timer?.invalidate()
        let interval: TimeInterval = isOpen ? 5 : 60
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        t.tolerance = interval / 4
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func refresh() {
        let next = Self.currentStatus()
        if next != status { status = next }
        now = Date()
    }

    static func currentStatus() -> SleepStatus {
        let assertions = readAssertions()
        // Real app names ("AlDente Pro") instead of process names ("com.apphousekitchen.aldente-pro").
        var names: [Int32: String] = [:]
        for pid in Set(assertions.flatMap { [$0.pid] + ($0.onBehalfOf.map { [$0] } ?? []) }) {
            if let name = NSRunningApplication(processIdentifier: pid)?.localizedName { names[pid] = name }
        }
        // Helpers often report a bundle ID as their name; show the app it belongs to.
        for a in assertions where names[a.pid] == nil && a.process.split(separator: ".").count >= 3 && !a.process.contains(" ") {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: a.process) {
                names[a.pid] = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            }
        }
        let renamed = assertions.map { a -> PowerAssertion in
            var a = a
            if let n = names[a.pid] { a.process = n }
            return a
        }
        return SleepStatus(renamed, names: names)
    }

    static func readAssertions() -> [PowerAssertion] {
        var out: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&out) == kIOReturnSuccess,
              let dict = out?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        return dict.flatMap { pid, list in list.compactMap { PowerAssertion(pid: pid.int32Value, dictionary: $0) } }
    }

    /// `pmset -g log` takes a few seconds, so it runs off the main thread and at most every 10 minutes.
    func readLogIfStale(force: Bool = false) {
        if readingLog { return }
        if !force, let at = logReadAt, Date().timeIntervalSince(at) < 600 { return }
        readingLog = true
        Task.detached(priority: .utility) {
            let text = Self.run("/usr/bin/pmset", ["-g", "log"])
            let found = Array(SleepLog.sessions(fromLog: text).prefix(7))
            await MainActor.run {
                self.sessions = found
                self.readingLog = false
                self.logReadAt = Date()
            }
        }
    }

    nonisolated static func run(_ path: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(filePath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Actions

    func canQuit(_ b: Blocker) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: b.pid) else { return false }
        return app.activationPolicy != .prohibited && app.bundleIdentifier != Bundle.main.bundleIdentifier
    }

    func quit(_ b: Blocker) {
        NSRunningApplication(processIdentifier: b.pid)?.terminate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.refresh() }
    }

    func copyReport() {
        let text = Report.text(status: status, sessions: sessions, now: Date())
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    var opensAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do { newValue ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
            catch { NSLog("Doze: login item: \(error)") }
        }
    }
}

enum Report {
    static func text(status: SleepStatus, sessions: [SleepSession], now: Date) -> String {
        var lines = ["Doze report — \(now.formatted(date: .abbreviated, time: .shortened))", "", status.headline + "."]
        for b in status.blockers {
            lines.append("• " + b.sentence(now: now) + (b.names.isEmpty ? "" : " — “\(b.names.joined(separator: "”, “"))”"))
        }
        if !status.tasks.isEmpty { lines.append("Short tasks: " + status.tasks.map(\.process).joined(separator: ", ")) }
        if !sessions.isEmpty {
            lines += ["", "Recent sleep:"]
            for s in sessions {
                let top = s.causes.prefix(2).map { "\($0.cause) ×\($0.count)" }.joined(separator: ", ")
                lines.append("• \(s.start.formatted(.dateTime.weekday().hour().minute())): \(s.summary)" + (top.isEmpty ? "" : " (\(top))"))
            }
        }
        return lines.joined(separator: "\n")
    }
}
