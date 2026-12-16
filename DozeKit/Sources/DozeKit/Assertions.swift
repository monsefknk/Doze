import Foundation

/// One power assertion, as `IOPMCopyAssertionsByProcess` reports it.
public struct PowerAssertion: Sendable, Equatable {
    public var pid: Int32
    public var process: String
    /// The effective type (`AssertionTrueType` when present, so legacy names map to modern ones).
    public var type: String
    public var name: String
    public var started: Date?
    /// Set when a daemon (coreaudiod, for instance) holds the assertion for an app.
    public var onBehalfOf: Int32?

    public init(pid: Int32, process: String, type: String, name: String, started: Date? = nil, onBehalfOf: Int32? = nil) {
        self.pid = pid
        self.process = process
        self.type = type
        self.name = name
        self.started = started
        self.onBehalfOf = onBehalfOf
    }

    /// Builds an assertion from one dictionary of the IOKit result. Returns nil if it has no type.
    public init?(pid: Int32, dictionary d: [String: Any]) {
        guard let type = (d["AssertionTrueType"] ?? d["AssertType"]) as? String else { return nil }
        self.pid = pid
        self.process = d["Process Name"] as? String ?? "pid \(pid)"
        self.type = type
        self.name = d["AssertName"] as? String ?? ""
        self.started = d["AssertStartWhen"] as? Date
        let behalf = (d["AssertionOnBehalfOfPID"] ?? d["OnBehalfOfPID"]) as? NSNumber
        self.onBehalfOf = behalf.map { $0.int32Value }.flatMap { $0 > 0 && $0 != pid ? $0 : nil }
    }

    public var effect: Effect { Effect(type: type) }

    /// Things macOS does on its own while you use the Mac. They never stop it sleeping once you walk away.
    public var isRoutineSystem: Bool {
        if effect == .system { return true }
        if process == "powerd" && name.hasPrefix("Powerd - Prevent sleep while display is on") { return true }
        return process == "WindowServer" && type == "UserIsActive"
    }
}

/// What an assertion does to sleep, from least to most disruptive.
public enum Effect: Int, Sendable, Comparable, CaseIterable {
    /// Bookkeeping by macOS itself (user activity, display-off delays).
    case system
    /// A short task such as a push notification or a backup; it releases on its own.
    case briefTask
    /// Stops idle sleep, but the screen may still turn off.
    case keepsAwake
    /// Keeps the screen on, which also keeps the Mac awake.
    case keepsScreenOn
    /// Can keep the Mac awake even with the lid closed, when it's on power.
    case preventsAllSleep

    public init(type: String) {
        switch type {
        case "PreventUserIdleSystemSleep", "NoIdleSleepAssertion", "PreventDiskIdle":
            self = .keepsAwake
        case "PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion":
            self = .keepsScreenOn
        case "PreventSystemSleep", "DenySystemSleep":
            self = .preventsAllSleep
        case "BackgroundTask", "ApplePushServiceTask", "SoftwareUpdateTask", "NetworkClientActive",
             "InteractivePushServiceTask":
            self = .briefTask
        default:
            self = .system
        }
    }

    public static func < (a: Effect, b: Effect) -> Bool { a.rawValue < b.rawValue }

    public var phrase: String {
        switch self {
        case .system: "is part of normal macOS activity"
        case .briefTask: "is finishing a short background task"
        case .keepsAwake: "is keeping your Mac awake"
        case .keepsScreenOn: "is keeping your screen on"
        case .preventsAllSleep: "can keep your Mac awake even with the lid closed (on power)"
        }
    }
}

/// Everything one app (or daemon) holds, merged into one row.
public struct Blocker: Sendable, Equatable, Identifiable {
    public var id: Int32 { pid }
    public var pid: Int32
    public var process: String
    public var effect: Effect
    public var since: Date?
    public var names: [String]

    /// A plain-English guess at *why*, from the assertion names ("a video is playing").
    public var hint: String? { Hint.guess(process: process, names: names) }

    public func sentence(now: Date) -> String {
        var s = "\(process) \(effect.phrase)"
        if let since { s += " (for \(Duration.words(now.timeIntervalSince(since))))" }
        return s
    }
}

public enum Hint {
    public static func guess(process: String, names: [String]) -> String? {
        let all = names.joined(separator: " ").lowercased()
        if process == "caffeinate" { return "A `caffeinate` command is running in a terminal." }
        if all.contains("webrtc") || all.contains("call") || all.contains("meeting") { return "A call or meeting is in progress." }
        if all.contains("video") { return "A video is playing." }
        if all.contains("audio") || process == "coreaudiod" { return "Audio is playing or a microphone is open." }
        if all.contains("download") || all.contains("upload") || all.contains("transfer") { return "A download or upload is running." }
        if all.contains("backup") || process == "backupd" { return "Time Machine is backing up." }
        if all.contains("sharing") || process == "sharingd" { return "AirDrop or Handoff is active." }
        if all.contains("disabled by user") || all.contains("keep awake") || all.contains("caffein") {
            return "It's a keep-awake app: you (or it) turned this on."
        }
        if process == "Electron" || all == "electron" { return "An Electron app asked to stay awake; often while it streams or syncs." }
        return nil
    }
}

/// The answer to "will my Mac sleep?".
public struct SleepStatus: Sendable, Equatable {
    /// Apps that stop idle sleep right now, worst first.
    public var blockers: [Blocker]
    /// Short tasks that release on their own.
    public var tasks: [Blocker]

    public init(_ assertions: [PowerAssertion], names: [Int32: String] = [:]) {
        var byOwner: [Int32: Blocker] = [:]
        for a in assertions where !a.isRoutineSystem {
            let owner = a.onBehalfOf ?? a.pid
            let process = names[owner] ?? (a.onBehalfOf == nil ? a.process : "pid \(owner)")
            var b = byOwner[owner] ?? Blocker(pid: owner, process: process, effect: a.effect, since: a.started, names: [])
            b.effect = max(b.effect, a.effect)
            if let s = a.started { b.since = min(b.since ?? s, s) }
            if !a.name.isEmpty && !b.names.contains(a.name) { b.names.append(a.name) }
            byOwner[owner] = b
        }
        let sorted = byOwner.values.sorted {
            $0.effect != $1.effect ? $0.effect > $1.effect : ($0.since ?? .distantFuture) < ($1.since ?? .distantFuture)
        }
        blockers = sorted.filter { $0.effect >= .keepsAwake }
        tasks = sorted.filter { $0.effect == .briefTask }
    }

    public var canSleep: Bool { blockers.isEmpty }

    public var headline: String {
        switch blockers.count {
        case 0: "Nothing is keeping your Mac awake"
        case 1: "\(blockers[0].process) \(blockers[0].effect == .keepsScreenOn ? "is keeping your screen on" : "is keeping your Mac awake")"
        default: "\(blockers.count) apps are keeping your Mac awake"
        }
    }
}

public enum Duration {
    /// "under a minute", "5 min", "2 h 14 min", "3 days".
    public static func words(_ t: TimeInterval) -> String {
        let m = Int(t / 60)
        if m < 1 { return "under a minute" }
        if m < 60 { return "\(m) min" }
        let h = m / 60
        if h >= 48 { return "\(h / 24) days" }
        return m % 60 == 0 ? "\(h) h" : "\(h) h \(m % 60) min"
    }
}
