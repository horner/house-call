import SwiftUI

struct LinkPanel: View {
    @ObservedObject var monitor: HouseMonitor
    #if os(tvOS)
    let contentFocus: FocusState<TVContentFocus?>.Binding
    #endif
    @ObservedObject private var link = HouseLink.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var input = ""
    @State private var showCode = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            #if os(macOS) || targetEnvironment(macCatalyst)
            Text("Apple TV connection").font(.title.bold())
            Text("Share a read-only health snapshot with a paired Apple TV on this network.")
            if link.running {
                Label("\(link.readers) connected", systemImage: "appletv")
                Button("Stop sharing") { link.stop() }
            } else {
                Text("On Apple TV, open Mac mini and choose Find Macs. Enter the five groups shown there.")
                SecureField("TV pairing code", text: $input)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 380)
                    .onSubmit { startSharing() }
                HStack {
                    Button("Share with this TV") { startSharing() }
                        .disabled(PairingSecret.normalize(input) == nil)
                    if let secret = link.secret {
                        Button("Use saved pairing") { link.share(with: secret) }
                    }
                }
            }
            #else
            Text("Mac connection").font(.title.bold())
            if link.running {
                Text("Open Apple TV in the House Call sidebar on your Mac, enter this TV’s code, then select the Mac here.")
                if showCode, let secret = link.secret {
                    Text(PairingSecret.display(secret))
                        .font(.system(.title3, design: .monospaced)).bold()
                        .accessibilityLabel("Pairing code " + secret.map(String.init).joined(separator: " "))
                }
            }
            Button {
                if link.running {
                    showCode.toggle()
                } else {
                    showCode = link.secret == nil
                    link.browse()
                }
            } label: {
                if link.running {
                    Text(showCode ? "Hide pairing code" : "Show pairing code")
                } else {
                    Text("Find Macs")
                }
            }
            #if os(tvOS)
            .focused(contentFocus, equals: .primary)
            #endif
            if link.running {
                ForEach(link.candidates) { candidate in
                    Button { link.select(candidate); showCode = false } label: {
                        Label(candidate.name, systemImage: "desktopcomputer")
                    }
                }
                Button("Disconnect") {
                    link.stop()
                    showCode = false
                    #if os(tvOS)
                    contentFocus.wrappedValue = .primary
                    #endif
                }
            }
            if let snapshot = link.snapshot, let receivedAt = link.receivedAt {
                TimelineView(.periodic(from: .now, by: 5)) { context in
                    let stale = !link.connected || context.date.timeIntervalSince(receivedAt) > 15
                    VStack(alignment: .leading, spacing: 10) {
                        Text(stale ? "Last Mac snapshot" : "Mac snapshot").font(.headline)
                        Text("\(snapshot.devices.filter(\.available).count) of \(snapshot.devices.count) services available")
                        Text(snapshot.observing ? "Mac monitoring active" : "Mac monitoring paused")
                        if snapshot.activeRun != nil { Text("Mac scene observation in progress") }
                        Text("Received \(receivedAt.formatted(date: .abbreviated, time: .standard))")
                            .font(.caption).foregroundStyle(.secondary)
                        ForEach(Array(snapshot.events.prefix(5))) { event in
                            Text("\(event.time.formatted(date: .omitted, time: .standard))   \(event.subject) · \(event.detail)")
                                .font(.body).lineLimit(2)
                        }
                    }
                }
            }
            #endif
            Text(link.status).foregroundStyle(.secondary)
            if let note = link.pairingNote { Text(note).foregroundStyle(.secondary) }
            if link.secret != nil {
                Button("Forget pairing", role: .destructive) {
                    link.forget()
                    input = ""
                    showCode = false
                    #if os(tvOS)
                    contentFocus.wrappedValue = .primary
                    #endif
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { link.attach(monitor) }
        #if os(tvOS)
        .onChange(of: scenePhase) { _, phase in if phase == .background { link.stop() } }
        #endif
    }

    #if os(macOS) || targetEnvironment(macCatalyst)
    private func startSharing() {
        guard let secret = PairingSecret.normalize(input) else { return }
        link.share(with: secret)
        input = ""
    }
    #endif
}
