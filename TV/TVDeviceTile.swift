import SwiftUI

struct TVDeviceTileStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

struct TVDeviceTile: View {
    let device: ObservedDevice
    let now: Date
    let averageMS: Double?
    let focused: Bool
    var snapshotValues = false
    var reportsAverage = true
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    private var service: (name: Text, symbol: String) {
        switch device.service {
        case "_airplay._tcp": (Text("AirPlay"), "airplayaudio")
        case "_hap._tcp": (Text("HomeKit"), "house")
        default: (Text(verbatim: device.service), "network")
        }
    }

    private func latency(_ milliseconds: Double) -> Text {
        let duration = Measurement(value: milliseconds, unit: UnitDuration.milliseconds)
        let numberStyle = FloatingPointFormatStyle<Double>.number.precision(
            milliseconds < 10 ? .fractionLength(0...1) : .fractionLength(0)
        )
        return Text(duration, format: .measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: numberStyle))
    }

    var body: some View {
        let problem = device.presence == .connectionFailed || device.presence == .absent
        let secondary = focused ? TVTheme.ink.opacity(0.80) : TVTheme.secondary
        let seen = TVDeviceSeenTime.text(for: device.lastSeen, relativeTo: now, locale: locale, calendar: calendar)
        let seenLabel = calendar.isDate(device.lastSeen, inSameDayAs: now)
            ? Text("Last seen \(seen)")
            : Text("Last seen \(device.lastSeen, format: .dateTime.year().month().day().hour().minute())")
        let timestamp = HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "clock").imageScale(.small)
            seen
        }
        .foregroundStyle(secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(seenLabel)
        let current = device.currentLatencyMS.map(latency)
        let latest = HStack(alignment: .firstTextBaseline, spacing: 4) {
            if problem {
                Image(systemName: "exclamationmark.circle").accessibilityHidden(true)
            }
            if let current {
                (snapshotValues ? Text("Last \(current)") : Text("Now \(current)")).monospacedDigit()
                    .accessibilityLabel(Text("Latest response \(current)"))
            } else {
                Text(LocalizedStringKey(device.presence.label))
            }
        }
        .foregroundStyle(focused ? TVTheme.ink : problem ? TVTheme.amber : TVTheme.paper)
        let average = averageMS.map(latency)
        let missingAverage = if !reportsAverage { Text("One-minute average unavailable from this Mac") }
            else if snapshotValues { Text("No successful responses in the sampled minute") }
            else { Text("No successful responses in the last minute") }
        let averageText = Text("1m avg \(average ?? Text(verbatim: "—"))")
            .monospacedDigit()
            .accessibilityLabel(average.map { Text("One-minute average \($0)") } ?? missingAverage)
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: service.symbol)
                        .font(.system(size: 18, weight: .medium)).foregroundStyle(secondary)
                    Text(verbatim: device.name)
                        .font(.system(size: 24, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.88)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("\(device.name), \(service.name)"))
                Spacer(minLength: 0)
                timestamp.font(.system(size: 17)).fixedSize(horizontal: true, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    latest.fixedSize()
                    Spacer(minLength: 8)
                    averageText.fixedSize()
                }
                VStack(alignment: .leading, spacing: 3) {
                    latest
                    averageText
                }.fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 20, weight: .medium))
        }
        .padding(.horizontal, 13).padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 84, maxHeight: .infinity, alignment: .leading)
        .foregroundStyle(focused ? TVTheme.ink : TVTheme.paper)
        .background(focused ? TVTheme.green : TVTheme.card, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}
