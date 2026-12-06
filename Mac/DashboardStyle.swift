import SwiftUI

enum HousePalette {
    static let ink = Color(red: 0.11, green: 0.17, blue: 0.16)
    static let rail = Color(red: 0.085, green: 0.14, blue: 0.14)
    static let paper = Color(red: 0.969, green: 0.968, blue: 0.947)
    static let surface = Color(red: 0.998, green: 0.998, blue: 0.982)
    static let line = Color(red: 0.83, green: 0.84, blue: 0.80)
    static let muted = Color(red: 0.33, green: 0.38, blue: 0.36)
    static let green = Color(red: 0.08, green: 0.39, blue: 0.29)
    static let rust = Color(red: 0.60, green: 0.24, blue: 0.12)
    static let gold = Color(red: 0.99, green: 0.74, blue: 0.38)
}

extension View {
    func hcCard() -> some View {
        self.background(HousePalette.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(HousePalette.line, lineWidth: 1))
    }
}

struct CardTitle: View {
    let title: String
    let symbol: String

    var body: some View {
        Label {
            Text(title).font(.system(size: 16, weight: .semibold))
        } icon: {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium))
        }
        .foregroundStyle(HousePalette.ink)
    }
}

struct PrimaryAction: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(HousePalette.ink.opacity(configuration.isPressed ? 0.76 : 1), in: RoundedRectangle(cornerRadius: 6))
            .foregroundStyle(.white)
    }
}

struct RailButtonStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 9)
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
            .background(.white.opacity(selected ? 0.13 : (configuration.isPressed ? 0.08 : 0)), in: RoundedRectangle(cornerRadius: 6))
            .foregroundStyle(selected ? .white : .white.opacity(0.74))
    }
}

enum DashboardPage: String, CaseIterable, Identifiable {
    case overview = "Overview", devices = "Devices", timeline = "Timeline", capture = "Packet capture", link = "Apple TV"
    var id: Self { self }

    var icon: String {
        switch self {
        case .overview: return "rectangle.grid.2x2"
        case .devices: return "hifispeaker.2"
        case .timeline: return "list.bullet.indent"
        case .capture: return "waveform.path.ecg"
        case .link: return "appletv"
        }
    }
}

extension DevicePresence {
    var badgeColor: Color {
        switch self {
        case .responding: return HousePalette.green
        case .connectionFailed: return HousePalette.rust
        case .remembered, .absent, .advertised: return HousePalette.muted
        }
    }
}

extension EventKind {
    var desktopLabel: String {
        switch self {
        case .discovery: return "Discovery"
        case .reachability: return "Probe"
        case .home: return "Home"
        case .marker: return "Run"
        case .packet: return "Packet"
        case .system: return "System"
        }
    }

    var desktopSymbol: String {
        switch self {
        case .discovery: return "dot.radiowaves.left.and.right"
        case .reachability: return "point.topleft.down.to.point.bottomright.curvepath"
        case .home: return "house"
        case .marker: return "bookmark"
        case .packet: return "waveform.path.ecg"
        case .system: return "desktopcomputer"
        }
    }
}
