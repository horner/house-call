import SwiftUI

struct LinkPanel: View {
    @ObservedObject var monitor: HouseMonitor
    #if os(tvOS)
    let contentFocus: FocusState<TVContentFocus?>.Binding
    #endif
    @ObservedObject private var link = HouseLink.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            #if os(macOS) || targetEnvironment(macCatalyst)
            Text("Apple TV connection").font(.title.bold())
            if link.isPairing {
                pairing
            } else {
                macControls
            }
            #else
            Text("Mac connection").font(.title.bold())
            if link.isPairing {
                pairing
            } else {
                tvControls
                if let snapshot = link.snapshot, let receivedAt = link.receivedAt {
                    snapshotView(snapshot, receivedAt: receivedAt)
                }
            }
            #endif
            if link.comparisonCode == nil {
                Text(link.status).foregroundStyle(.secondary)
            }
            if let note = link.pairingNote { Text(note).foregroundStyle(.secondary) }
            if link.secret != nil && !link.isPairing {
                Button("Forget pairing", role: .destructive) {
                    link.forget()
                    focusPrimaryControl()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { link.attach(monitor) }
        .onDisappear { if link.isPairing { link.cancelPairing() } }
        #if os(tvOS)
        .buttonStyle(TVActionStyle())
        .onChange(of: link.isPairing) { _, active in
            if !active { focusPrimaryControl() }
        }
        #endif
    }

    @ViewBuilder
    private var pairing: some View {
        if let code = link.comparisonCode {
            if let peer = link.pairingPeerName {
                Text("Compare with \(peer)").font(.headline).lineLimit(2)
            } else {
                Text("Compare pairing codes").font(.headline)
            }
            Text(verbatim: code)
                .font(.system(.largeTitle, design: .monospaced).bold())
                .tracking(4)
                #if os(tvOS)
                .padding(.horizontal, 18).padding(.vertical, 8)
                .foregroundStyle(contentFocus.wrappedValue == .primary ? TVTheme.ink : TVTheme.paper)
                .background(contentFocus.wrappedValue == .primary ? TVTheme.green : TVTheme.card,
                            in: RoundedRectangle(cornerRadius: 12))
                .focusable()
                .focused(contentFocus, equals: .primary)
                .task(id: link.locallyApproved) {
                    // The preceding control used the same focus value. Reapply it
                    // once this number has joined the new view's focus hierarchy.
                    contentFocus.wrappedValue = nil
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    focusPrimaryControl()
                }
                #endif
                .accessibilityLabel("Comparison code")
                .accessibilityValue(Text(verbatim: code).speechSpellsOutCharacters())
                .accessibilityIdentifier("link-comparison-code")
            if link.locallyApproved {
                Label("Confirmed here. Waiting for the other device.", systemImage: "checkmark.circle")
                cancelButton
            } else {
                Text("Compare all six digits on the Mac and Apple TV. If they match, choose Codes match on each screen.")
                if link.secret != nil {
                    Text("Confirming on both devices replaces your saved pairing.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                HStack(spacing: 16) {
                    Button("Codes match") { link.approvePairing() }
                        .accessibilityIdentifier("link-approve")
                    Button("Reject pairing", role: .destructive) { link.cancelPairing() }
                        .accessibilityIdentifier("link-reject")
                }
            }
        } else {
            #if os(macOS) || targetEnvironment(macCatalyst)
            Text("On Apple TV, open Mac mini, choose Find Macs, then select this Mac’s pairing invitation.")
            #else
            Text("Waiting for a comparison code from the Mac.")
            #endif
            cancelButton
                #if os(tvOS)
                .focused(contentFocus, equals: .primary)
                #endif
        }
    }

    private var cancelButton: some View {
        Button("Cancel pairing") { link.cancelPairing() }
            .accessibilityIdentifier("link-cancel")
    }

    private func focusPrimaryControl() {
        #if os(tvOS)
        contentFocus.wrappedValue = .primary
        #endif
    }

    #if os(macOS) || targetEnvironment(macCatalyst)
    @ViewBuilder
    private var macControls: some View {
        Text("Share a read-only snapshot of this Mac’s observations with an Apple TV on your network.")
        if link.running {
            Label("\(link.readers) connected", systemImage: "appletv")
            Button("Stop sharing") { link.stop() }
        } else {
            HStack(spacing: 12) {
                Button("Pair an Apple TV") { link.startPairing() }
                    .accessibilityIdentifier("link-start-pairing")
                if let secret = link.secret {
                    Button("Share with saved pairing") { link.share(with: secret) }
                        .accessibilityIdentifier("link-share-saved")
                }
            }
        }
    }
    #else
    @ViewBuilder
    private var tvControls: some View {
        if !link.running {
            Text("On your Mac, open Apple TV and choose Pair an Apple TV or start sharing with a saved pairing.")
        } else if !link.connected && !link.candidates.isEmpty {
            Text("Choose your Mac below. For a new pairing, select its invitation to compare codes.")
        }
        Button {
            if link.running { link.stop() } else { link.browse() }
        } label: {
            if link.connected { Text("Disconnect") }
            else if link.running { Text("Stop searching") }
            else { Text("Find Macs") }
        }
        .accessibilityIdentifier(link.running ? "link-stop" : "link-find-macs")
        .focused(contentFocus, equals: .primary)
        if link.running && !link.connected {
            ForEach(link.candidates) { candidate in
                Button {
                    link.select(candidate)
                    if candidate.isPairingInvitation { focusPrimaryControl() }
                } label: {
                    Label {
                        if candidate.isPairingInvitation {
                            Text("Pair with \(candidate.name)")
                        } else {
                            Text("Connect to \(candidate.name)")
                        }
                    } icon: {
                        Image(systemName: candidate.isPairingInvitation ? "link.badge.plus" : "desktopcomputer")
                    }
                }
                .accessibilityIdentifier((candidate.isPairingInvitation ? "link-invite-" : "link-share-") + candidate.name)
            }
        }
    }

    private func snapshotView(_ snapshot: LinkedSnapshot, receivedAt: Date) -> some View {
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
}
