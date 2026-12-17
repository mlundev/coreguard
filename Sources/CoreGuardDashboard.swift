import AppKit
import SwiftUI

private struct CoreGuardMark: View {
    let size: CGFloat

    var body: some View {
        Group {
            if let logo = CGAssets.coreGuardLogo {
                Image(nsImage: logo)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                Image(systemName: "shield.lefthalf.filled")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.orange)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("CoreGuard")
    }
}

private struct DashboardMetric: View {
    let title: String
    let value: String
    let symbol: String
    var detail: String? = nil
    var tint: Color = .accentColor

    var body: some View {
        GroupBox {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(tint)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(CoreGuardStrings.localized(title))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(value)
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                        .minimumScaleFactor(0.9)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail {
                        Text(detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
        }
        .accessibilityElement(children: .combine)
    }
}

struct CoreGuardDashboard: View {
    let node: NodeMonitor
    let settings: CoreGuardSettingsModel
    @State private var showActions = false
    let onRefresh: () -> Void
    let onConnect: () -> Void
    let onSettings: () -> Void
    let onConnectionSettings: () -> Void
    let onAbout: () -> Void
    let onQuit: () -> Void

    private let columns = [GridItem(.adaptive(minimum: 158), spacing: 10, alignment: .top)]

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            Divider()

            if showActions {
                actionPanel
                Divider()
            }

            if node.connected {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if !node.operationalWarnings.isEmpty { warningOverview }
                        chainOverview
                        LazyVGrid(columns: columns, spacing: 10) {
                            DashboardMetric(
                                title: "Peer connections",
                                value: peerConnectionLabel,
                                symbol: "point.3.connected.trianglepath.dotted",
                                detail: peerConnectionDetail,
                                tint: .secondary
                            )
                            DashboardMetric(
                                title: "Tor proxy peers",
                                value: torPeerCount,
                                symbol: "network.badge.shield.half.filled",
                                detail: torPeerDetail,
                                tint: peerColor
                            )
                            .help(peerSummaryHelp)
                        }
                        dashboardSection("Details", symbol: "slider.horizontal.3") {
                            VStack(spacing: 12) {
                                torOverview
                                LazyVGrid(columns: columns, spacing: 10) {
                                    DashboardMetric(
                                        title: "Network", value: networkLabel, symbol: "network",
                                        tint: networkColor)
                                    DashboardMetric(
                                        title: "Mempool", value: mempoolLabel, symbol: "tray.full",
                                        tint: mempoolColor)
                                }
                                coreDetails
                                diagnosticButton
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        historyOverview
                        notificationHistoryOverview
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        connectionOverview
                        if settings.hasDataDirectoryAccess {
                            if node.connectionIssue != nil { diagnosticButton }
                            if !node.notificationHistory.isEmpty
                                || !node.unassignedNotificationHistory.isEmpty
                            {
                                notificationHistoryOverview
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(22)
                }
            }

            if settings.hasDataDirectoryAccess {
                Divider()
                footer
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var actionPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            if settings.profiles.count > 1 && !settings.hasEdits {
                Text("Node profile")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(settings.profiles) { profile in
                    Button {
                        showActions = false
                        settings.selectProfile(profile.id)
                    } label: {
                        HStack {
                            Text(profile.name)
                            Spacer()
                            if profile.id == settings.selectedProfileID {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }

                Divider()
            }

            Button {
                showActions = false
                DispatchQueue.main.async {
                    onSettings()
                }
            } label: {
                Label("Settings…", systemImage: "gearshape")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .keyboardShortcut(",", modifiers: .command)

            Button("About CoreGuard", systemImage: "info.circle") {
                showActions = false
                onAbout()
            }

            Divider()

            Button("Quit CoreGuard", systemImage: "power") {
                showActions = false
                onQuit()
            }
            .keyboardShortcut("q", modifiers: .command)
        }
        .buttonStyle(.borderless)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.quaternary.opacity(0.35))
    }

    private var header: some View {
        HStack(spacing: 10) {
            CoreGuardMark(size: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("CoreGuard").font(.headline)
                if settings.hasDataDirectoryAccess {
                    Text(settings.activeProfile.name)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)

            Button {
                showActions.toggle()
            } label: {
                Image(systemName: showActions ? "xmark" : "gearshape")
                    .font(.body)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("CoreGuard menu")
            .fixedSize()
        }
    }

    @ViewBuilder
    private var connectionOverview: some View {
        if !settings.hasDataDirectoryAccess {
            welcomeOverview
        } else if node.lastUpdated == nil && node.connectionIssue == nil {
            VStack(alignment: .leading, spacing: 10) {
                ProgressView("Checking the connection…")
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("CoreGuard is reading Bitcoin Core status on this Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
        } else {
            connectionFailureOverview
        }
    }

    private var welcomeOverview: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Connect your Bitcoin node")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 12) {
                onboardingStep("Start Bitcoin Core", symbol: "play.circle") {
                    Text("Bitcoin Core needs to be running on this Mac.")
                }
                onboardingStep("Choose its data folder", symbol: "folder") {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("The standard location on macOS is:")
                        Text(verbatim: "~/Library/Application Support/Bitcoin")
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                        Text("In the folder picker, press ⇧⌘G to enter the path.")
                            .font(.caption)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Button("Choose data folder…", systemImage: "folder", action: onConnect)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                Label(
                    "CoreGuard checks the connection with read-only access.",
                    systemImage: "lock"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if let error = settings.folderError {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func onboardingStep<Content: View>(
        _ title: LocalizedStringKey, symbol: String, @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.body)
                .foregroundStyle(Color.accentColor)
                .frame(width: 19)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.callout.weight(.semibold))
                content()
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var connectionFailureOverview: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "bolt.horizontal.circle")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text("Connection unavailable")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            if let issue = node.connectionIssue {
                Text(CoreGuardStrings.localized(issue))
                    .font(.callout.weight(.medium))
                Text(connectionAdvice(for: issue))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if let lastSuccessfulUpdate = node.lastSuccessfulUpdate {
                Text(
                    CoreGuardStrings.format(
                        "Last seen at block %@", node.formattedBlockHeight)
                )
                .font(.caption.weight(.medium))
                Text(lastSuccessfulUpdate, style: .relative)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                if node.connectionIssue == BitcoinCoreRPC.Failure.cookieUnreadable.message {
                    Button("Choose data folder…", systemImage: "folder", action: onConnect)
                        .buttonStyle(.borderedProminent)
                    Button("Try again", action: onRefresh).disabled(node.isRefreshing)
                } else {
                    Button("Try again", systemImage: "arrow.clockwise", action: onRefresh)
                        .buttonStyle(.borderedProminent)
                        .disabled(node.isRefreshing)
                }
            }
            Button("Connection settings…", action: onConnectionSettings).buttonStyle(.link)
            if let error = settings.folderError {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func connectionAdvice(for issue: String) -> String {
        switch issue {
        case BitcoinCoreRPC.Failure.cookieUnreadable.message:
            CoreGuardStrings.localized(
                "Check that Bitcoin Core is running and you selected its data folder. Bitcoin Core GUI needs server=1 in bitcoin.conf."
            )
        case BitcoinCoreRPC.Failure.warmingUp.message:
            CoreGuardStrings.localized("CoreGuard will reconnect once Bitcoin Core is ready.")
        case BitcoinCoreRPC.Failure.authentication.message:
            CoreGuardStrings.localized(
                "Check that the data folder and RPC port belong to the same Bitcoin Core node.")
        case "Bitcoin Core is using a different network":
            CoreGuardStrings.localized(
                "Select the matching Bitcoin network in Connection settings.")
        default:
            CoreGuardStrings.localized(
                "Check that Bitcoin Core is running on the port in Connection settings. Bitcoin Core GUI needs server=1 in bitcoin.conf."
            )
        }
    }

    private var chainOverview: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Current block")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(node.formattedBlockHeight)
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
                Spacer(minLength: 0)
                Label(node.syncHealthLabel, systemImage: syncHealthSymbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(syncHealthTint)
            }

            if !node.isSynced {
                HStack(spacing: 8) {
                    ProgressView(value: clampedProgress)
                        .tint(Color.accentColor)
                        .accessibilityLabel("Blockchain synchronization")
                        .accessibilityValue(syncLabel)
                    Text(syncLabel)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }

            HStack(spacing: 10) {
                if let lastBlockTime = node.lastBlockTime {
                    Text(
                        CoreGuardStrings.format(
                            "Latest block: %@",
                            lastBlockTime.formatted(.relative(presentation: .named))))
                }
                if let headerLag = node.headerLag, headerLag > 0 {
                    Spacer(minLength: 0)
                    Text(CoreGuardStrings.format("%@ blocks behind", formattedCount(headerLag)))
                        .monospacedDigit()
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
    }

    private func dashboardSection(
        _ title: LocalizedStringKey, symbol: String, @ViewBuilder content: @escaping () -> some View
    ) -> some View {
        DisclosureGroup {
            content()
                .padding(.top, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label(title, systemImage: symbol)
                .font(.callout.weight(.medium))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }

    private var torOverview: some View {
        GroupBox {
            VStack(spacing: 0) {
                DashboardStatusRow(
                    title: "Core Onion",
                    value: onionLabel,
                    symbol: onionSymbol,
                    tint: onionColor
                )
                Divider()
                DashboardStatusRow(
                    title: "SOCKS proxy",
                    value: socksLabel,
                    symbol: socksSymbol,
                    tint: socksColor
                )
                Divider()
                DashboardStatusRow(
                    title: "Tor Control",
                    value: torControlLabel,
                    symbol: torControlSymbol,
                    tint: torControlColor
                )
                Divider()
                DashboardStatusRow(
                    title: "Tor bootstrap",
                    value: node.torBootstrapProgress.map {
                        (Double($0) / 100).formatted(.percent.precision(.fractionLength(0)))
                    } ?? CoreGuardStrings.localized("Not checked"),
                    symbol: torDiagnosticSymbol(
                        node.torBootstrapProgress.map { $0 == 100 }),
                    tint: torDiagnosticColor(
                        node.torBootstrapProgress.map { $0 == 100 })
                )
                Divider()
                DashboardStatusRow(
                    title: "Tor circuit",
                    value: torCircuitLabel,
                    symbol: torDiagnosticSymbol(node.torCircuitEstablished),
                    tint: torDiagnosticColor(node.torCircuitEstablished)
                )
            }
        } label: {
            Label("Tor & Onion", systemImage: "network.badge.shield.half.filled")
        }

    }

    private var torCircuitLabel: String {
        switch node.torCircuitEstablished {
        case true?:
            return CoreGuardStrings.localized("Ready")
        case false?:
            return CoreGuardStrings.localized("Unavailable")
        case nil:
            return CoreGuardStrings.localized("Not checked")
        }
    }

    private func torDiagnosticSymbol(_ result: Bool?) -> String {
        switch result {
        case true?: return "checkmark.circle.fill"
        case false?: return "exclamationmark.triangle.fill"
        case nil: return "questionmark.circle"
        }
    }

    private func torDiagnosticColor(_ result: Bool?) -> Color {
        switch result {
        case true?: return .green
        case false?: return .orange
        case nil: return .secondary
        }
    }

    private var diagnosticButton: some View {
        Button(
            "Copy diagnostic summary", systemImage: "doc.on.doc",
            action: copyDiagnosticReport
        )
        .buttonStyle(.borderless)
        .help(
            "Local diagnostic summary excludes file paths, peer addresses, and Tor cookie contents."
        )
        .accessibilityIdentifier("coreguard.diagnostics.copy")
    }

    private var historyOverview: some View {
        dashboardSection("Node history · 7 days", symbol: "chart.xyaxis.line") {
            CoreGuardDashboardHistory(
                samples: node.history, columns: columns, onClear: node.clearHistory)
        }
    }

    @ViewBuilder
    private var notificationHistoryOverview: some View {
        dashboardSection("Recent alerts", symbol: "bell") {
            CoreGuardDashboardAlerts(
                entries: node.notificationHistory,
                clearIdentifier: "coreguard.alert-history.clear",
                onClear: node.clearNotificationHistory
            )
        }
        if !node.unassignedNotificationHistory.isEmpty {
            dashboardSection("Earlier alerts without a node profile", symbol: "archivebox") {
                CoreGuardDashboardAlerts(
                    entries: node.unassignedNotificationHistory,
                    clearIdentifier: "coreguard.alert-history.clear-unassigned",
                    onClear: node.clearUnassignedNotificationHistory
                )
            }
        }
    }

    private func copyDiagnosticReport() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(node.diagnosticReport, forType: .string)
    }

    private var coreDetails: some View {
        DisclosureGroup {
            VStack(spacing: 0) {
                DashboardStatusRow(
                    title: "Core version",
                    value: node.coreVersion ?? "—",
                    symbol: "shippingbox",
                    tint: .secondary
                )
                Divider()
                DashboardStatusRow(
                    title: "Chain",
                    value: chainLabel,
                    symbol: "point.3.connected.trianglepath.dotted",
                    tint: .secondary
                )
                Divider()
                DashboardStatusRow(
                    title: "Block storage",
                    value: blockStorageLabel,
                    symbol: "externaldrive",
                    tint: node.pruned == true ? .orange : .secondary
                )
                Divider()
                DashboardStatusRow(
                    title: "Prune target",
                    value: formattedBytes(node.pruneTargetSizeBytes),
                    symbol: "externaldrive.badge.timemachine",
                    tint: .secondary
                )
                Divider()
                DashboardStatusRow(
                    title: "Block data on disk",
                    value: formattedBytes(node.chainSizeOnDiskBytes),
                    symbol: "internaldrive",
                    tint: .secondary
                )
            }
            .padding(.top, 6)
        } label: {
            Label("Core details", systemImage: "info.circle")
                .font(.callout.weight(.medium))
        }
        .padding(12)
        .background(
            Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 10)
        )
    }

    private var warningOverview: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(node.operationalWarnings, id: \.self) { warning in
                    Text(warning)
                        .font(.callout)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.top, 2)
        } label: {
            Label("Attention needed", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if node.isRefreshing {
                ProgressView().controlSize(.small)
            } else if node.connected {
                Image(systemName: "clock").foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            Text(footerStatus)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if node.connected {
                Button("Refresh", systemImage: "arrow.clockwise", action: onRefresh)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(node.isRefreshing)
                    .help("Refresh")
            }
        }
        .frame(minHeight: 20)
    }

    private var clampedProgress: Double {
        min(max(node.syncProgress, 0), 1)
    }

    private var footerStatus: String {
        guard settings.hasDataDirectoryAccess else { return "" }
        if node.isRefreshing { return CoreGuardStrings.localized("Updating…") }
        if !node.connected { return CoreGuardStrings.localized("Reconnecting automatically") }
        guard let lastUpdated = node.lastSuccessfulUpdate else { return "" }
        return CoreGuardStrings.format(
            "Updated %@", lastUpdated.formatted(date: .omitted, time: .standard))
    }

    private var syncLabel: String {
        guard node.connected else { return "—" }
        return clampedProgress.formatted(
            .percent.precision(.fractionLength(2)).locale(.current))
    }

    private var peerConnectionLabel: String {
        guard node.connected else { return "—" }
        return CoreGuardStrings.format(
            "%@ out · %@ in", formattedCount(node.outboundPeers), formattedCount(node.inboundPeers))
    }

    private var peerConnectionDetail: String {
        guard node.connected, let peers = node.peers else {
            return CoreGuardStrings.localized("Connection count unavailable")
        }
        return CoreGuardStrings.format("%@ connected in total", formattedCount(peers))
    }

    private var torPeerCount: String {
        guard node.connected, let summary = node.peerSummary
        else { return "—" }

        return "\(formattedCount(summary.proxyRoutedPeers)) / \(formattedCount(summary.total))"
    }

    private var torPeerDetail: String {
        guard node.connected, let summary = node.peerSummary else {
            return CoreGuardStrings.localized("Peer data unavailable")
        }

        guard let confirmed = summary.confirmedTorPeers else {
            return CoreGuardStrings.localized("Live Tor data unavailable")
        }

        return CoreGuardStrings.format(
            "%d confirmed · %d pending",
            confirmed,
            summary.peersAwaitingAttribution
        )
    }

    private var chainLabel: String {
        switch node.chain {
        case "main": CoreGuardStrings.localized("Mainnet")
        case "test": CoreGuardStrings.localized("Testnet")
        case "testnet4": "Testnet4"
        case "signet": "Signet"
        case "regtest": CoreGuardStrings.localized("Regression test")
        case .some(let chain): chain.capitalized
        case .none: CoreGuardStrings.localized("Unknown")
        }
    }

    private var blockStorageLabel: String {
        guard let pruned = node.pruned else { return CoreGuardStrings.localized("Unknown") }
        guard pruned else { return CoreGuardStrings.localized("Full node") }
        guard let pruneHeight = node.pruneHeight else {
            return CoreGuardStrings.localized("Pruned")
        }
        return CoreGuardStrings.format("Pruned through %@", formattedCount(pruneHeight))
    }

    private func formattedCount(_ count: Int?) -> String {
        guard let count else { return "—" }
        return count.formatted(.number.locale(.current))
    }

    private func formattedBytes(_ bytes: Int?) -> String {
        guard let bytes, bytes >= 0 else { return "—" }
        return Int64(bytes).formatted(.byteCount(style: .file))
    }

    private var peerSummaryHelp: String {
        guard node.connected, let summary = node.peerSummary else { return torPeerDetail }

        let routing = CoreGuardStrings.format(
            "%d of %d outbound peers use the configured Tor proxy.",
            summary.proxyRoutedPeers,
            summary.total
        )

        let verification =
            summary.confirmedTorPeers == nil
            ? node.torControlStatusLabel : torPeerDetail
        return routing + "\n" + verification
    }

    private var networkLabel: String {
        guard node.connected, let active = node.networkActive else { return "—" }
        return CoreGuardStrings.localized(active ? "Active" : "Inactive")
    }

    private var networkColor: Color {
        guard let active = node.networkActive else { return .secondary }
        return active ? .green : .orange
    }

    private var mempoolColor: Color {
        guard node.connected, node.mempoolTransactions != nil, node.mempoolSizeMB != nil else {
            return .secondary
        }
        return .green
    }

    private var peerColor: Color {
        guard node.connected, let summary = node.peerSummary,
            let activeCount = summary.peersOnActiveTorCircuits
        else { return .secondary }
        return activeCount > 0 && activeCount == summary.total ? .green : .secondary
    }

    private var syncHealthSymbol: String {
        if node.isSyncStalled || node.isSyncUnverified {
            return "exclamationmark.triangle.fill"
        }
        return node.isSynced ? "checkmark.circle.fill" : "arrow.triangle.2.circlepath"
    }

    private var syncHealthTint: Color {
        if node.isSyncStalled || node.isSyncUnverified { return .orange }
        return node.isSynced ? .green : .secondary
    }

    private var mempoolLabel: String {
        guard node.connected, let count = node.mempoolTransactions, let size = node.mempoolSizeMB
        else { return "—" }
        let locale = Locale.current
        let formattedCount = count.formatted(.number.locale(locale))
        let formattedSize = size.formatted(.number.precision(.fractionLength(1)).locale(locale))
        return "\(formattedCount) · \(formattedSize) MB"
    }

    private var onionLabel: String {
        guard let reachable = node.onionReachable else {
            return CoreGuardStrings.localized("Unknown")
        }
        return CoreGuardStrings.localized(reachable ? "Reachable" : "Unreachable")
    }

    private var onionColor: Color {
        guard let reachable = node.onionReachable else { return .secondary }
        return reachable ? .green : .orange
    }

    private var onionSymbol: String {
        guard let reachable = node.onionReachable else { return "questionmark.circle" }
        return reachable ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
    }

    private var socksLabel: String {
        guard node.connected, let proxy = node.onionProxy else {
            return CoreGuardStrings.localized("Not checked")
        }
        guard !proxy.isEmpty else { return CoreGuardStrings.localized("Not configured") }
        guard let ready = node.socksProxyReady else {
            return CoreGuardStrings.format("Unsupported host (%@)", proxy)
        }
        return CoreGuardStrings.format(
            "%@ · %@", CoreGuardStrings.localized(ready ? "Ready" : "Unavailable"), proxy)
    }

    private var socksColor: Color {
        guard let ready = node.socksProxyReady else { return .secondary }
        return ready ? .green : .orange
    }

    private var socksSymbol: String {
        guard let ready = node.socksProxyReady else { return "questionmark.circle" }
        return ready ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
    }

    private var torControlLabel: String {
        node.torControlStatusLabel
    }

    private var torControlColor: Color {
        switch node.torControlStatus {
        case .available: .green
        case .authenticated: .secondary
        case .listenerDataUnavailable: .orange
        case .notConfigured: .secondary
        case .unsupportedProxy, .controlPortUnavailable, .authenticationFailed,
            .cookieNotSelected, .cookieUnreadable, .invalidCookieFormat,
            .socksListenerMismatch, .streamDataUnavailable:
            .orange
        }
    }

    private var torControlSymbol: String {
        switch node.torControlStatus {
        case .available: "checkmark.circle.fill"
        case .authenticated: "questionmark.circle"
        case .listenerDataUnavailable: "exclamationmark.circle.fill"
        case .notConfigured: "questionmark.circle"
        case .unsupportedProxy, .controlPortUnavailable, .authenticationFailed,
            .cookieNotSelected, .cookieUnreadable, .invalidCookieFormat,
            .socksListenerMismatch, .streamDataUnavailable:
            "exclamationmark.circle.fill"
        }
    }
}

private struct DashboardStatusRow: View {
    let title: String
    let value: String
    let symbol: String
    let tint: Color

    var body: some View {
        HStack(spacing: 8) {
            Text(CoreGuardStrings.localized(title))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 94, idealWidth: 110, maxWidth: 120, alignment: .leading)

            Image(systemName: symbol)
                .font(.caption)
                .foregroundStyle(tint)

            Text(value)
                .font(.callout)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}
