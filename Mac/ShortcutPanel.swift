import Foundation
import SwiftUI

struct LocalShortcut: Identifiable, Hashable {
    let id: UUID
    let name: String

    init?(listing: Substring) {
        guard listing.hasSuffix(")"), let split = listing.range(of: " (", options: .backwards),
              let uuid = UUID(uuidString: String(listing[split.upperBound...].dropLast())) else { return nil }
        id = uuid
        name = String(listing[..<split.lowerBound])
    }
}

@MainActor
final class ShortcutLauncher: ObservableObject {
    @Published private(set) var choices: [LocalShortcut] = []
    @Published private(set) var busy = false
    @Published private(set) var note = ""
    @Published var selected: UUID?
    var selectedShortcut: LocalShortcut? { choices.first { $0.id == selected } }

    func refresh() {
        guard !busy else { return }
        busy = true
        note = ""
        Task {
            let (code, output) = await Self.invoke(["list", "--show-identifiers"], collectOutput: true)
            busy = false
            guard code == 0 else {
                choices = []
                selected = nil
                note = "Could not list Shortcuts. \(output)"
                return
            }
            choices = output.split(whereSeparator: \.isNewline).compactMap(LocalShortcut.init(listing:))
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            if !choices.contains(where: { $0.id == selected }) { selected = nil }
            note = choices.isEmpty ? "No local shortcuts found." : ""
        }
    }

    func run(_ shortcut: LocalShortcut, monitor: HouseMonitor) {
        guard !busy, monitor.active, monitor.activeRun == nil, choices.contains(shortcut) else { return }
        monitor.beginRun(shortcut.name)
        guard let window = monitor.activeRun else { return }
        monitor.record(.marker, subject: shortcut.name, detail: "Requested this local shortcut.")
        busy = true
        note = "Waiting for Shortcuts…"
        Task {
            let (code, output) = await Self.invoke(["run", shortcut.id.uuidString], collectOutput: false)
            busy = false
            let outcome = code == 0 ? "Shortcuts reported completion." : "Shortcuts returned an error. \(output)"
            note = outcome
            monitor.recordRunResult(.marker, runID: window, subject: shortcut.name, detail: outcome)
        }
    }

    private static func invoke(_ arguments: [String], collectOutput: Bool) async -> (Int32, String) {
        await Task.detached(priority: .userInitiated) {
            let output = Pipe()
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = collectOutput ? output.fileHandleForWriting : FileHandle.nullDevice
            process.standardError = output.fileHandleForWriting
            do {
                try process.run()
                try? output.fileHandleForWriting.close()
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                return (process.terminationStatus, process.terminationStatus == 0 ? text : String(text.prefix(300)))
            } catch { return (-1, error.localizedDescription) }
        }.value
    }
}

struct ShortcutPanel: View {
    @ObservedObject var launcher: ShortcutLauncher
    @ObservedObject var monitor: HouseMonitor
    @State private var expanded = false
    @State private var confirming = false

    var body: some View {
        DisclosureGroup("Launch a local shortcut", isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Choose an existing shortcut to execute its actions and open an observation window.")
                    .font(.callout).foregroundStyle(HousePalette.muted)
                HStack {
                    Button(launcher.choices.isEmpty ? "List shortcuts" : "Refresh list") { launcher.refresh() }
                        .disabled(launcher.busy)
                    if !launcher.choices.isEmpty {
                        Picker("Shortcut", selection: $launcher.selected) {
                            Text("Choose a shortcut").tag(Optional<UUID>.none)
                            ForEach(launcher.choices) { item in Text(item.name).tag(Optional(item.id)) }
                        }
                        .labelsHidden().frame(maxWidth: 250)
                        Button("Run shortcut…") { confirming = true }
                            .disabled(launcher.selectedShortcut == nil || launcher.busy || monitor.activeRun != nil || !monitor.active)
                    }
                }
                if !launcher.note.isEmpty { Text(launcher.note).font(.caption).foregroundStyle(HousePalette.muted) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 7)
        }
        .font(.callout)
        .alert("Run “\(launcher.selectedShortcut?.name ?? "shortcut")” on this Mac?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) { }
            Button("Run shortcut") {
                if let shortcut = launcher.selectedShortcut { launcher.run(shortcut, monitor: monitor) }
            }
        } message: {
            Text("Shortcuts will execute the actions you configured. House Call will record its completion status.")
        }
    }
}
