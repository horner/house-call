import Charts
import SwiftUI

struct DevicePanel: View {
    let devices: [ObservedDevice]
    let events: [HouseEvent]
    @Binding var selection: String?
    @State private var query = ""

    private var matches: [ObservedDevice] {
        devices
            .filter { query.isEmpty || ($0.name + " " + $0.service).localizedCaseInsensitiveContains(query) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            TextField("Search services", text: $query)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 330)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    CardTitle(title: "Services", symbol: "antenna.radiowaves.left.and.right")
                    Spacer()
                    Text("\(matches.count)").monospacedDigit().foregroundStyle(HousePalette.muted)
                }.padding(16)
                Divider()
                if matches.isEmpty {
                    Text(query.isEmpty ? "Waiting for visible services." : "No matching services.")
                        .font(.callout).foregroundStyle(HousePalette.muted).padding(17)
                }
                ForEach(matches) { device in
                    Button {
                        selection = selection == device.id ? nil : device.id
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: selection == device.id ? "chevron.down" : "chevron.right")
                                .font(.caption)
                                .frame(width: 10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(device.name).font(.system(size: 13, weight: .semibold))
                                Text(device.service).font(.system(size: 11, design: .monospaced)).foregroundStyle(HousePalette.muted)
                            }
                            Spacer()
                            Label {
                                Text(device.presence.label)
                            } icon: {
                                Circle().fill(device.presence.badgeColor).frame(width: 6, height: 6)
                            }
                            .font(.caption)
                            .foregroundStyle(device.presence.badgeColor)
                            Text(device.latencyMS.map { "\(Int($0.rounded())) ms" } ?? "—")
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 65, alignment: .trailing)
                        }
                        .contentShape(Rectangle())
                        .padding(.vertical, 10)
                        .padding(.horizontal, 16)
                    }
                    .buttonStyle(.plain)
                    if selection == device.id { deviceDetail(device) }
                    if device.id != matches.last?.id { Divider().padding(.horizontal, 16) }
                }
            }.hcCard()
        }
    }

    private func deviceDetail(_ device: ObservedDevice) -> some View {
        let samples = Array(events.filter { $0.subject == device.name && $0.kind == .reachability && $0.milliseconds != nil }.prefix(60).reversed())
        return VStack(alignment: .leading, spacing: 10) {
            Text("Last seen \(device.lastSeen.formatted(date: .abbreviated, time: .standard))")
                .font(.callout).foregroundStyle(HousePalette.muted)
            if samples.count > 1 {
                Text("Recent connection times").font(.caption.weight(.medium))
                Chart(samples) { sample in
                    if let duration = sample.milliseconds {
                        LineMark(x: .value("Time", sample.time), y: .value("Milliseconds", duration))
                            .foregroundStyle(HousePalette.green)
                        PointMark(x: .value("Time", sample.time), y: .value("Milliseconds", duration))
                            .symbolSize(12)
                            .foregroundStyle(HousePalette.green)
                    }
                }
                .chartYAxisLabel("ms").frame(height: 110)
            }
        }
        .padding(.horizontal, 36)
        .padding(.bottom, 12)
    }
}
