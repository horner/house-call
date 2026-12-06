import SwiftUI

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
                .onAppear {
                    if phase == .active { resume() }
                }
                .onChange(of: phase) { _, next in
                    if next == .active {
                        resume()
                    } else if next == .background && backgroundSince == nil {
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
}

private struct TVRunPicker: Identifiable {
    let id = UUID()
    let runs: [HouseEvent]
}

struct TVDashboard: View {
    @ObservedObject var monitor: HouseMonitor
    @ObservedObject var home: AppleHomeObserver
    @State private var page = TVPage.overview
    @State private var namedRun = ""
    @State private var showingRunSheet = false
    @State private var launchScene: TVHomeScene?
    @State private var selectedScene: TVHomeScene?
    @State private var displayedRun: UUID?
    @State private var runPicker: TVRunPicker?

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
            HStack(spacing: 12) {
                ForEach(TVPage.allCases, id: \.self) { tab in
                    TVTab(title: tab.rawValue, selected: page == tab) { page = tab }
                }
            }.focusSection()
            Divider().overlay(TVTheme.line)
            Group {
                switch page {
                case .overview:
                    overview
                case .devices:
                    devices
                case .timeline:
                    timeline
                case .scenes:
                    scenes
                case .link:
                    ScrollView {
                        LinkPanel(monitor: monitor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 64).padding(.vertical, 34)
        .foregroundStyle(TVTheme.paper)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(TVTheme.ink.ignoresSafeArea())
        .onAppear { if displayedRun == nil { displayedRun = monitor.activeRun } }
        .sheet(isPresented: $showingRunSheet) { runSheet }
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
                  primaryButton: .default(Text("Run scene")) { home.execute(scene); displayedRun = monitor.activeRun; page = .timeline },
                  secondaryButton: .cancel())
        }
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
                            Button("Observe a run") { namedRun = ""; showingRunSheet = true }
                                .buttonStyle(TVActionStyle())
                        } else { runControls }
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
                        }.tvRow().focusable()
                    }
                }
                Text("Latest observations").font(.system(size: 33, weight: .semibold))
                if monitor.events.isEmpty { empty("Waiting for observations", "New events will appear here as the TV observes them.") }
                ForEach(monitor.events.prefix(4)) { event in EventLine(event: event) }
                Button("View timeline") { displayedRun = nil; page = .timeline }.buttonStyle(TVActionStyle())
            }.padding(12)
        }
    }

    private var devices: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Network devices").font(.system(size: 48, weight: .semibold))
                Text("Bonjour advertisements and connection checks from this Apple TV.")
                    .font(.system(size: 24)).foregroundStyle(TVTheme.secondary)
                if monitor.devices.isEmpty {
                    empty("Waiting for network services", "Keep House Call open while devices advertise on this LAN.")
                }
                ForEach(monitor.devices.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { device in
                    HStack(spacing: 20) {
                        Image(systemName: device.service == "_airplay._tcp" ? "airplayaudio" : "house")
                            .frame(width: 36).foregroundStyle(TVTheme.green)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(device.name).font(.system(size: 30, weight: .medium))
                            Text(device.service).font(.system(size: 20, design: .monospaced)).foregroundStyle(TVTheme.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 6) {
                            Text(device.presence.label).font(.system(size: 23, weight: .medium))
                            Text("Seen \(device.lastSeen.formatted(date: .abbreviated, time: .shortened))")
                                .font(.system(size: 19)).foregroundStyle(TVTheme.secondary)
                        }
                        Text(device.latencyMS.map { "\(Int($0.rounded())) ms" } ?? "—")
                            .monospacedDigit().frame(width: 120, alignment: .trailing)
                    }.tvRow().focusable()
                }
            }.padding(12)
        }
    }

    private var timeline: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Observation timeline").font(.system(size: 48, weight: .semibold))
                HStack(spacing: 12) {
                    if monitor.activeRun != nil { runControls }
                    else { Button("Observe a run") { namedRun = ""; showingRunSheet = true }.buttonStyle(TVActionStyle()) }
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
    }

    private var scenes: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Apple Home scenes").font(.system(size: 48, weight: .semibold))
                Text(home.status).font(.system(size: 24)).foregroundStyle(TVTheme.secondary)
                if !home.wasRequested {
                    Text("Connect to see your scenes and record supported accessory changes alongside network observations.")
                        .font(.system(size: 26)).foregroundStyle(TVTheme.secondary)
                    Button("Connect Apple Home") { home.connect(monitor) }.buttonStyle(TVActionStyle())
                } else {
                    Button("Disconnect Apple Home") { home.disconnect() }.buttonStyle(TVActionStyle())
                }
                if home.isConnected && home.scenes.isEmpty {
                    empty("No scenes exposed", "You can still mark a run from Overview and watch the network timeline.")
                }
                ForEach(home.scenes) { scene in
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(scene.name).font(.system(size: 30, weight: .medium))
                            Text(scene.homeName).font(.system(size: 21)).foregroundStyle(TVTheme.secondary)
                        }
                        Spacer()
                        Button("Details") { selectedScene = scene }.buttonStyle(TVActionStyle())
                        Button("Observe") {
                            monitor.beginRun(scene.name)
                            displayedRun = monitor.activeRun
                            page = .timeline
                        }.buttonStyle(TVActionStyle()).disabled(monitor.activeRun != nil)
                        Button("Run scene…") { launchScene = scene }
                            .buttonStyle(TVActionStyle()).disabled(home.executing != nil || monitor.activeRun != nil)
                    }.tvRow()
                }
            }.padding(12)
        }
    }

    private var runControls: some View {
        HStack(spacing: 12) {
            Button("Mark Siri warning") { monitor.markWarning() }.buttonStyle(TVActionStyle())
            Button("Finish run") { monitor.endRun() }.buttonStyle(TVActionStyle())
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
                    showingRunSheet = false
                    displayedRun = monitor.activeRun
                    page = .timeline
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
        }.tvRow()
    }
}

private struct TVTab: View {
    var title: String
    var selected: Bool
    var action: () -> Void
    @FocusState private var focus: Bool

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 25, weight: selected ? .bold : .medium))
                .padding(.horizontal, 23).padding(.vertical, 10)
                .foregroundStyle(focus ? TVTheme.ink : selected ? TVTheme.green : TVTheme.secondary)
                .background(selected && !focus ? TVTheme.card : Color.clear, in: Capsule())
        }.buttonStyle(.plain).focused($focus)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct TVActionStyle: ButtonStyle {
    @Environment(\.isFocused) private var focus
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 23, weight: .semibold))
            .padding(.vertical, 11).padding(.horizontal, 18)
            .foregroundStyle(focus ? TVTheme.ink : TVTheme.paper)
            .background(focus ? TVTheme.green : Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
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
