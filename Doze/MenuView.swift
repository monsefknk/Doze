import AppKit
import DozeKit
import SwiftUI

/// Everything the menu shows. Plain values, so snapshots can render it with sample data.
struct MenuContent {
    var status: SleepStatus
    var sessions: [SleepSession]
    var readingLog: Bool
    var now: Date
}

struct MenuView: View {
    var content: MenuContent
    var canQuit: (Blocker) -> Bool = { _ in false }
    var quit: (Blocker) -> Void = { _ in }
    var copyReport: () -> Void = {}
    var opensAtLogin: Binding<Bool> = .constant(false)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(14)
            if !content.status.blockers.isEmpty {
                Divider()
                VStack(spacing: 10) {
                    ForEach(content.status.blockers) { row($0) }
                }
                .padding(14)
            }
            if !content.status.tasks.isEmpty {
                Text("Also finishing short tasks: " + content.status.tasks.map(\.process).joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 14).padding(.bottom, 10)
            }
            Divider()
            sleepSection.padding(14)
            Divider()
            footer.padding(.horizontal, 14).padding(.vertical, 10)
        }
        .frame(width: 360)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: content.status.canSleep ? "moon.zzz.fill" : "cup.and.saucer.fill")
                .font(.system(size: 26))
                .foregroundStyle(content.status.canSleep ? Color.indigo : Color.orange)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(content.status.headline).font(.headline)
                Text(content.status.canSleep
                     ? "It will sleep normally when you step away."
                     : "It won't go to sleep on its own until \(content.status.blockers.count == 1 ? "this lets" : "these let") go.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ b: Blocker) -> some View {
        HStack(alignment: .top, spacing: 10) {
            AppIcon(pid: b.pid, name: b.process).frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(b.process).fontWeight(.semibold)
                    Spacer()
                    if let since = b.since {
                        Text(Duration.words(content.now.timeIntervalSince(since)))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                Text(b.effect.phrase.prefix(1).uppercased() + b.effect.phrase.dropFirst().replacingOccurrences(of: "is ", with: "", options: .anchored))
                    .font(.caption)
                    .foregroundStyle(b.effect == .preventsAllSleep ? Color.orange : Color.primary.opacity(0.8))
                if let hint = b.hint {
                    Text(hint).font(.caption).foregroundStyle(.secondary)
                } else if let name = b.names.first {
                    Text("“\(name)”").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            if canQuit(b) {
                Button { quit(b) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("Quit \(b.process)")
            }
        }
    }

    private var sleepSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("RECENT SLEEP").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if content.readingLog && content.sessions.isEmpty {
                HStack { ProgressView().controlSize(.small); Text("Reading the power log…").font(.caption) }
            } else if content.sessions.isEmpty {
                Text("No sleep longer than 15 minutes in the log yet.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(content.sessions.prefix(4).enumerated()), id: \.offset) { _, s in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(s.start.formatted(.dateTime.weekday().hour().minute())) → \(s.end.formatted(.dateTime.hour().minute()))")
                            .font(.callout.monospacedDigit())
                        Text(s.causes.first.map { "Most wakes: \($0.cause.prefix(1).lowercased() + $0.cause.dropFirst()) (\($0.count)×)" } ?? "Slept straight through")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        if let d = s.drain {
                            Text(d == 0 ? "0%" : "−\(d)%").font(.callout.monospacedDigit().weight(.semibold))
                                .foregroundStyle(d >= 10 ? Color.orange : Color.primary)
                        } else {
                            Image(systemName: "powerplug.fill").font(.caption).foregroundStyle(.secondary)
                                .help("On power: battery drain isn't measured")
                        }
                        Text(s.darkWakes == 1 ? "1 wake" : "\(s.darkWakes) wakes").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Toggle("Open at login", isOn: opensAtLogin).toggleStyle(.checkbox).font(.caption)
            Spacer()
            Button("Copy Report", action: copyReport).font(.caption)
            Button("Quit") { NSApp.terminate(nil) }.font(.caption)
        }
    }
}

/// The app's real icon when it's running (or installed), a gear for background processes.
struct AppIcon: View {
    var pid: Int32
    var name: String

    var body: some View {
        if let image = Self.image(pid: pid, name: name) {
            Image(nsImage: image).resizable()
        } else {
            Image(systemName: name == "caffeinate" ? "terminal.fill" : "gearshape.fill")
                .resizable().scaledToFit().padding(4).foregroundStyle(.secondary)
        }
    }

    static func image(pid: Int32, name: String) -> NSImage? {
        if let icon = NSRunningApplication(processIdentifier: pid)?.icon { return icon }
        for dir in ["/Applications", "/System/Applications"] {
            let path = "\(dir)/\(name).app"
            if FileManager.default.fileExists(atPath: path) { return NSWorkspace.shared.icon(forFile: path) }
        }
        return nil
    }
}
