import SwiftUI
import UIKit

@main
@MainActor
struct HouseCallTVApp: App {
    @StateObject private var monitor = HouseMonitor()
    @StateObject private var home = AppleHomeObserver()
    @Environment(\.scenePhase) private var phase
    @State private var backgroundSince: Date?

    var body: some Scene {
        WindowGroup {
            TVDashboard(monitor: monitor, home: home)
                .preferredColorScheme(.dark)
                .onChange(of: phase, initial: true) { previous, next in
                    // The live dashboard stays readable between remote presses.
                    UIApplication.shared.isIdleTimerDisabled = (next == .active)
                    if next == .active {
                        resume()
                    } else if next == .background && previous != .background && backgroundSince == nil {
                        HouseLink.shared.stop()
                        backgroundSince = Date()
                        monitor.record(.system, subject: "Apple TV", detail: "Dashboard entered background. Local observation paused.")
                        home.suspend()
                        monitor.stop()
                    }
                }
        }
    }

    private func resume() {
        if !monitor.active { monitor.start() }
        if let start = backgroundSince {
            monitor.record(.system, subject: "Observation gap",
                detail: "No TV observations from \(start.formatted(date: .abbreviated, time: .standard)) until now.")
            backgroundSince = nil
        }
        home.resume(monitor)
    }
}

enum TVTheme {
    static let ink = Color(red: 0.042, green: 0.071, blue: 0.070)
    static let card = Color(red: 0.071, green: 0.113, blue: 0.108)
    static let line = Color.white.opacity(0.14)
    static let paper = Color(red: 0.94, green: 0.95, blue: 0.89)
    static let secondary = Color(red: 0.68, green: 0.75, blue: 0.71)
    static let green = Color(red: 0.67, green: 0.90, blue: 0.53)
    static let amber = Color(red: 1.0, green: 0.76, blue: 0.40)
}

enum TVPage: String, CaseIterable {
    case overview = "Overview", devices = "Devices", timeline = "Timeline", scenes = "Scenes", link = "Mac mini"

    var icon: String {
        switch self {
        case .overview: "waveform.path.ecg"
        case .devices: "network"
        case .timeline: "clock"
        case .scenes: "house"
        case .link: "macmini"
        }
    }
}

enum TVContentFocus: Hashable {
    case primary
    case device(ObservedDevice.ID)
}

private struct TVRunPicker: Identifiable {
    let id = UUID()
    let runs: [HouseEvent]
}

struct TVDashboard: View {
    @ObservedObject var monitor: HouseMonitor
    @ObservedObject var home: AppleHomeObserver
    @State private var page = TVPage.overview
    @FocusState private var menuFocus: TVPage?
    @FocusState private var contentFocus: TVContentFocus?
    @FocusState private var finishFocus: Bool
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var namedRun = ""
    @State private var showingRunSheet = false
    @State private var launchScene: TVHomeScene?
    @State private var selectedScene: TVHomeScene?
    @State private var historyDevice: ObservedDevice?
    @State private var historyReturnFocus: ObservedDevice.ID?
    @State private var displayedRun: UUID?
    @State private var runPicker: TVRunPicker?
    @State private var startedRunFromSheet = false
    @State private var enterTimelineControls = false
    @State private var devicePositions: [ObservedDevice.ID: Int] = [:]

