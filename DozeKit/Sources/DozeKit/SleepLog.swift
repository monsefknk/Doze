import Foundation

/// One line of `pmset -g log` that matters for sleep: going to sleep, a dark wake, or a full wake.
public struct PowerEvent: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// "Entering Sleep state" or "Entering DarkWake state".
        case sleep(reason: String)
        /// The Mac woke briefly with the screen off, then went back to sleep.
        case darkWake(cause: String)
        /// The screen came on: you're back.
        case fullWake(cause: String)
    }

    public var date: Date
    public var kind: Kind
    public var charge: Int?
    public var onBattery: Bool?

    /// Parses one log line, or returns nil for lines that aren't sleep or wake events.
    public static func parse(_ line: Substring) -> PowerEvent? {
        var cache: [String: String] = [:]
        return parse(line, causes: &cache)
    }

    /// `causes` memoises `WakeCause.describe`: a week of log repeats the same few dozen causes thousands of times.
    static func parse(_ line: Substring, causes: inout [String: String]) -> PowerEvent? {
        func cause(_ raw: String) -> String {
            if let c = causes[raw] { return c }
            let c = WakeCause.describe(raw)
            causes[raw] = c
            return c
        }
        // "2026-12-16 22:06:44 +0000 DarkWake            \tDarkWake from Deep Idle [CDNP] : due to … Using BATT (Charge:74%) 2 secs"
        let u = line.utf8
        guard u.count > 30 else { return nil }
        let rest = line.dropFirst(26)
        guard let c = rest.utf8.first, c == UInt8(ascii: "S") || c == UInt8(ascii: "W") || c == UInt8(ascii: "D"),
              let date = Self.date(line.prefix(25)) else { return nil }
        guard let tab = rest.firstIndex(of: "\t") else { return nil }
        let label = rest[..<tab].trimmingCharacters(in: .whitespaces)
        let detail = String(rest[rest.index(after: tab)...])

        let kind: Kind
        switch label {
        case "Sleep":
            guard detail.utf8.starts(with: "Entering".utf8) else { return nil }
            kind = .sleep(reason: between(detail, "due to '", "'") ?? "")
        case "DarkWake":
            kind = .darkWake(cause: cause(between(detail, "due to ", " Using") ?? ""))
        case "Wake":
            kind = .fullWake(cause: cause(between(detail, "due to ", " Using") ?? ""))
        default:
            return nil
        }
        var event = PowerEvent(date: date, kind: kind)
        if let c = between(detail, "Charge:", "%") { event.charge = Int(c.trimmingCharacters(in: .whitespaces)) }
        if has(detail, "Using AC") { event.onBattery = false }
        if has(detail, "Using BATT") || has(detail, "Using Batt") { event.onBattery = true }
        return event
    }

    public init(date: Date, kind: Kind, charge: Int? = nil, onBattery: Bool? = nil) {
        self.date = date
        self.kind = kind
        self.charge = charge
        self.onBattery = onBattery
    }

    private static func date(_ s: Substring) -> Date? {
        // Fixed layout "yyyy-MM-dd HH:mm:ss +zzzz", parsed by hand: fast and locale-proof.
        let b = Array(s.utf8)
        guard b.count == 25 else { return nil }
        func num(_ from: Int, _ len: Int) -> Int? {
            var v = 0
            for i in from..<from + len {
                let d = Int(b[i]) - 48
                guard (0...9).contains(d) else { return nil }
                v = v * 10 + d
            }
            return v
        }
        guard let y = num(0, 4), let mo = num(5, 2), let d = num(8, 2), let h = num(11, 2), let mi = num(14, 2),
              let se = num(17, 2), let oh = num(21, 2), let om = num(23, 2), b[20] == 43 || b[20] == 45 else { return nil }
        let offset = (b[20] == 45 ? -1 : 1) * (oh * 3600 + om * 60)
        // Days since 1970-01-01 (Howard Hinnant's days_from_civil).
        let yy = mo <= 2 ? y - 1 : y
        let era = (yy >= 0 ? yy : yy - 399) / 400
        let yoe = yy - era * 400
        let doy = (153 * (mo + (mo > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146097 + doe - 719468
        return Date(timeIntervalSince1970: TimeInterval(days * 86400 + h * 3600 + mi * 60 + se - offset))
    }

    /// The text between the first `a` and the next `b` (or the end). Byte search: Foundation's `range(of:)`
    /// was most of the parse time.
    private static func between(_ s: String, _ a: String, _ b: String) -> String? {
        let h = Array(s.utf8)
        guard let start = find(Array(a.utf8), in: h, from: 0) else { return nil }
        let from = start + a.utf8.count
        let end = find(Array(b.utf8), in: h, from: from) ?? h.count
        let text = String(decoding: h[from..<end], as: UTF8.self)
        return end == h.count ? text.trimmingCharacters(in: .whitespaces) : text
    }

    private static func find(_ needle: [UInt8], in h: [UInt8], from: Int) -> Int? {
        guard !needle.isEmpty, h.count >= needle.count, from <= h.count - needle.count else { return nil }
        let first = needle[0]
        var i = from
        while i <= h.count - needle.count {
            if h[i] == first {
                var k = 1
                while k < needle.count && h[i + k] == needle[k] { k += 1 }
                if k == needle.count { return i }
            }
            i += 1
        }
        return nil
    }

    private static func has(_ s: String, _ needle: String) -> Bool { find(Array(needle.utf8), in: Array(s.utf8), from: 0) != nil }
}

/// Turns hardware wake reasons ("smc.sysState.Wake(…) lid SMC.OutboxNotEmpty …") into words.
public enum WakeCause {
    public static func describe(_ raw: String) -> String {
        let r = raw.lowercased()
        // Order matters: a lid wake also mentions the trackpad and user activity.
        if r.contains("lid") { return "Lid opened" }
        if r.contains("powerbutton") || r.contains("power button") { return "Power button" }
        if r.contains("usb-c_plug") || r.contains("magsafe") || r.contains("acattach") { return "Charger connected" }
        if r.contains("rx_ip_packet") || r.contains("e_rx") { return "Network traffic (Wi-Fi)" }
        if r.contains("pfn_net_found") || r.contains("connection_loss") { return "Wi-Fi network changed" }
        if r.contains("wifibt") || r.contains("arpt") || r.contains("wlan") { return "Wi-Fi or Bluetooth" }
        if r.contains("rtc/sleepservice") || r.contains("sleepservice") { return "Scheduled background work" }
        if r.contains("rtc/maintenance") || r.contains("maintenance") { return "Maintenance (Power Nap, network upkeep)" }
        if r.contains("keyboard") { return "Keyboard" }
        if r.contains("multi-touch") || r.contains("hid") { return "Trackpad or keyboard" }
        if r.contains("useractivity") { return "You" }
        if r.contains("notification") { return "A notification" }
        if r.contains("rtc/") || r.contains("rtc") { return "A scheduled timer" }
        if r.contains("usb") { return "A USB device" }
        let first = raw.split(separator: " ").first.map(String.init) ?? ""
        return first.isEmpty ? "Unknown" : first
    }
}

/// One stretch of sleep, from the screen going dark to you coming back.
public struct SleepSession: Sendable, Equatable {
    public var start: Date
    public var end: Date
    public var startCharge: Int?
    public var endCharge: Int?
    public var onBatteryThroughout: Bool
    public var darkWakes: Int
    /// Dark-wake causes, most frequent first.
    public var causes: [(cause: String, count: Int)]
    public var wokeBy: String

    public init(start: Date, end: Date, startCharge: Int?, endCharge: Int?, onBatteryThroughout: Bool,
                darkWakes: Int, causes: [(cause: String, count: Int)], wokeBy: String) {
        self.start = start
        self.end = end
        self.startCharge = startCharge
        self.endCharge = endCharge
        self.onBatteryThroughout = onBatteryThroughout
        self.darkWakes = darkWakes
        self.causes = causes
        self.wokeBy = wokeBy
    }

    public var duration: TimeInterval { end.timeIntervalSince(start) }

    /// Percent lost while asleep, if it was on battery the whole time (charging hides the drain).
    public var drain: Int? {
        guard onBatteryThroughout, let a = startCharge, let b = endCharge else { return nil }
        return max(0, a - b)
    }

    public static func == (a: SleepSession, b: SleepSession) -> Bool {
        a.start == b.start && a.end == b.end && a.darkWakes == b.darkWakes && a.wokeBy == b.wokeBy
            && a.causes.map(\.cause) == b.causes.map(\.cause) && a.causes.map(\.count) == b.causes.map(\.count)
    }

    public var summary: String {
        var parts = [Duration.words(duration)]
        if let d = drain { parts.append(d == 0 ? "no battery lost" : "lost \(d)%") } else { parts.append("on power") }
        parts.append(darkWakes == 1 ? "1 dark wake" : "\(darkWakes) dark wakes")
        return parts.joined(separator: " · ")
    }
}

public enum SleepLog {
    /// Groups events into sleep sessions. A session starts when the Mac goes to sleep while awake and ends at
    /// the next full wake. Sessions shorter than `minimum` (a lid closed for a moment) are dropped.
    public static func sessions(_ events: [PowerEvent], minimum: TimeInterval = 15 * 60) -> [SleepSession] {
        var result: [SleepSession] = []
        var open: (start: PowerEvent, wakes: Int, causes: [String: Int], battery: Bool)?
        for e in events {
            switch e.kind {
            case .sleep:
                if open == nil { open = (e, 0, [:], e.onBattery ?? false) }
            case .darkWake(let cause):
                guard open != nil else { continue }
                open!.wakes += 1
                open!.causes[cause, default: 0] += 1
                if e.onBattery == false { open!.battery = false }
            case .fullWake(let cause):
                guard let o = open else { continue }
                open = nil
                let battery = o.battery && e.onBattery != false
                let causes = o.causes.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                    .map { (cause: $0.key, count: $0.value) }
                let s = SleepSession(start: o.start.date, end: e.date, startCharge: o.start.charge, endCharge: e.charge,
                                     onBatteryThroughout: battery, darkWakes: o.wakes, causes: causes, wokeBy: cause)
                if s.duration >= minimum { result.append(s) }
            }
        }
        return result
    }

    /// Parses the whole text of `pmset -g log` and returns its sleep sessions, newest first.
    public static func sessions(fromLog text: String, minimum: TimeInterval = 15 * 60) -> [SleepSession] {
        var cache: [String: String] = [:]
        let events = text.split(separator: "\n").compactMap { PowerEvent.parse($0, causes: &cache) }
        return sessions(events, minimum: minimum).reversed()
    }
}
