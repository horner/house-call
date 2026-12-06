import AppKit
import SwiftUI

@MainActor
private final class HouseAppDelegate: NSObject, NSApplicationDelegate {
    weak var monitor: HouseMonitor?
    weak var capture: PacketCapture?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        capture?.stop()
        monitor?.stop()
    }
}

@main
struct HouseCallApp: App {
    @NSApplicationDelegateAdaptor(HouseAppDelegate.self) private var delegate
    @StateObject private var monitor: HouseMonitor
    @StateObject private var capture = PacketCapture()
    @State private var started = false

    init() {
        #if DEBUG
        let testStore = ProcessInfo.processInfo.environment["HOUSE_CALL_TEST_DB"].map { URL(fileURLWithPath: $0) }
        _monitor = StateObject(wrappedValue: HouseMonitor(storageURL: testStore))
        #else
        _monitor = StateObject(wrappedValue: HouseMonitor())
        #endif
    }

    var body: some Scene {
        Window("House Call", id: "house-call") {
            HouseDashboard(monitor: monitor, capture: capture)
                .frame(minWidth: 900, minHeight: 610)
                .preferredColorScheme(.light)
                .onAppear {
                    delegate.monitor = monitor
                    delegate.capture = capture
                    if !started {
                        started = true
                        monitor.start()
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 780)

        MenuBarExtra("House Call", systemImage: "waveform.path.ecg") {
            HouseMenu(monitor: monitor, capture: capture)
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
