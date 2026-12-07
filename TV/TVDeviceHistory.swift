import Charts
import SwiftUI

private enum ProbeRange: String, CaseIterable {
    case quarterHour = "15m", hour = "1h", day = "24h", week = "7d", month = "30d"

    var duration: TimeInterval {
        switch self {
        case .quarterHour: 900
        case .hour: 3600
        case .day: 86400
        case .week: 7 * 86400
        case .month: 30 * 86400
        }
    }

    var bucketCount: Int {
        switch self {
        case .quarterHour, .hour: 60
        case .day: 96
        case .week: 84
        case .month: 120
        }
    }

    var label: LocalizedStringKey {
        switch self {
        case .quarterHour: "15 min"
        case .hour: "1 hour"
        case .day: "24 hours"
        case .week: "7 days"
        case .month: "30 days"
        }
    }
}

private struct ProbeChartData {
    let range: ProbeRange
    let interval: ClosedRange<Date>
    let bins: [ProbeHistoryBin]

    var successes: Int { bins.reduce(0) { $0 + $1.successCount } }
    var failures: Int { bins.reduce(0) { $0 + $1.failureCount } }
    var earlier: Int { bins.reduce(0) { $0 + $1.earlierSampleCount } }
    var minimum: Double? { bins.compactMap(\.minimumMS).min() }
    var maximum: Double? { bins.compactMap(\.maximumMS).max() }

    var average: Double? {
        guard successes > 0 else { return nil }
        let total = bins.reduce(0.0) { $0 + ($1.averageMS ?? 0) * Double($1.successCount) }
        return total / Double(successes)
    }
}

struct TVDeviceHistory: View {
    let device: ObservedDevice
    @ObservedObject var monitor: HouseMonitor
    @ObservedObject var link: HouseLink
    let usesMac: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var range = ProbeRange.quarterHour
    @State private var showOutcomes = false
    @State private var history: ProbeChartData?
    @State private var loadError: String?
    @FocusState private var focusedRange: ProbeRange?

