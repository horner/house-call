import SwiftUI

struct PacketPanel: View {
    @ObservedObject var capture: PacketCapture
    @ObservedObject var monitor: HouseMonitor

    private var latest: [HouseEvent] {
        Array(monitor.events.filter { $0.kind == .packet }.sorted { $0.time > $1.time }.prefix(24))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            VStack(alignment: .leading, spacing: 15) {
                CardTitle(title: "Capture settings", symbol: "cable.connector")
                Grid(alignment: .leading, horizontalSpacing: 15, verticalSpacing: 11) {
                    GridRow {
                        Text("Interface")
                        HStack {
                            Picker("Interface", selection: $capture.interface) {
                                if capture.interfaces.isEmpty { Text("No active interface").tag("") }
                                ForEach(capture.interfaces) { item in Text(item.title).tag(item.id) }
                            }.labelsHidden().frame(maxWidth: 270, alignment: .leading)
                            Button { capture.refreshInterfaces() } label: { Image(systemName: "arrow.clockwise") }
                                .help("Refresh interfaces").accessibilityLabel("Refresh interfaces")
                        }
                    }
                    GridRow {
                        Text("Traffic")
                        Picker("Capture filter", selection: $capture.filterByHost) {
                            Text("Bonjour").tag(false)
                            Text("One device").tag(true)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 270, alignment: .leading)
                    }
                    if capture.filterByHost {
                        GridRow {
                            Text("Device address")
                            TextField("IPv4 or IPv6 address", text: $capture.host)
                                .textFieldStyle(.roundedBorder)
                                .frame(maxWidth: 270)
                        }
                    }
                    GridRow {
                        Text("Port mirror")
                        Toggle("Accept mirrored traffic", isOn: $capture.promiscuous)
                    }
                }
                .disabled(capture.running)
                Text(capture.promiscuous ?
                     "A switch must mirror the desired traffic to this interface. House Call records headers for up to 60 seconds or 256 packets." :
                     "Records headers delivered to this interface for up to 60 seconds or 256 packets. Packet contents are discarded.")
                    .font(.callout).foregroundStyle(HousePalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button {
                        capture.running ? capture.stop() : capture.start(monitor: monitor)
                    } label: {
                        Label(capture.running ? "Stop capture" : "Start capture", systemImage: capture.running ? "stop.fill" : "waveform")
                    }
                    .buttonStyle(PrimaryAction())
                    .disabled(!capture.running && (!monitor.active || capture.interface.isEmpty))
                    Text(capture.status).font(.callout).foregroundStyle(HousePalette.muted)
                }
                if let error = capture.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .textSelection(.enabled)
                        .font(.callout)
                        .foregroundStyle(HousePalette.rust)
                }
                if capture.packetCount > 0 || capture.dropped != nil {
                    HStack {
                        Text("\(capture.packetCount) packets")
                        Text(ByteCountFormatter.string(fromByteCount: Int64(capture.byteCount), countStyle: .file))
                        if let dropped = capture.dropped { Text("\(dropped) kernel drops") }
                    }
                    .font(.system(size: 12, design: .monospaced))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18).hcCard()

            if !latest.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    CardTitle(title: "Recent packet observations", symbol: "waveform.path.ecg").padding(16)
                    Divider()
                    ForEach(latest) { event in DesktopEventRow(event: event) }
                }.hcCard()
            }
        }
    }
}
