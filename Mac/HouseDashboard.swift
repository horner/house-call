import SwiftUI

struct HouseDashboard: View {
    @ObservedObject var monitor: HouseMonitor
    @ObservedObject var capture: PacketCapture
    @StateObject private var launcher = ShortcutLauncher()
    @State private var page: DashboardPage = .overview
    @State private var runName = "Good Morning"
    @State private var scopeRun: UUID?
    @State private var scopeKind: EventKind?
    @State private var search = ""
    @State private var selectedDevice: String?

    private var events: [HouseEvent] {
        monitor.events.sorted { $0.time > $1.time }
    }

    var body: some View {
        HStack(spacing: 0) {
            rail
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    switch page {
                    case .overview: overview
                    case .devices:
                        DevicePanel(devices: monitor.devices, events: events, selection: $selectedDevice)
                    case .timeline: timeline
                    case .capture: PacketPanel(capture: capture, monitor: monitor)
                    case .link:
                        LinkPanel(monitor: monitor)
                            .frame(maxWidth: .infinity, minHeight: 340, alignment: .leading)
                            .padding(20)
                            .hcCard()
                    }
                }
                .padding(.horizontal, 30)
                .padding(.top, 29)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(HousePalette.paper)
        }
        .tint(HousePalette.green)
    }

    private var rail: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 10) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(HousePalette.rail)
                    .frame(width: 36, height: 36)
                    .background(HousePalette.gold, in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)
                Text("House Call")
                    .foregroundStyle(.white)
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
            }
            .padding(.horizontal, 10)

            VStack(spacing: 4) {
                ForEach(DashboardPage.allCases) { item in
                    Button {
                        page = item
                    } label: {
                        HStack(spacing: 11) {
                            Image(systemName: item.icon).frame(width: 19)
                            Text(item.rawValue)
                                .font(.system(size: 13, weight: page == item ? .semibold : .regular))
                        }
                    }
                    .buttonStyle(RailButtonStyle(selected: page == item))
                    .accessibilityAddTraits(page == item ? [.isSelected] : [])
                }
            }

            Spacer()
            VStack(alignment: .leading, spacing: 9) {
                Divider().overlay(.white.opacity(0.18))
                HStack(spacing: 6) {
                    Circle().fill(monitor.active ? Color.mint : Color.gray).frame(width: 7, height: 7)
                    Text(monitor.active ? "Observing this LAN" : "Observation paused")
                        .font(.system(size: 12, weight: .semibold))
                }
                Button(monitor.active ? "Pause observation" : "Resume observation") {
                    if monitor.active {
                        capture.stop()
                        monitor.stop()
                    } else {
                        monitor.start()
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.82))
                .font(.system(size: 12))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
        }
        .padding(.horizontal, 14)
        .padding(.top, 42)
        .padding(.bottom, 22)
        .frame(width: 189)
        .background(HousePalette.rail.ignoresSafeArea())
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(page == .overview ? "Home overview" : page.rawValue)
                .font(.system(size: 38, weight: .medium, design: .serif))
                .foregroundStyle(HousePalette.ink)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(HousePalette.muted)
                .textSelection(.enabled)
        }
    }

    private var subtitle: String {
        switch page {
        case .overview: return monitor.status
        case .devices: return "Bonjour services and their most recent connection checks from this Mac."
        case .timeline: return "Timestamped observations recorded on this Mac."
        case .capture: return "Inspect packet headers delivered to a local network interface."
        case .link: return "Share a read-only view of this Mac’s observations with your TV."
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 10) {
                MetricTile(label: "Advertised services", value: "\(monitor.devices.filter(\.available).count)", symbol: "dot.radiowaves.left.and.right")
                MetricTile(label: "Failed probes", value: "\(monitor.devices.filter { $0.presence == .connectionFailed }.count)", symbol: "exclamationmark.circle")
                MetricTile(label: "Median latest probe", value: medianLatency, symbol: "timer")
            }
            runPanel
            desktopEventsCard(title: "Recent activity", rows: Array(events.prefix(6)), showMore: true)
        }
    }

    private var medianLatency: String {
        let samples = monitor.devices.filter { $0.presence == .responding }.compactMap(\.latencyMS).sorted()
        guard !samples.isEmpty else { return "—" }
        let middle = samples.count / 2
        let median = samples.count.isMultiple(of: 2) ? (samples[middle - 1] + samples[middle]) / 2 : samples[middle]
        return "\(Int(median.rounded())) ms"
    }

    private var runPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "Scene observation", symbol: "bookmark")
            if let currentRun = monitor.activeRun {
                let marks = events.filter { $0.runID == currentRun && $0.kind == .marker }
                Text(marks.last?.subject ?? "Observing a scene")
                    .font(.title3.weight(.semibold))
                Text("Mark the moment Siri reports a delay. Your markers and the events observed during this window appear together in the timeline.")
                    .foregroundStyle(HousePalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button { monitor.markWarning() } label: { Label("Mark Siri warning", systemImage: "flag") }
                        .buttonStyle(PrimaryAction())
                    Button("Finish observation") {
                        scopeRun = currentRun
                        scopeKind = nil
                        search = ""
                        monitor.endRun()
                        page = .timeline
                    }
                }
            } else {
                Text("Name the scene, start observing, then run it yourself in Home or with Siri.")
                    .foregroundStyle(HousePalette.muted)
                HStack(spacing: 8) {
                    TextField("Scene name", text: $runName)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.large)
                        .frame(maxWidth: 315)
                        .onSubmit(startRun)
                    Button(action: startRun) { Label("Start observation", systemImage: "record.circle") }
                        .buttonStyle(PrimaryAction())
                        .disabled(runName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !monitor.active)
                }
            }
            Divider()
            ShortcutPanel(launcher: launcher, monitor: monitor)
        }
        .font(.system(size: 13))
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hcCard()
    }

    private func startRun() {
        let name = runName.trimmingCharacters(in: .whitespacesAndNewlines)
        if monitor.active && !name.isEmpty && monitor.activeRun == nil { monitor.beginRun(name) }
    }

    private var timeline: some View {
        let starts = monitor.recentRuns()
        let history = scopeRun.map { monitor.history(for: $0).sorted { $0.time > $1.time } } ?? events
        let filtered = history.filter { item in
            (scopeRun == nil || scopeRun == item.runID) &&
            (scopeKind == nil || scopeKind == item.kind) &&
            (search.isEmpty || (item.subject + " " + item.detail).localizedCaseInsensitiveContains(search))
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Picker("Run", selection: $scopeRun) {
                    Text("All observations").tag(Optional<UUID>.none)
                    ForEach(starts) { start in
                        Text("\(start.subject) · \(start.time.formatted(date: .abbreviated, time: .shortened))")
                            .tag(start.runID)
                    }
                }
                .frame(maxWidth: 325)
                Picker("Source", selection: $scopeKind) {
                    Text("All sources").tag(Optional<EventKind>.none)
                    ForEach(EventKind.allCases, id: \.self) { kind in Text(kind.desktopLabel).tag(Optional(kind)) }
                }
                .frame(maxWidth: 190)
                Spacer(minLength: 0)
            }
            if scopeRun != nil {
                VStack(alignment: .leading, spacing: 8) {
                    CardTitle(title: "Run summary", symbol: "bookmark")
                    Text(RunStory(events: history).summary).font(.callout).textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16).hcCard()
            }
            TextField("Search names and observations", text: $search).textFieldStyle(.roundedBorder)
            desktopEventsCard(title: "\(filtered.count) observations", rows: Array(filtered.prefix(250)), showMore: false)
            if filtered.count > 250 { Text("Showing the latest 250 matches.").font(.caption).foregroundStyle(HousePalette.muted) }
        }
    }

    private func desktopEventsCard(title: String, rows: [HouseEvent], showMore: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                CardTitle(title: title, symbol: "list.bullet.indent")
                Spacer()
                if showMore {
                    Button("View timeline") {
                        scopeKind = nil
                        scopeRun = nil
                        search = ""
                        page = .timeline
                    }
                    .buttonStyle(.link)
                }
            }.padding(16)
            Divider()
            if rows.isEmpty {
                Text("No observations to display.")
                    .font(.callout).foregroundStyle(HousePalette.muted)
                    .padding(18)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { event in
                        DesktopEventRow(event: event)
                        if event.id != rows.last?.id { Divider().padding(.horizontal, 16) }
                    }
                }
            }
        }
        .hcCard()
    }
}

