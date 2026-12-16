import XCTest
@testable import DozeKit

final class AssertionTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func a(_ pid: Int32, _ process: String, _ type: String, _ name: String, ago: TimeInterval = 60,
           behalf: Int32? = nil) -> PowerAssertion {
        PowerAssertion(pid: pid, process: process, type: type, name: name, started: now - ago, onBehalfOf: behalf)
    }

    func testParsesIOKitDictionaryPreferringTrueType() {
        let d: [String: Any] = ["AssertType": "NoIdleSleepAssertion", "AssertionTrueType": "PreventUserIdleSystemSleep",
                                "AssertName": "Electron", "Process Name": "Claude", "AssertStartWhen": now]
        let x = PowerAssertion(pid: 42, dictionary: d)
        XCTAssertEqual(x?.type, "PreventUserIdleSystemSleep")
        XCTAssertEqual(x?.process, "Claude")
        XCTAssertEqual(x?.effect, .keepsAwake)
        XCTAssertNil(PowerAssertion(pid: 1, dictionary: ["AssertName": "no type"]))
    }

    func testOnBehalfOfIgnoresSelfAndZero() {
        let base: [String: Any] = ["AssertType": "PreventUserIdleSystemSleep"]
        XCTAssertNil(PowerAssertion(pid: 5, dictionary: base.merging(["AssertionOnBehalfOfPID": NSNumber(value: 5)]) { $1 })?.onBehalfOf)
        XCTAssertNil(PowerAssertion(pid: 5, dictionary: base.merging(["AssertionOnBehalfOfPID": NSNumber(value: 0)]) { $1 })?.onBehalfOf)
        XCTAssertEqual(PowerAssertion(pid: 5, dictionary: base.merging(["AssertionOnBehalfOfPID": NSNumber(value: 77)]) { $1 })?.onBehalfOf, 77)
    }

    func testEffects() {
        XCTAssertEqual(Effect(type: "PreventUserIdleDisplaySleep"), .keepsScreenOn)
        XCTAssertEqual(Effect(type: "NoDisplaySleepAssertion"), .keepsScreenOn)
        XCTAssertEqual(Effect(type: "PreventSystemSleep"), .preventsAllSleep)
        XCTAssertEqual(Effect(type: "BackgroundTask"), .briefTask)
        XCTAssertEqual(Effect(type: "UserIsActive"), .system)
        XCTAssertEqual(Effect(type: "SomethingNew"), .system)
        XCTAssertTrue(Effect.preventsAllSleep > .keepsScreenOn)
    }

    /// The exact assertions on the author's Mac when Doze was written.
    func testRealWorldSnapshot() {
        let list = [
            a(346, "powerd", "PreventUserIdleSystemSleep", "Powerd - Prevent sleep while display is on"),
            a(346, "powerd", "UserIsActive", "com.apple.powermanagement.lidopen"),
            a(346, "powerd", "InternalPreventDisplaySleep", "com.apple.powermanagement.delayDisplayOff"),
            a(14475, "Claude", "PreventUserIdleSystemSleep", "Electron", ago: 141),
            a(87450, "Caffeinated", "PreventUserIdleDisplaySleep", "Sleep mode disabled by user", ago: 43),
            a(1171, "AlDente", "PreventUserIdleDisplaySleep", "AlDente-Pro", ago: 386),
            a(1171, "AlDente", "PreventSystemSleep", "AlDente-Pro", ago: 386),
            a(403, "WindowServer", "UserIsActive", "com.apple.iohideventsystem.queue.tickle"),
            a(900, "apsd", "ApplePushServiceTask", "push"),
        ]
        let s = SleepStatus(list)
        XCTAssertEqual(s.blockers.map(\.process), ["AlDente", "Caffeinated", "Claude"])
        XCTAssertEqual(s.blockers[0].effect, .preventsAllSleep)
        XCTAssertEqual(s.blockers[0].names, ["AlDente-Pro"])
        XCTAssertEqual(s.tasks.map(\.process), ["apsd"])
        XCTAssertEqual(s.headline, "3 apps are keeping your Mac awake")
        XCTAssertFalse(s.canSleep)
        XCTAssertEqual(s.blockers[1].hint, "It's a keep-awake app: you (or it) turned this on.")
    }

    func testOnlyRoutineSystemMeansCanSleep() {
        let s = SleepStatus([a(346, "powerd", "PreventUserIdleSystemSleep", "Powerd - Prevent sleep while display is on")])
        XCTAssertTrue(s.canSleep)
        XCTAssertEqual(s.headline, "Nothing is keeping your Mac awake")
    }

    func testDaemonAssertionIsChargedToTheApp() {
        let s = SleepStatus([a(200, "coreaudiod", "PreventUserIdleSystemSleep", "com.apple.audio.context", behalf: 501)],
                            names: [501: "Music"])
        XCTAssertEqual(s.blockers.map(\.process), ["Music"])
        XCTAssertEqual(s.headline, "Music is keeping your Mac awake")
        XCTAssertEqual(s.blockers[0].hint, "Audio is playing or a microphone is open.")
    }

    func testMergesAndKeepsEarliestStartAndWorstEffect() {
        let s = SleepStatus([
            a(9, "Chrome", "PreventUserIdleSystemSleep", "Download", ago: 60),
            a(9, "Chrome", "PreventUserIdleDisplaySleep", "Video Wake Lock", ago: 3600),
        ])
        XCTAssertEqual(s.blockers.count, 1)
        XCTAssertEqual(s.blockers[0].effect, .keepsScreenOn)
        XCTAssertEqual(s.blockers[0].since, now - 3600)
        XCTAssertEqual(s.headline, "Chrome is keeping your screen on")
        XCTAssertEqual(s.blockers[0].sentence(now: now), "Chrome is keeping your screen on (for 1 h)")
    }

    func testHints() {
        XCTAssertEqual(Hint.guess(process: "caffeinate", names: []), "A `caffeinate` command is running in a terminal.")
        XCTAssertEqual(Hint.guess(process: "Google Chrome", names: ["WebRTC has active PeerConnections"]), "A call or meeting is in progress.")
        XCTAssertEqual(Hint.guess(process: "Safari", names: ["Playing video"]), "A video is playing.")
        XCTAssertNil(Hint.guess(process: "Xcode", names: ["Building"]))
    }

    func testDurationWords() {
        XCTAssertEqual(Duration.words(30), "under a minute")
        XCTAssertEqual(Duration.words(5 * 60), "5 min")
        XCTAssertEqual(Duration.words(2 * 3600 + 14 * 60), "2 h 14 min")
        XCTAssertEqual(Duration.words(3 * 86400), "3 days")
    }
}

