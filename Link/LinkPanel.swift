import SwiftUI

struct LinkPanel: View {
    @ObservedObject var monitor: HouseMonitor
    #if os(tvOS)
    let contentFocus: FocusState<TVContentFocus?>.Binding
    let returnFocusToMenu: () -> Void
    @State private var showingComparison = false
    #endif
    @ObservedObject private var link = HouseLink.shared
    @State private var confirmingForget = false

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
            tvControls
            if let snapshot = link.snapshot, let receivedAt = link.receivedAt {
                snapshotView(snapshot, receivedAt: receivedAt)
            }
            #endif
            if link.comparisonCode == nil {
                Text(link.status).foregroundStyle(.secondary)
            }
            if let note = link.pairingNote { Text(note).foregroundStyle(.secondary) }
            if link.secret != nil && !link.isPairing {
                Button("Forget pairing…", role: .destructive) { confirmingForget = true }
                    .accessibilityIdentifier("link-forget")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { link.attach(monitor) }
        #if os(tvOS)
        .sheet(isPresented: $confirmingForget, onDismiss: returnFocusToMenu) {
            TVForgetPairing { link.forget() }
        }
        #else
        .onDisappear { if link.isPairing { link.cancelPairing() } }
        .alert("Forget this pairing?", isPresented: $confirmingForget) {
            Button("Cancel", role: .cancel) {}
            Button("Forget pairing", role: .destructive) {
                link.forget()
            }
        } message: {
            Text("This Mac will stop sharing with the paired Apple TV. Pair again to reconnect.")
        }
        #endif
        #if os(tvOS)
        .buttonStyle(TVActionStyle())
        .onChange(of: link.isPairing) { _, active in showingComparison = active }
        .sheet(isPresented: $showingComparison, onDismiss: {
            if link.isPairing { link.cancelPairing() }
            returnFocusToMenu()
        }) { TVPairingComparison(link: link) }
        #endif
    }

    #if !os(tvOS)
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
            Text("On Apple TV, open Mac mini, choose Find Macs, then select this Mac’s pairing invitation.")
            cancelButton
        }
    }

    private var cancelButton: some View {
        Button("Cancel pairing") { link.cancelPairing() }
            .accessibilityIdentifier("link-cancel")
    }
    #endif

    #if os(macOS) || targetEnvironment(macCatalyst)
    @ViewBuilder
    private var macControls: some View {
        if let secret = link.secret {
            Label("Paired with Apple TV", systemImage: "appletv").font(.headline)
            if link.running {
                Text("\(link.readers) connected")
                Button("Stop sharing") { link.pauseSharing() }
            } else {
                Button("Resume sharing") { link.share(with: secret) }
                    .accessibilityIdentifier("link-share-saved")
            }
        } else {
            Text("Share this Mac’s read-only diagnostics with an Apple TV on your network.")
            Button("Pair an Apple TV") { link.startPairing() }
                .accessibilityIdentifier("link-start-pairing")
        }
    }
    #else
    @ViewBuilder
    private var tvControls: some View {
        if link.secret != nil {
            let name = link.peerName ?? String(localized: "Mac")
            Label("Paired with \(name)", systemImage: "link").font(.headline)
                .accessibilityIdentifier("link-saved-pairing")
            if link.connected {
                Text("This Mac supplies the dashboard, device history and timeline.")
                    .focusable().focused(contentFocus, equals: .primary)
            } else {
                Text("House Call reconnects automatically when this Mac is sharing on your network.")
                Button("Retry connection") { link.retryTrustedLink(monitor) }
                    .focused(contentFocus, equals: .primary)
                    .accessibilityIdentifier("link-retry")
            }
        } else {
            if !link.running {
                Text("On your Mac, open Apple TV and choose Pair an Apple TV.")
            } else if !link.candidates.isEmpty {
                Text("Choose your Mac’s pairing invitation to compare codes.")
            }
            Button(link.running ? "Stop searching" : "Find Macs") {
                if link.running { link.stop() } else { link.browse() }
            }
            .accessibilityIdentifier(link.running ? "link-stop" : "link-find-macs")
            .focused(contentFocus, equals: .primary)
            if link.running {
                ForEach(link.candidates.filter(\.isPairingInvitation)) { candidate in
                    Button {
                        link.select(candidate)
                    } label: {
                        Label("Pair with \(candidate.name)", systemImage: "link.badge.plus")
                    }
                    .accessibilityIdentifier("link-invite-" + candidate.name)
                }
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

#if os(tvOS)
private struct TVPairingComparison: View {
    @ObservedObject var link: HouseLink
    @FocusState private var numberFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Group {
                if let peer = link.pairingPeerName { Text("Compare with \(peer)") }
                else { Text("Compare pairing codes") }
            }.font(.title.bold()).lineLimit(2).fixedSize(horizontal: false, vertical: true)

            // Waiting and comparing share one nonactivating focus target in this sheet.
            let digits = link.comparisonCode.map { Text(verbatim: $0) }
            (digits ?? Text("Waiting for the Mac…"))
                .font(.system(size: digits == nil ? 32 : 66, weight: .bold, design: .monospaced))
                .tracking(digits == nil ? 0 : 4)
                .padding(.horizontal, 18).padding(.vertical, 10)
                .foregroundStyle(numberFocused ? TVTheme.ink : TVTheme.paper)
                .background(numberFocused ? TVTheme.green : TVTheme.card, in: RoundedRectangle(cornerRadius: 12))
                .focusable()
                .focused($numberFocused)
                .accessibilityLabel(digits == nil ? Text("Waiting for a comparison code") : Text("Comparison code"))
                .accessibilityValue((digits ?? Text(verbatim: "")).speechSpellsOutCharacters())
                .accessibilityIdentifier(digits == nil ? "link-waiting-code" : "link-comparison-code")

            if link.locallyApproved {
                Label("Confirmed here. Waiting for the other device.", systemImage: "checkmark.circle")
                    .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
            } else if digits != nil {
                Text("If all six digits match, choose Codes match on both devices.")
                    .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 16) {
                if digits != nil && !link.locallyApproved {
                    Button("Codes match") {
                        numberFocused = true
                        link.approvePairing()
                    }.accessibilityIdentifier("link-approve")
                    Button("Reject pairing", role: .destructive) { link.cancelPairing() }
                        .accessibilityIdentifier("link-reject")
                } else {
                    Button("Cancel pairing") { link.cancelPairing() }
                        .accessibilityIdentifier("link-cancel")
                }
            }
        }
        .frame(maxWidth: 960, alignment: .leading)
        .padding(60)
        .buttonStyle(TVActionStyle())
        .defaultFocus($numberFocused, true, priority: .userInitiated)
        .onExitCommand { link.cancelPairing() }
    }
}

private struct TVForgetPairing: View {
    let forget: () -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var cancelFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("Forget this pairing?").font(.title.bold())
            Text("This TV will disconnect and resume its own observations. Pair again to use Mac diagnostics.")
                .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                Button("Cancel") { dismiss() }.focused($cancelFocused)
                Button("Forget pairing", role: .destructive) { forget(); dismiss() }
                    .accessibilityIdentifier("link-confirm-forget")
            }
        }
        .frame(maxWidth: 960, alignment: .leading)
        .padding(60)
        .buttonStyle(TVActionStyle())
        .defaultFocus($cancelFocused, true, priority: .userInitiated)
    }
}
#endif