private struct MetricTile: View {
    let label: String
    let value: String
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(label).font(.system(size: 12, weight: .medium))
                Spacer()
                Image(systemName: symbol).font(.system(size: 13))
            }.foregroundStyle(HousePalette.muted)
            Text(value)
                .monospacedDigit()
                .font(.system(size: 27, weight: .medium, design: .rounded))
                .foregroundStyle(HousePalette.ink)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hcCard()
    }
}

struct DesktopEventRow: View {
    let event: HouseEvent

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(event.time, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(HousePalette.muted)
                .frame(width: 62, alignment: .leading)
            Image(systemName: event.kind.desktopSymbol)
                .font(.system(size: 12))
                .foregroundStyle(event.kind == .marker ? HousePalette.rust : HousePalette.green)
                .frame(width: 17)
                .help(event.kind.desktopLabel)
            VStack(alignment: .leading, spacing: 3) {
                Text(event.subject).font(.system(size: 13, weight: .semibold))
                Text(event.detail).font(.system(size: 12)).foregroundStyle(HousePalette.muted)
            }
            Spacer(minLength: 2)
            if let latency = event.milliseconds {
                Text("\(Int(latency.rounded())) ms")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(HousePalette.muted)
            }
        }
        .foregroundStyle(HousePalette.ink)
        .textSelection(.enabled)
        .padding(.vertical, 10)
        .padding(.horizontal, 16)
    }
}