final class SleepLogTests: XCTestCase {
    let log = """
    2026-12-16 21:30:00 +0000 Sleep               \tEntering Sleep state due to 'Clamshell Sleep':TCPKeepAlive=active Using Batt (Charge:80%) 12 secs
    2026-12-16 21:49:03 +0000 Wake Requests       \t[process=mDNSResponder request=Maintenance deltaSecs=7198]
    2026-12-16 22:06:44 +0000 DarkWake            \tDarkWake from Deep Idle [CDNP] : due to NUB.SPMI0.SW3 nub-spmi0.0x02 rtc/SleepService Using BATT (Charge:79%) 2 secs
    2026-12-16 22:06:46 +0000 Sleep               \tEntering Sleep state due to 'Sleep Service Back to Sleep':TCPKeepAlive=active Using Batt (Charge:79%) 50 secs
    2026-12-16 23:10:00 +0000 DarkWake            \tDarkWake from Deep Idle [CDNP] : due to NUB.SPMI0.SW3 nub-spmi0.0x02 rtc/SleepService Using BATT (Charge:78%) 2 secs
    2026-12-17 01:10:00 +0000 DarkWake            \tDarkWake from Deep Idle [CDNP] : due to smc.sysState.Wake(0x70070000) wifibt SMC.OutboxNotEmpty E_RX_IP_PACKET ARPT/ Using BATT (Charge:76%) 2 secs
    2026-12-17 07:12:00 +0000 Wake                \tWake from Deep Idle [CDNVA] : due to smc.sysState.Wake(0x70070000) lid SMC.OutboxNotEmpty RTP.multi-touch/UserActivity Assertion Using BATT (Charge:74%) 203 secs
    2026-12-17 08:00:00 +0000 Sleep               \tEntering Sleep state due to 'Idle Sleep':TCPKeepAlive=active Using AC (Charge:90%) 2 secs
    2026-12-17 08:05:00 +0000 Wake                \tDarkWake to FullWake from Deep Idle [CDNVA] : due to UserActivity Assertion Using AC (Charge:90%)
    2026-12-17 09:00:00 +0000 Sleep               \tEntering DarkWake state due to 'Idle Sleep':TCPKeepAlive=active Using AC (Charge:91%) 2 secs
    2026-12-17 09:40:00 +0000 DarkWake            \tDarkWake from Deep Idle [CDNP] : due to smc.sysState.Wake(0x70070000) USB-C_plug SMC.OutboxNotEmpty/ Using AC (Charge:93%) 0 secs
    2026-12-17 10:00:00 +0000 Wake                \tDarkWake to FullWake from Deep Idle [CDNVAP] : due to Notification Using AC (Charge:95%)
    """

    func testParsesLine() {
        let e = PowerEvent.parse("2026-12-16 22:06:44 +0000 DarkWake            \tDarkWake from Deep Idle [CDNP] : due to NUB.SPMI0.SW3 nub-spmi0.0x02 rtc/SleepService Using BATT (Charge:74%) 2 secs")
        XCTAssertEqual(e?.kind, .darkWake(cause: "Scheduled background work"))
        XCTAssertEqual(e?.charge, 74)
        XCTAssertEqual(e?.onBattery, true)
        XCTAssertEqual(e?.date, Date(timeIntervalSince1970: 1_797_458_804))
        XCTAssertNil(PowerEvent.parse("2026-12-16 21:49:03 +0000 Wake Requests       \t[process=x]"))
        XCTAssertNil(PowerEvent.parse("garbage"))
        XCTAssertNil(PowerEvent.parse(""))
    }

