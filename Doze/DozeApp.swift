import DozeKit
import SwiftUI

@main
struct DozeApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var monitor = Monitor()

    init() {
        // `Doze -report` prints the same report as "Copy Report" and exits: handy in a terminal or a bug report.
        if CommandLine.arguments.contains("-report") {
            let status = Monitor.currentStatus()
            let sessions = Array(SleepLog.sessions(fromLog: Monitor.run("/usr/bin/pmset", ["-g", "log"])).prefix(7))
            print(Report.text(status: status, sessions: sessions, now: Date()))
            exit(0)
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView(
                content: MenuContent(status: monitor.status, sessions: monitor.sessions,
                                     readingLog: monitor.readingLog, now: monitor.now),
                canQuit: monitor.canQuit, quit: monitor.quit, copyReport: monitor.copyReport,
                opensAtLogin: Binding(get: { monitor.opensAtLogin }, set: { monitor.opensAtLogin = $0 })
            )
            .onAppear { monitor.isOpen = true }
            .onDisappear { monitor.isOpen = false }
        } label: {
            Image(systemName: monitor.status.canSleep ? "moon.zzz" : "cup.and.saucer.fill")
                .accessibilityLabel(monitor.status.headline)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Rendered once the app is running: views drawn before launch come out dimmed, as if inactive.
        if let i = CommandLine.arguments.firstIndex(of: "-snapshot"), i + 1 < CommandLine.arguments.count {
            Snapshots.render(to: URL(filePath: CommandLine.arguments[i + 1]))
            exit(0)
        }
    }
}