    private let deviceColumns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 10), count: 4)

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 38, weight: .semibold)).foregroundStyle(TVTheme.green)
                Text("House Call").font(.system(size: 45, weight: .bold, design: .rounded))
                Spacer()
                Label("Apple TV", systemImage: "appletv").font(.system(size: 25, weight: .medium))
                    .foregroundStyle(TVTheme.secondary)
            }
            Divider().overlay(TVTheme.line)
            HStack(alignment: .top, spacing: 28) {
                menu
                Divider().overlay(TVTheme.line)
                Group {
                    switch page {
                    case .overview: overview
                    case .devices: devices
                    case .timeline: timeline
                    case .scenes: scenes
                    case .link:
                        ScrollView {
                            LinkPanel(monitor: monitor, contentFocus: $contentFocus)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(16)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .focusSection()
                .defaultFocus($contentFocus, firstControl(on: page), priority: .userInitiated)
                .onExitCommand { menuFocus = page }
            }
        }
        .padding(.horizontal, 64).padding(.vertical, 34)
        .foregroundStyle(TVTheme.paper)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(TVTheme.ink.ignoresSafeArea())
        .defaultFocus($menuFocus, .overview)
        .onChange(of: menuFocus) { previous, next in
            guard let next else { return }
            if previous == nil && next != page {
                // A horizontal move out of a long list should return to its own menu item.
                menuFocus = page
            } else {
                page = next
            }
        }
        .onChange(of: contentFocus) { previous, next in
            if case .device = next {
                if case .device = previous { return }
                // Keep each tile under the same remote direction as fresh probe results arrive.
                rememberDevicePositions()
            } else if historyReturnFocus == nil {
                devicePositions.removeAll()
            }
        }
        .onAppear { if displayedRun == nil { displayedRun = monitor.activeRun } }
        .sheet(isPresented: $showingRunSheet, onDismiss: {
            if startedRunFromSheet {
                startedRunFromSheet = false
                enterTimelineControls = true
            }
        }) { runSheet }
        .fullScreenCover(item: $historyDevice, onDismiss: {
            if let id = historyReturnFocus, monitor.devices.contains(where: { $0.id == id }) {
                contentFocus = .device(id)
            } else {
                contentFocus = firstControl(on: .devices)
            }
            historyReturnFocus = nil
        }) { device in
            TVDeviceHistory(device: device, monitor: monitor)
        }
        .sheet(item: $runPicker) { picker in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Text("Recorded scene runs").font(.system(size: 48, weight: .semibold))
                        Spacer()
                        Button("Done") { runPicker = nil }
                    }
                    if picker.runs.isEmpty { Text("No runs recorded yet.") }
                    ForEach(picker.runs) { run in
                        Button {
                            displayedRun = run.runID
                            runPicker = nil
                        } label: {
                            HStack {
                                Text(run.subject)
                                Spacer()
                                Text(run.time.formatted(date: .abbreviated, time: .standard))
                            }
                        }.buttonStyle(TVActionStyle())
                            .accessibilityIdentifier("saved-run-\(run.id.uuidString)")
                    }
                }.padding(60)
            }
        }
        .sheet(item: $selectedScene) { scene in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(scene.name).font(.system(size: 50, weight: .semibold))
                    Text(scene.homeName).foregroundStyle(TVTheme.secondary)
                    if let date = scene.lastExecution {
                        Text("Last execution · \(date.formatted(date: .abbreviated, time: .standard))")
                    }
                    Text("Actions exposed by Apple Home").font(.system(size: 30, weight: .semibold))
                    if scene.actions.isEmpty { Text("No action details available.") }
                    ForEach(Array(scene.actions.enumerated()), id: \.offset) { _, action in
                        Text(action).tvRow().focusable()
                    }
                    Text("Apple Home may omit speaker playback and other private actions.")
                        .font(.system(size: 22)).foregroundStyle(TVTheme.secondary)
                    Button("Done") { selectedScene = nil }
                }.padding(60)
            }
        }
        .alert(item: $launchScene) { scene in
            Alert(title: Text("Run \(scene.name)?"),
                  message: Text("Apple Home will apply this scene in \(scene.homeName). House Call will record the result."),
                  primaryButton: .default(Text("Run scene")) { home.execute(scene); displayedRun = monitor.activeRun; openTimeline() },
                  secondaryButton: .cancel())
        }
    }

    private var menu: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(TVPage.allCases, id: \.self) { tab in
                Button {
                    page = tab
                    contentFocus = firstControl(on: tab)
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: tab.icon).frame(width: 32).accessibilityHidden(true)
                        Text(LocalizedStringKey(tab.rawValue))
                        Spacer(minLength: 0)
                        if tab == page { Image(systemName: "chevron.forward").font(.caption).accessibilityHidden(true) }
                    }
                }
                .buttonStyle(TVMenuStyle(selected: tab == page))
                .focused($menuFocus, equals: tab)
                .accessibilityIdentifier("tv-menu-\(tab.rawValue)")
                .accessibilityAddTraits(tab == page ? .isSelected : [])
                .accessibilityHint("Opens the page controls")
            }
            Spacer()
            if menuFocus != nil {
                Label(layoutDirection == .rightToLeft ? "Center or Left to enter" : "Center or Right to enter",
                      systemImage: "smallcircle.filled.circle")
            } else {
                if case .device = contentFocus {
                    Label("Center for history", systemImage: "smallcircle.filled.circle")
                }
                if (contentFocus == .primary || finishFocus) && (page == .timeline || (page == .overview && monitor.activeRun != nil)) {
                    Label("Choose action", systemImage: "arrow.left.and.right")
                }
                Label("Menu", systemImage: "arrow.backward")
            }
        }
        .font(.system(size: 21, weight: .medium))
        .foregroundStyle(TVTheme.secondary)
        .frame(width: 242)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .focusSection()
    }

    private var sortedDevices: [ObservedDevice] {
        monitor.devices.sorted { lhs, rhs in
            let left = devicePositions[lhs.id] ?? .max
            let right = devicePositions[rhs.id] ?? .max
            return left == right ? ObservedDevice.diagnosticOrder(lhs, rhs) : left < right
        }
    }

    private func rememberDevicePositions() {
        devicePositions = Dictionary(uniqueKeysWithValues: sortedDevices.enumerated().map { ($0.element.id, $0.offset) })
    }

    private func firstControl(on destination: TVPage) -> TVContentFocus {
        if destination == .devices, let first = sortedDevices.first {
            return .device(first.id)
        }
        return .primary
    }

    private func openTimeline() {
        page = .timeline
        enterTimelineControls = true
    }

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Home health").font(.system(size: 54, weight: .semibold))
                HStack(alignment: .top, spacing: 22) {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Network services", systemImage: "dot.radiowaves.left.and.right")
                            .font(.system(size: 25, weight: .medium)).foregroundStyle(TVTheme.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text("\(monitor.devices.filter(\.available).count)")
                                .font(.system(size: 84, weight: .medium, design: .rounded)).monospacedDigit()
                            Text("advertised").font(.system(size: 31)).foregroundStyle(TVTheme.secondary)
                        }
                        Text(monitor.status).font(.system(size: 23)).foregroundStyle(TVTheme.secondary)
                    }.tvCard()
                    VStack(alignment: .leading, spacing: 15) {
                        Label("Scene observation", systemImage: "waveform")
                            .font(.system(size: 25, weight: .medium)).foregroundStyle(TVTheme.secondary)
                        Text(monitor.activeRun == nil ? "Ready to observe" : "Recording a scene")
                            .font(.system(size: 40, weight: .semibold))
                        if monitor.activeRun == nil {
                            Text("Mark the start, then run your scene as usual.")
                                .font(.system(size: 23)).foregroundStyle(TVTheme.secondary)
                        }
                        runControls
                    }.tvCard()
                }
                if !home.unreachable.isEmpty {
                    Text("Apple Home reports no response").font(.system(size: 33, weight: .semibold))
                    ForEach(home.unreachable) { accessory in
                        HStack(spacing: 20) {
                            Image(systemName: "exclamationmark.circle").foregroundStyle(TVTheme.amber)
                            Text(accessory.name).font(.system(size: 28, weight: .medium))
                            Spacer()
                            Text(accessory.location).font(.system(size: 23)).foregroundStyle(TVTheme.secondary)
                        }.tvRow().accessibilityElement(children: .combine).focusable()
                    }
                }
                Text("Latest observations").font(.system(size: 33, weight: .semibold))
                if monitor.events.isEmpty { empty("Waiting for observations", "New events will appear here as the TV observes them.") }
                ForEach(monitor.events.prefix(4)) { event in EventLine(event: event) }
                Button("View timeline") { displayedRun = nil; openTimeline() }.buttonStyle(TVActionStyle())
            }.padding(12)
        }
    }

    private var devices: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Network devices").font(.system(size: 42, weight: .semibold))
                Spacer()
                if !monitor.devices.isEmpty {
                    Text(monitor.devices.count == 1 ? "1 Bonjour service" : "\(monitor.devices.count) Bonjour services")
                        .font(.system(size: 23)).foregroundStyle(TVTheme.secondary)
                }
            }.padding(.horizontal, 8)
            if monitor.devices.isEmpty {
                empty("Waiting for network services", "Keep House Call open while devices advertise on this LAN.")
                    .accessibilityElement(children: .combine).focusable().focused($contentFocus, equals: .primary)
                    .accessibilityIdentifier("tv-devices-empty")
            } else {
                let ordered = sortedDevices
                TimelineView(.periodic(from: .now, by: 5)) { _ in
                    // A live probe can publish a newer timestamp between clock ticks.
                    let now = Date.now
                    ScrollView {
                        LazyVGrid(columns: deviceColumns, alignment: .leading, spacing: 8) {
                            ForEach(ordered) { device in
                                Button {
                                    historyReturnFocus = device.id
                                    historyDevice = device
                                } label: {
                                    TVDeviceTile(device: device, now: now,
                                                 averageMS: monitor.averageProbeMS(for: device.id, at: now),
                                                 focused: contentFocus == .device(device.id))
                                }
                                .buttonStyle(TVDeviceTileStyle())
                                .focused($contentFocus, equals: .device(device.id))
                                .accessibilityHint("Shows response history and probe statistics")
                                .accessibilityIdentifier("tv-device-\(device.id)")
                            }
                        }.padding(8)
                    }
                }
            }
        }
        .onChange(of: monitor.devices.map(\.id)) { previous, _ in
            if !devicePositions.isEmpty {
                // Preserve the current order and append newcomers in diagnostic order.
                rememberDevicePositions()
            } else if contentFocus == .primary, previous.isEmpty, let first = sortedDevices.first {
                contentFocus = .device(first.id)
            }
        }
    }

    private var timeline: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Observation timeline").font(.system(size: 48, weight: .semibold))
                HStack(spacing: 12) {
                    runControls
                    Button("Recorded runs") {
                        runPicker = TVRunPicker(runs: monitor.recentRuns())
                    }.buttonStyle(TVActionStyle())
                    if let active = monitor.activeRun, displayedRun != active {
                        Button("View active run") { displayedRun = active }.buttonStyle(TVActionStyle())
                    }
                    if displayedRun != nil {
                        Button("Show all events") { displayedRun = nil }.buttonStyle(TVActionStyle())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).focusSection()
                if let run = displayedRun {
                    TVRunTrace(monitor: monitor, runID: run)
                } else {
                    if monitor.events.isEmpty { empty("No recorded events", "Events appear here as this TV observes them.") }
                    LazyVStack(spacing: 8) {
                        ForEach(monitor.events) { event in EventLine(event: event).focusable() }
                    }
                }
            }.padding(12)
        }
        .task(id: enterTimelineControls) {
            guard enterTimelineControls else { return }
            contentFocus = .primary
            enterTimelineControls = false
        }
    }

    private var scenes: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Apple Home scenes").font(.system(size: 48, weight: .semibold))
                Text(home.status).font(.system(size: 24)).foregroundStyle(TVTheme.secondary)
                if !home.wasRequested {
                    Text("Connect to see your scenes and record supported accessory changes alongside network observations.")
                        .font(.system(size: 26)).foregroundStyle(TVTheme.secondary)
                }
                Button(home.wasRequested ? "Disconnect Apple Home" : "Connect Apple Home") {
                    if home.wasRequested { home.disconnect() } else { home.connect(monitor) }
                }.buttonStyle(TVActionStyle()).focused($contentFocus, equals: .primary)
                if home.isConnected && home.scenes.isEmpty {
                    empty("No scenes exposed", "You can still mark a run from Overview and watch the network timeline.")
                }
                if !home.scenes.isEmpty {
                    if monitor.activeRun != nil {
                        Text("Finish the current observation in Timeline to observe or run another scene.")
                            .font(.system(size: 24)).foregroundStyle(TVTheme.secondary)
                    } else if home.executing != nil {
                        Text("Waiting for Apple Home to finish the previous scene request.")
                            .font(.system(size: 24)).foregroundStyle(TVTheme.secondary)
                    }
                }
                ForEach(home.scenes) { scene in
                    VStack(alignment: .leading, spacing: 12) {
                        Text(scene.name).font(.system(size: 30, weight: .medium))
                        Text(scene.homeName).font(.system(size: 21)).foregroundStyle(TVTheme.secondary)
                        HStack(spacing: 14) {
                            Button("Details") { selectedScene = scene }
                                .accessibilityIdentifier("tv-scene-\(scene.id.uuidString)-details")
                            Button("Observe") {
                                monitor.beginRun(scene.name)
                                displayedRun = monitor.activeRun
                                openTimeline()
                            }
                            .disabled(monitor.activeRun != nil)
                            .accessibilityIdentifier("tv-scene-\(scene.id.uuidString)-observe")
                            Button("Run scene…") { launchScene = scene }
                                .disabled(home.executing != nil || monitor.activeRun != nil)
                                .accessibilityIdentifier("tv-scene-\(scene.id.uuidString)-run")
                        }
                        .buttonStyle(TVActionStyle(fillsWidth: true))
                    }.tvRow().focusSection()
                }
            }.padding(12)
        }
    }

    private var runControls: some View {
        HStack(spacing: 12) {
            Button(monitor.activeRun == nil ? "Observe a run" : "Mark Siri warning") {
                if monitor.activeRun != nil {
                    monitor.markWarning()
                } else {
                    namedRun = ""
                    showingRunSheet = true
                }
            }.buttonStyle(TVActionStyle()).focused($contentFocus, equals: .primary)
            if monitor.activeRun != nil {
                Button("Finish run") {
                    contentFocus = .primary
                    monitor.endRun()
                }
                .buttonStyle(TVActionStyle()).focused($finishFocus)
            }
        }
    }

    private var runSheet: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("Observe a scene").font(.system(size: 48, weight: .semibold))
            Text("Start the timeline, then run the scene yourself.")
            TextField("Scene name", text: $namedRun)
            HStack(spacing: 20) {
                Button("Start observation") {
                    let name = namedRun.trimmingCharacters(in: .whitespacesAndNewlines)
                    monitor.beginRun(name.isEmpty ? "Scene run" : name)
                    displayedRun = monitor.activeRun
                    // Mount the destination before the sheet hands remote focus back.
                    page = .timeline
                    startedRunFromSheet = true
                    showingRunSheet = false
                }
                Button("Cancel") { showingRunSheet = false }
            }
        }.padding(60).frame(maxWidth: 1000)
    }

    private func empty(_ title: String, _ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 29, weight: .medium))
            Text(message).font(.system(size: 23)).foregroundStyle(TVTheme.secondary)
        }.tvCard()
    }
}