    func testTimeZoneOffsets() {
        let plus = PowerEvent.parse("2026-12-16 23:06:44 +0100 Wake   \tWake from Deep Idle : due to Notification Using AC (Charge:5%)")
        XCTAssertEqual(plus?.date, Date(timeIntervalSince1970: 1_797_458_804))
        let minus = PowerEvent.parse("2026-12-16 17:36:44 -0430 Wake   \tWake from Deep Idle : due to Notification Using AC (Charge:5%)")
        XCTAssertEqual(minus?.date, Date(timeIntervalSince1970: 1_797_458_804))
    }

    func testWakeCauses() {
        XCTAssertEqual(WakeCause.describe("smc.sysState.Wake(0x70070000) lid SMC.OutboxNotEmpty RTP.multi-touch/UserActivity Assertion"), "Lid opened")
        XCTAssertEqual(WakeCause.describe("smc.sysState.Wake(0x70070000) USB-C_plug SMC.OutboxNotEmpty/"), "Charger connected")
        XCTAssertEqual(WakeCause.describe("smc.sysState.Wake(0x70070000) wifibt SMC.OutboxNotEmpty/"), "Wi-Fi or Bluetooth")
        XCTAssertEqual(WakeCause.describe("smc.sysState.Wake(0x70070000) wifibt SMC.OutboxNotEmpty E_PFN_NET_FOUND ARPT/"), "Wi-Fi network changed")
        XCTAssertEqual(WakeCause.describe("NUB.SPMI0.SW3 nub-spmi0.0x02 rtc/Maintenance"), "Maintenance (Power Nap, network upkeep)")
        XCTAssertEqual(WakeCause.describe("MTP.DOCK.CHANNELS.AP0.IRQ RTP.keyboard/UserActivity Assertion"), "Keyboard")
        XCTAssertEqual(WakeCause.describe("UserActivity Assertion"), "You")
        XCTAssertEqual(WakeCause.describe("Notification"), "A notification")
        XCTAssertEqual(WakeCause.describe("XYZ.thing foo"), "XYZ.thing")
        XCTAssertEqual(WakeCause.describe(""), "Unknown")
    }

    func testSessions() {
        let s = SleepLog.sessions(fromLog: log)
        XCTAssertEqual(s.count, 2, "the 5-minute nap is dropped")
        let night = s[1]
        XCTAssertEqual(night.duration, 9 * 3600 + 42 * 60)
        XCTAssertEqual(night.darkWakes, 3)
        XCTAssertEqual(night.drain, 6)
        XCTAssertEqual(night.causes.first?.cause, "Scheduled background work")
        XCTAssertEqual(night.causes.first?.count, 2)
        XCTAssertEqual(night.wokeBy, "Lid opened")
        XCTAssertEqual(night.summary, "9 h 42 min · lost 6% · 3 dark wakes")

        let charging = s[0]
        XCTAssertNil(charging.drain, "a Mac on power has no meaningful drain")
        XCTAssertEqual(charging.wokeBy, "A notification")
        XCTAssertEqual(charging.summary, "1 h · on power · 1 dark wake")
    }

    func testPluggingInMidSleepClearsDrain() {
        let text = """
        2026-12-16 21:00:00 +0000 Sleep   \tEntering Sleep state due to 'Idle Sleep' Using Batt (Charge:50%)
        2026-12-16 22:00:00 +0000 DarkWake\tDarkWake from Deep Idle : due to USB-C_plug Using AC (Charge:50%)
        2026-12-16 23:00:00 +0000 Wake    \tWake from Deep Idle : due to lid Using AC (Charge:70%)
        """
        let s = SleepLog.sessions(fromLog: text)
        XCTAssertEqual(s.count, 1)
        XCTAssertNil(s[0].drain)
        XCTAssertEqual(s[0].causes.first?.cause, "Charger connected")
    }

    func testWakeWithoutSleepIsIgnored() {
        let text = "2026-12-16 23:00:00 +0000 Wake    \tWake from Deep Idle : due to lid Using AC (Charge:70%)"
        XCTAssertTrue(SleepLog.sessions(fromLog: text).isEmpty)
    }

    func testParsesRealLogQuickly() throws {
        // A week of a real Mac's log is ~10 MB; 50k synthetic lines must parse well under a second.
        let line = "2026-12-16 22:06:44 +0000 DarkWake            \tDarkWake from Deep Idle [CDNP] : due to NUB.SPMI0.SW3 nub-spmi0.0x02 rtc/SleepService Using BATT (Charge:74%) 2 secs\n"
        let big = String(repeating: line, count: 50_000)
        let t = Date()
        _ = SleepLog.sessions(fromLog: big)
        XCTAssertLessThan(Date().timeIntervalSince(t), 2)
    }
}