    private struct Query: Hashable {
        let range: ProbeRange
        let macAvailability: TVMacHistoryAvailability
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(alignment: .center, spacing: 32) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: device.name)
                        .font(.system(size: 46, weight: .semibold, design: .rounded))
                        .lineLimit(2).accessibilityIdentifier("tv-device-history-title")
                    Group {
                        if usesMac { Text(verbatim: device.service) }
                        else { Text("\(device.service) · Observed by this Apple TV") }
                    }
                        .font(.system(size: 23)).foregroundStyle(TVTheme.secondary)
                }
                Spacer(minLength: 8)
                if usesMac { TVMacSourceStatus(link: link) }
                let devices = usesMac ? link.snapshot?.devices ?? [] : monitor.devices
                let current = devices.first { $0.id == device.id } ?? device
                metric("Latest result", current.currentLatencyMS.map { latency($0) } ?? Text(LocalizedStringKey(current.presence.label)))
                    .accessibilityIdentifier("tv-device-history-latest")
                let average = usesMac ? link.snapshot?.averageMSByService?[device.id] : monitor.averageProbeMS(for: device.id, at: .now)
                metric(usesMac ? "Snapshot 1-min average" : "Past minute average", latency(average))
                    .accessibilityIdentifier("tv-device-history-average")
            }
            HStack(spacing: 16) {
                ForEach(ProbeRange.allCases, id: \.self) { option in
                    Button { range = option } label: {
                        HStack(spacing: 7) {
                            if range == option {
                                Image(systemName: "checkmark").accessibilityHidden(true)
                            }
                            Text(option.label)
                        }
                    }
                    .focused($focusedRange, equals: option)
                    .accessibilityAddTraits(range == option ? .isSelected : [])
                    .accessibilityIdentifier("tv-device-history-range-\(option.rawValue)")
                }
                Spacer()
                Button("Done") { dismiss() }.accessibilityIdentifier("tv-device-history-done")
            }
            .font(.system(size: 24)).focusSection()
            if let history, history.range == range {
                if let loadError {
                    Text("Showing the last loaded range. \(loadError)").font(.system(size: 21)).foregroundStyle(TVTheme.amber)
                }
                if history.bins.isEmpty {
                    message("No probes in this range", usesMac ? Text("Choose a longer range or leave House Call monitoring on the Mac.") : Text("Choose a longer range or leave House Call open while this service is advertised."))
                        .accessibilityIdentifier("tv-device-history-empty")
                } else {
                    graph(history)
                    if history.successes + history.failures > 0 {
                        HStack(spacing: 24) {
                            metric("Range average", latency(history.average))
                            Spacer()
                            metric("Minimum", latency(history.minimum))
                            Spacer()
                            metric("Maximum", latency(history.maximum))
                            Spacer()
                            metric("Successful", Text(history.successes, format: .number))
                                .accessibilityIdentifier("tv-device-history-successful")
                            Spacer()
                            metric("Failed", Text(history.failures, format: .number))
                                .accessibilityIdentifier("tv-device-history-failed")
                        }
                    }
                    if history.earlier > 0 {
                        Text("Earlier successful samples (\(history.earlier, format: .number)) appear as diamonds on the response graph. Probe counts use the newer records.")
                            .font(.system(size: 21)).foregroundStyle(TVTheme.secondary)
                    }
                }
            } else if let loadError {
                message("History unavailable", Text(verbatim: loadError))
            } else {
                ProgressView("Loading response history").frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 64).padding(.vertical, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(TVTheme.paper)
        .buttonStyle(TVActionStyle())
        .background(TVTheme.ink.ignoresSafeArea())
        .defaultFocus($focusedRange, .quarterHour)
        .onExitCommand { dismiss() }
        .task(id: Query(range: range, macAvailability: link.tvHistoryAvailability)) {
            let selected = range
            loadError = nil
            while !Task.isCancelled {
                let end = usesMac ? link.snapshot?.sampledAt ?? .now : .now
                let start = end.addingTimeInterval(-selected.duration)
                do {
                    let bins: [ProbeHistoryBin]
                    if usesMac {
                        bins = try await link.probeHistory(for: device.id, from: start, to: end, bucketCount: selected.bucketCount)
                    } else {
                        bins = try await monitor.probeHistory(for: device.id, from: start, to: end, bucketCount: selected.bucketCount)
                    }
                    guard !Task.isCancelled else { return }
                    history = ProbeChartData(range: selected, interval: start...end, bins: bins)
                    loadError = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    loadError = error.localizedDescription
                }
                if usesMac && link.tvHistoryAvailability != .available { return }
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
            }
        }
    }

    private func latency(_ milliseconds: Double?) -> Text {
        guard let milliseconds else { return Text("—") }
        let value = Measurement(value: milliseconds, unit: UnitDuration.milliseconds)
        return Text(value, format: .measurement(width: .abbreviated, usage: .asProvided,
                    numberFormatStyle: .number.precision(.fractionLength(0...1))))
    }

    private func metric(_ title: LocalizedStringKey, _ value: Text) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 23)).foregroundStyle(TVTheme.secondary)
            value.font(.system(size: 36, weight: .semibold)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func message(_ title: LocalizedStringKey, _ detail: Text) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 33, weight: .semibold))
            detail.font(.system(size: 24)).foregroundStyle(TVTheme.secondary)
        }
        .padding(30).frame(maxWidth: .infinity, alignment: .leading)
        .background(TVTheme.card, in: RoundedRectangle(cornerRadius: 16))
    }

    private func graph(_ data: ProbeChartData) -> some View {
        let width = data.range.duration / Double(data.range.bucketCount)
        let bucketLabel = Text(Duration.seconds(width), format: .units(allowed: [.hours, .minutes, .seconds], width: .wide, maximumUnitCount: 1))
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(showOutcomes ? "Probe outcomes" : "TCP response time").font(.system(size: 32, weight: .semibold))
                    Text("Intervals of \(bucketLabel)").font(.system(size: 21)).foregroundStyle(TVTheme.secondary)
                }
                Spacer()
                Button(showOutcomes ? "Show response time" : "Show outcomes") { showOutcomes.toggle() }
                    .font(.system(size: 24)).accessibilityIdentifier("tv-device-history-switch-chart")
            }
            .focusSection()
            if showOutcomes && data.successes + data.failures == 0 {
                Text("Only earlier response samples are available. Probe outcomes were not recorded for this period.")
                    .foregroundStyle(TVTheme.secondary)
                    .frame(maxWidth: .infinity, minHeight: 320, alignment: .leading)
            } else {
                plot(data, width: width)
                legend(data)
            }
        }
        .padding(26)
        .background(TVTheme.card, in: RoundedRectangle(cornerRadius: 16))
    }

    @ChartContentBuilder
    private func responses(_ bin: ProbeHistoryBin) -> some ChartContent {
        if bin.failureCount > 0 {
            RuleMark(x: .value("Interval", bin.start))
                .lineStyle(StrokeStyle(lineWidth: 2.5, dash: [6, 6]))
                .foregroundStyle(TVTheme.amber)
                .accessibilityLabel("Failed probes")
                .accessibilityValue(Text("\(bin.failureCount, format: .number) at \(bin.start, format: .dateTime.month().day().hour().minute())"))
        }
        if let low = bin.minimumMS, let high = bin.maximumMS, low < high {
            RuleMark(x: .value("Interval", bin.start),
                     yStart: .value("Minimum (ms)", low), yEnd: .value("Maximum (ms)", high))
                .lineStyle(StrokeStyle(lineWidth: 4)).foregroundStyle(TVTheme.green.opacity(0.65))
                .accessibilityHidden(true)
        }
        if let average = bin.averageMS {
            PointMark(x: .value("Interval", bin.start), y: .value("Response time (ms)", average))
                .symbol(.circle).symbolSize(85).foregroundStyle(TVTheme.green)
                .accessibilityLabel("Mean response time")
                .accessibilityValue(Text("\(latency(average)) at \(bin.start, format: .dateTime.month().day().hour().minute())"))
        }
        if let earlier = bin.earlierAverageMS {
            PointMark(x: .value("Interval", bin.start), y: .value("Response time (ms)", earlier))
                .symbol(.diamond).symbolSize(100).foregroundStyle(TVTheme.paper)
                .accessibilityLabel("Earlier successful sample average")
                .accessibilityValue(Text("\(latency(earlier)) at \(bin.start, format: .dateTime.month().day().hour().minute())"))
        }
    }

    @ChartContentBuilder
    private func outcomes(_ bin: ProbeHistoryBin, width: TimeInterval) -> some ChartContent {
        let end = bin.start.addingTimeInterval(width)
        if bin.successCount > 0 {
            RectangleMark(xStart: .value("Start", bin.start), xEnd: .value("End", end),
                          yStart: .value("Count", 0), yEnd: .value("Count", bin.successCount))
                .foregroundStyle(TVTheme.green)
                .accessibilityLabel("Successful probes")
                .accessibilityValue(Text("\(bin.successCount, format: .number) at \(bin.start, format: .dateTime.month().day().hour().minute())"))
        }
        if bin.failureCount > 0 {
            RectangleMark(xStart: .value("Start", bin.start), xEnd: .value("End", end),
                          yStart: .value("Count", bin.successCount), yEnd: .value("Count", bin.successCount + bin.failureCount))
                .foregroundStyle(TVTheme.amber)
                .accessibilityLabel("Failed probes")
                .accessibilityValue(Text("\(bin.failureCount, format: .number) at \(bin.start, format: .dateTime.month().day().hour().minute())"))
        }
    }

    private func plot(_ data: ProbeChartData, width: TimeInterval) -> some View {
        let highestCount = data.bins.map { $0.successCount + $0.failureCount }.max() ?? 0
        let peak = max(data.maximum ?? 0, data.bins.compactMap(\.earlierAverageMS).max() ?? 0)
        return Chart(data.bins) { bin in
            if showOutcomes { outcomes(bin, width: width) } else { responses(bin) }
        }
        .chartXScale(domain: data.interval)
        .chartYScale(domain: 0...max(1, showOutcomes ? Double(highestCount) : peak))
        .chartYAxis {
            if showOutcomes || data.successes > 0 || data.earlier > 0 {
                AxisMarks(position: .leading, values: .automatic(desiredCount: showOutcomes ? min(highestCount + 1, 4) : 4)) {
                    AxisGridLine().foregroundStyle(TVTheme.line)
                    AxisValueLabel().foregroundStyle(TVTheme.secondary).font(.system(size: 23))
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) {
                AxisTick().foregroundStyle(TVTheme.line)
                if data.range == .week || data.range == .month {
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day()).foregroundStyle(TVTheme.secondary).font(.system(size: 23))
                } else {
                    AxisValueLabel(format: .dateTime.hour().minute()).foregroundStyle(TVTheme.secondary).font(.system(size: 23))
                }
            }
        }
        .frame(height: 320)
        .accessibilityLabel(showOutcomes ? Text("Successful and failed probes over the selected range") : Text("TCP response time in milliseconds over the selected range"))
        .accessibilityIdentifier(showOutcomes ? "tv-device-history-outcomes" : "tv-device-history-chart")
    }

    private func legend(_ data: ProbeChartData) -> some View {
        HStack(spacing: 28) {
            if showOutcomes {
                Label("Successful", systemImage: "square.fill").foregroundStyle(TVTheme.green)
                Label("Failed", systemImage: "square.fill").foregroundStyle(TVTheme.amber)
            } else {
                if data.successes > 0 {
                    Label("Mean (ms)", systemImage: "circle.fill").foregroundStyle(TVTheme.green)
                    if data.bins.contains(where: { $0.minimumMS != $0.maximumMS }) {
                        Label("Min–max", systemImage: "arrow.up.and.down").foregroundStyle(TVTheme.green)
                    }
                }
                if data.failures > 0 {
                    HStack(spacing: 8) {
                        Path { path in
                            path.move(to: CGPoint(x: 4, y: 0))
                            path.addLine(to: CGPoint(x: 4, y: 21))
                        }
                        .stroke(style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
                        .frame(width: 8, height: 21).accessibilityHidden(true)
                        Text("Failed probe")
                    }.foregroundStyle(TVTheme.amber)
                }
                if data.earlier > 0 {
                    Label("Earlier samples", systemImage: "diamond.fill")
                }
            }
        }.font(.system(size: 23, weight: .medium))
    }
}