private struct TVRunTrace: View {
    @ObservedObject var monitor: HouseMonitor
    let runID: UUID
    @State private var savedEvents: [HouseEvent] = []

    var body: some View {
        let live = monitor.events.filter { $0.runID == runID }
        let known = Set(live.map(\.id))
        let events = (live + savedEvents.filter { $0.runID == runID && !known.contains($0.id) })
            .sorted { $0.time > $1.time }
        return VStack(alignment: .leading, spacing: 15) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Run summary").font(.system(size: 22, weight: .semibold)).foregroundStyle(TVTheme.green)
                    Spacer()
                    if let opening = events.last(where: { $0.kind == .marker && $0.detail == "Observation window opened" }) {
                        Text(opening.subject).font(.system(size: 22, weight: .semibold)).foregroundStyle(TVTheme.secondary)
                    }
                }
                Text(RunStory(events: events).summary).font(.system(size: 27))
            }.tvCard()
            LazyVStack(spacing: 8) { ForEach(events) { EventLine(event: $0).focusable() } }
        }
        .task(id: runID) { savedEvents = monitor.history(for: runID) }
    }
}

private struct EventLine: View {
    var event: HouseEvent
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 22) {
            Text(event.time, format: .dateTime.hour().minute().second())
                .font(.system(size: 21, design: .monospaced)).foregroundStyle(TVTheme.secondary)
            Text(event.kind.rawValue.capitalized)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(event.kind == .marker ? TVTheme.amber : TVTheme.green)
                .frame(width: 155, alignment: .leading)
            VStack(alignment: .leading, spacing: 5) {
                Text(event.subject).font(.system(size: 27, weight: .medium))
                Text(event.detail).font(.system(size: 22)).foregroundStyle(TVTheme.secondary)
            }
            Spacer()
            if let ms = event.milliseconds {
                Text("\(Int(ms.rounded())) ms").font(.system(size: 23, design: .monospaced))
            }
        }.tvRow().accessibilityElement(children: .combine)
    }
}

