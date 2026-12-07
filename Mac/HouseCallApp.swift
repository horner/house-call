import AppKit
import SwiftUI

@MainActor
private final class HouseAppDelegate: NSObject, NSApplicationDelegate {
    let monitor: HouseMonitor
    let capture = PacketCapture()

    override init() {
        #if DEBUG
        let testStore = ProcessInfo.processInfo.environment["HOUSE_CALL_TEST_DB"].map { URL(fileURLWithPath: $0) }
        monitor = HouseMonitor(storageURL: testStore)
        #else
        monitor = HouseMonitor()
        #endif
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        monitor.start()
        HouseLink.shared.resumeTrustedLink(monitor)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        HouseLink.shared.stop()
        capture.stop()
        monitor.stop()
    }
}

@main
struct HouseCallApp: App {
    @NSApplicationDelegateAdaptor(HouseAppDelegate.self) private var delegate

    var body: some Scene {
        Window("House Call", id: "house-call") {
            HouseDashboard(monitor: delegate.monitor, capture: delegate.capture)
                .frame(minWidth: 900, minHeight: 610)
                .preferredColorScheme(.light)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 780)

        MenuBarExtra("House Call", systemImage: "waveform.path.ecg") {
            HouseMenu(monitor: delegate.monitor, capture: delegate.capture)
        }
    }
}

private struct HouseMenu: View {
    @ObservedObject var monitor: HouseMonitor
    @ObservedObject var capture: PacketCapture
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Open dashboard") {
            openWindow(id: "house-call")
            NSApp.activate()
        }
        Button(monitor.active ? "Pause observation" : "Resume observation") {
            if monitor.active {
                capture.stop()
                monitor.stop()
            } else { monitor.start() }
        }
        if capture.running { Button("Stop packet capture") { capture.stop() } }
        Divider()
        Button("Quit House Call") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