private struct TVMenuStyle: ButtonStyle {
    let selected: Bool
    @Environment(\.isFocused) private var focus

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 26, weight: selected ? .bold : .medium))
            .padding(.horizontal, 15).padding(.vertical, 16)
            .foregroundStyle(focus ? TVTheme.ink : selected ? TVTheme.green : TVTheme.secondary)
            .background(focus ? TVTheme.green : selected ? TVTheme.card : .clear, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct TVActionStyle: ButtonStyle {
    var fillsWidth = false
    @Environment(\.isFocused) private var focus
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 23, weight: .semibold))
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .padding(.vertical, 11).padding(.horizontal, 18)
            .foregroundStyle(focus ? TVTheme.ink : TVTheme.paper)
            .background(focus ? TVTheme.green : Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
            .opacity(isEnabled ? 1 : 0.5)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

private extension View {
    func tvCard() -> some View {
        frame(maxWidth: .infinity, alignment: .leading).padding(27)
            .background(TVTheme.card, in: RoundedRectangle(cornerRadius: 20))
            .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(TVTheme.line, lineWidth: 1) }
    }

    func tvRow() -> some View {
        padding(.vertical, 15).padding(.horizontal, 19)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TVTheme.card, in: RoundedRectangle(cornerRadius: 12))
    }
}
