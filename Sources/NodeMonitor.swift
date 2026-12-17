import Foundation
import Observation

@MainActor
@Observable
final class NodeMonitor {
    enum NotificationTestStatus: String {
        case sending = "Sending test notification…"
        case accepted = "macOS accepted the test notification."
        case denied = "Allow CoreGuard in System Settings → Notifications."
        case failed = "macOS could not schedule the test notification."
    }

    private(set) var notificationTestStatus: NotificationTestStatus?
    var connected = false
    var warnings: [String] = []
    var blockHeight = 0
    var headers: Int?
    private(set) var initialBlockDownload: Bool?
    var syncProgress = 0.0
    var lastBlockTime: Date?
    var isSyncStalled = false
    var peers: Int?
    var inboundPeers: Int?
    var outboundPeers: Int?
    var networkActive: Bool?
    var chain: String?
    var coreVersion: String?
    var pruned: Bool?
    var pruneHeight: Int?
    var pruneTargetSizeBytes: Int?
    var chainSizeOnDiskBytes: Int?
    var onionReachable: Bool?
    var onionProxy: String?
    var socksProxyReady: Bool?
    var torControlStatus: CoreGuardTorControlStatus = .notConfigured
    private(set) var torBootstrapProgress: Int?
    private(set) var torCircuitEstablished: Bool?
    var peerSummary: CoreGuardPeerSummary?
    var mempoolTransactions: Int?
    var mempoolSizeMB: Double?
    var networkBytesReceived: Int?
    var networkBytesSent: Int?
    private(set) var history: [CoreGuardHistorySample]
    private(set) var notificationHistory: [CoreGuardNotificationHistoryEntry]
    private(set) var unassignedNotificationHistory: [CoreGuardNotificationHistoryEntry]
    var connectionIssue: String?
    private(set) var isRefreshing = false
    private(set) var isTestingTor = false
    private(set) var lastTorTest: CoreGuardSnapshot?
    private(set) var lastTorTestDate: Date?

    var canTestTor: Bool { collector != nil }
    private(set) var lastUpdated: Date?
    private(set) var lastSuccessfulUpdate: Date?
    private(set) var retryDelaySeconds: Int?
    @ObservationIgnored var onSnapshot: (() -> Void)?

    var formattedBlockHeight: String {
        connected || blockHeight > 0
            ? blockHeight.formatted(.number.locale(.current))
            : "—"
    }

    func menuBarValue(for display: CoreGuardMenuBarDisplay) -> String {
        display.value(
            connected: connected, blockHeight: blockHeight, syncProgress: syncProgress,
            isSynced: isSynced,
            peers: peers,
            torPeers: peerSummary?.confirmedTorPeers,
            proxyPeers: peerSummary?.proxyRoutedPeers,
            outboundPeers: peerSummary?.total,
            mempoolTransactions: mempoolTransactions
        )
    }

    var headerLag: Int? {
        guard let headers else { return nil }
        return max(0, headers - blockHeight)
    }

    var isSynced: Bool {
        connected && headerLag != nil && headerLag == 0
            && (initialBlockDownload.map { !$0 } ?? (syncProgress >= 0.9999))
    }

    var isSyncUnverified: Bool {
        Self.syncRequiresVerification(
            isSynced: isSynced, peers: peers, networkActive: networkActive)
    }

    static func syncRequiresVerification(
        isSynced: Bool, peers: Int?, networkActive: Bool?
    ) -> Bool {
        isSynced && (networkActive == false || (peers.map { $0 <= 0 } ?? true))
    }

    var syncHealthLabel: String {
        guard connected else { return CoreGuardStrings.localized("Waiting for node") }
        if isSyncStalled { return CoreGuardStrings.localized("Sync appears stalled") }
        if isSyncUnverified {
            return CoreGuardStrings.localized("Sync unverified")
        }
        return isSynced
            ? CoreGuardStrings.localized("Synced")
            : CoreGuardStrings.localized("Syncing")
    }

    var torPeerSharePercent: Int? {
        guard let torPeers = peerSummary?.peersOnActiveTorCircuits,
            let outboundPeers, outboundPeers > 0
        else { return nil }
        return min(100, torPeers * 100 / outboundPeers)
    }

    var torControlStatusLabel: String {
        CoreGuardStrings.localized(torControlStatus.localizationKey)
    }

    var diagnosticReport: String {
        let timestamp = lastUpdated?.formatted(date: .abbreviated, time: .shortened) ?? "—"
        let lines = [
            "CoreGuard diagnostic summary",
            "macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Bitcoin Core: \(connected ? "connected" : (connectionIssue ?? "unavailable"))",
            "Chain: \(chain ?? "unknown") · block \(blockHeight) · sync \(syncProgress.formatted(.percent.precision(.fractionLength(1))))",
            "Headers behind: \(headerLag.map(String.init) ?? "unknown") · sync stalled: \(isSyncStalled ? "yes" : "no")",
            "Peers: \(peers.map(String.init) ?? "unknown") · outbound Tor peers: \(peerSummary?.peersOnActiveTorCircuits.map(String.init) ?? "unknown")",
            "Network active: \(networkActive.map(String.init(describing:)) ?? "unknown")",
            "Tor control: \(String(describing: torControlStatus))",
            "Tor bootstrap: \(torBootstrapProgress.map(String.init) ?? "unknown")",
            "Tor circuit established: \(torCircuitEstablished.map(String.init(describing:)) ?? "unknown")",
            "Updated: \(timestamp)",
        ]
        return lines.joined(separator: "\n")
    }

    var connectionStatusLabel: String {
        if connected {
            return CoreGuardStrings.localized(operationalWarnings.isEmpty ? "ONLINE" : "WARNINGS")
        }
        if isRefreshing && lastUpdated == nil { return CoreGuardStrings.localized("Connecting…") }
        return CoreGuardStrings.localized("Disconnected")
    }

    var connectionStatusHelp: String {
        guard connected else {
            return CoreGuardStrings.localized(connectionIssue ?? "Bitcoin Core is unavailable")
        }
        return operationalWarnings.isEmpty
            ? CoreGuardStrings.localized("Bitcoin Core is connected")
            : operationalWarnings.joined(separator: "\n")
    }

    var operationalWarnings: [String] {
        var messages = warnings
        if isSyncStalled {
            messages.append(
                CoreGuardStrings.localized("Bitcoin Core synchronization appears stalled"))
        }
        if peers == 0 {
            messages.append(CoreGuardStrings.localized("No Bitcoin peers are connected"))
        }
        if networkActive == false {
            messages.append(CoreGuardStrings.localized("Bitcoin Core networking is inactive"))
        }
        if onionReachable == false {
            messages.append(CoreGuardStrings.localized("Bitcoin Core reports Onion unreachable"))
        }
        return Array(Set(messages)).sorted()
    }

    private var collector: CoreGuardDataCollector?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    private let makeRPC: (CoreGuardConfiguration) -> BitcoinCoreRPC
    private let notificationSender: CoreGuardNotificationSender
    @ObservationIgnored private var pollingTask: Task<Void, Never>?
    @ObservationIgnored private var manualRefreshQueued = false
    @ObservationIgnored private var forcedRefreshQueued = false
    @ObservationIgnored private var consecutiveFailures = 0
    @ObservationIgnored private var nextRetryDate: Date?
    private let defaults: UserDefaults
    @ObservationIgnored private var notificationHistoryStore: CoreGuardNotificationHistoryStore
    @ObservationIgnored private var unassignedNotificationHistoryStore:
        CoreGuardNotificationHistoryStore
    @ObservationIgnored private var alertTracker = CoreGuardAlertTracker()
    @ObservationIgnored private var historyStore: CoreGuardHistoryStore
    @ObservationIgnored private var lastSyncProgressAt: Date?
    @ObservationIgnored private var alertDelivery = CoreGuardAlertDelivery()

    init(
        notificationSender: CoreGuardNotificationSender? = nil,
        defaults: UserDefaults = .standard,
        makeRPC: @escaping (CoreGuardConfiguration) -> BitcoinCoreRPC = { $0.bitcoinRPC }
    ) {
        self.notificationSender = notificationSender ?? CoreGuardNotificationSender()
        self.makeRPC = makeRPC
        self.defaults = defaults
        let profileID = CoreGuardNodeProfileStore.load(from: defaults).selectedID
        historyStore = CoreGuardHistoryStore(profileID: profileID, defaults: defaults)
        history = historyStore.samples
        notificationHistoryStore = CoreGuardNotificationHistoryStore(
            profileID: profileID, defaults: defaults)
        notificationHistory = notificationHistoryStore.entries
        unassignedNotificationHistoryStore = .unassigned(defaults: defaults)
        unassignedNotificationHistory = unassignedNotificationHistoryStore.entries
    }

    isolated deinit {
        pollingTask?.cancel()
        refreshTask?.cancel()
        collector?.stopMonitoring()
    }

    func startMonitoring() {
        guard pollingTask == nil else { return }
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(5), tolerance: .seconds(1))
                } catch { return }
                guard !Task.isCancelled, let self else { return }
                self.refresh(bypassBackoff: false)
            }
        }
        refresh()
    }

    func stopMonitoring() {
        pollingTask?.cancel()
        pollingTask = nil
        cancelRefresh()
    }

    private func cancelRefresh() {
        generation += 1
        refreshTask?.cancel()
        refreshTask = nil
        collector?.stopMonitoring()
        isRefreshing = false
        isTestingTor = false
        lastTorTest = nil
        lastTorTestDate = nil
        manualRefreshQueued = false
        forcedRefreshQueued = false
    }

    func refresh(forceTorCheck: Bool = false, bypassBackoff: Bool = true) {
        guard let collector else { return }
        if !bypassBackoff, let nextRetryDate, Date.now < nextRetryDate { return }
        if forceTorCheck {
            isTestingTor = true
            lastTorTest = nil
            lastTorTestDate = nil
        }
        guard refreshTask == nil else {
            manualRefreshQueued = manualRefreshQueued || bypassBackoff || forceTorCheck
            forcedRefreshQueued = forcedRefreshQueued || forceTorCheck
            return
        }
        isRefreshing = true
        let generation = self.generation
        refreshTask = Task(priority: .utility) { [weak self] in
            let snapshot = await collector.collect(forceTorCheck: forceTorCheck)
            guard !Task.isCancelled else { return }
            self?.apply(
                snapshot, generation: generation, completedTorTest: forceTorCheck)
        }
    }

    func configure(_ configuration: CoreGuardConfiguration?, profileID: UUID) {
        cancelRefresh()
        collector = configuration.map {
            CoreGuardDataCollector(
                rpc: makeRPC($0),
                expectedNetwork: $0.network,
                torControlSettings: CoreGuardTorControlSettings(
                    host: "127.0.0.1", port: $0.torControlPort, cookieFilePath: $0.torCookiePath
                )
            )
        }
        historyStore = CoreGuardHistoryStore(profileID: profileID, defaults: defaults)
        history = historyStore.samples
        notificationHistoryStore = CoreGuardNotificationHistoryStore(
            profileID: profileID, defaults: defaults)
        notificationHistory = notificationHistoryStore.entries
        alertTracker = CoreGuardAlertTracker()
        alertDelivery = CoreGuardAlertDelivery()
        consecutiveFailures = 0
        nextRetryDate = nil
        retryDelaySeconds = nil
        connected = false
        blockHeight = 0
        syncProgress = 0
        warnings = []
        connectionIssue = nil
        lastUpdated = nil
        lastSuccessfulUpdate = nil
        clearConnectionDetails()
        refresh()
        onSnapshot?()
    }

    private func apply(
        _ snapshot: CoreGuardSnapshot, generation: Int, completedTorTest: Bool
    ) {
        guard self.generation == generation else { return }
        refreshTask = nil
        isRefreshing = false
        if completedTorTest {
            lastTorTest = snapshot
            lastTorTestDate = .now
        }
        isTestingTor = forcedRefreshQueued
        lastUpdated = .now
        if snapshot.connected {
            lastSuccessfulUpdate = lastUpdated
            consecutiveFailures = 0
            nextRetryDate = nil
            retryDelaySeconds = nil
        } else {
            consecutiveFailures += 1
            let delay = CoreGuardRetryPolicy.delaySeconds(
                afterConsecutiveFailures: consecutiveFailures)
            retryDelaySeconds = delay
            nextRetryDate = .now.addingTimeInterval(TimeInterval(delay))
        }
        connected = snapshot.connected
        connectionIssue = snapshot.connectionIssue
        warnings = snapshot.warnings
        if snapshot.connected {
            let progressed =
                snapshot.blockHeight.map { $0 > blockHeight } == true
                || snapshot.headers.map { $0 > (headers ?? 0) } == true
                || snapshot.syncProgress.map { $0 > syncProgress + 0.00001 } == true
            if progressed || lastSyncProgressAt == nil { lastSyncProgressAt = .now }
            if let height = snapshot.blockHeight { blockHeight = height }
            headers = snapshot.headers
            initialBlockDownload = snapshot.initialBlockDownload
            if let progress = snapshot.syncProgress { syncProgress = progress }
            lastBlockTime = snapshot.lastBlockTime
            networkBytesReceived = snapshot.networkBytesReceived
            networkBytesSent = snapshot.networkBytesSent
            peers = snapshot.peers
            inboundPeers = snapshot.inboundPeers
            outboundPeers = snapshot.outboundPeers
            networkActive = snapshot.networkActive
            chain = snapshot.chain
            coreVersion = snapshot.coreVersion
            pruned = snapshot.pruned
            pruneHeight = snapshot.pruneHeight
            pruneTargetSizeBytes = snapshot.pruneTargetSizeBytes
            chainSizeOnDiskBytes = snapshot.chainSizeOnDiskBytes
            onionReachable = snapshot.onionReachable
            onionProxy = snapshot.onionProxy
            socksProxyReady = snapshot.socksProxyReady
            torControlStatus = snapshot.torControlStatus
            torBootstrapProgress = snapshot.torBootstrapProgress
            torCircuitEstablished = snapshot.torCircuitEstablished
            peerSummary = snapshot.peerSummary
            mempoolTransactions = snapshot.mempoolTransactions
            mempoolSizeMB = snapshot.mempoolSizeMB
            let preferences = CoreGuardNotificationPreferences.load(from: defaults)
            isSyncStalled =
                !isSynced
                && Date.now.timeIntervalSince(lastSyncProgressAt ?? .now)
                    >= TimeInterval(preferences.syncStallMinutes * 60)
        } else {
            clearConnectionDetails()
        }
        if connected { recordHistorySample() }
        updateAlerts()
        onSnapshot?()

        if manualRefreshQueued {
            let forceTorCheck = forcedRefreshQueued
            manualRefreshQueued = false
            forcedRefreshQueued = false
            refresh(forceTorCheck: forceTorCheck)
        }
    }

    private func clearConnectionDetails() {
        headers = nil
        lastBlockTime = nil
        isSyncStalled = false
        lastSyncProgressAt = nil
        peers = nil
        inboundPeers = nil
        outboundPeers = nil
        networkActive = nil
        chain = nil
        coreVersion = nil
        pruned = nil
        pruneHeight = nil
        pruneTargetSizeBytes = nil
        chainSizeOnDiskBytes = nil
        onionReachable = nil
        onionProxy = nil
        socksProxyReady = nil
        torControlStatus = .notConfigured
        torBootstrapProgress = nil
        torCircuitEstablished = nil
        peerSummary = nil
        mempoolTransactions = nil
        mempoolSizeMB = nil
        networkBytesReceived = nil
        networkBytesSent = nil

        initialBlockDownload = nil
    }

    private func updateAlerts() {
        let now = Date.now
        let preferences = CoreGuardNotificationPreferences.load(from: defaults)
        let alerts = alertTracker.newlyActiveAlerts(
            connected: connected,
            peers: peers,
            networkActive: networkActive,
            onionReachable: onionReachable,
            warnings: warnings,
            syncStalled: isSyncStalled,
            minimumPeers: preferences.peerWarningsEnabled ? preferences.peerWarningThreshold : 0,
            minimumTorPercent: preferences.minimumTorPercent,
            torPeers: peerSummary?.peersOnActiveTorCircuits,
            outboundPeers: outboundPeers
        )
        if !alerts.isEmpty {
            let messages = alerts.map { $0.message(connectionIssue: connectionIssue) }.sorted()
            notificationHistoryStore.append(messages, date: now)
            notificationHistory = notificationHistoryStore.entries
        }

        let ready = alertDelivery.readyToSend(
            newlyActive: alerts, active: alertTracker.activeAlerts,
            preferences: preferences, at: now
        )
        for message in ready.map({ $0.message() }).sorted() {
            notificationSender.send(message)
        }
        if let deadline = alertDelivery.outageDeadline, deadline > now,
            let nextRetryDate, nextRetryDate > deadline
        {
            self.nextRetryDate = deadline
            retryDelaySeconds = Int(ceil(deadline.timeIntervalSince(now)))
        }
    }

    private func recordHistorySample() {
        let sample = CoreGuardHistorySample(
            date: .now,
            height: blockHeight,
            syncProgress: syncProgress,
            peers: peers,
            torPeers: peerSummary?.confirmedTorPeers,
            bytesReceived: networkBytesReceived,
            bytesSent: networkBytesSent
        )
        if historyStore.record(sample) { history = historyStore.samples }
    }

    func sendTestNotification() {
        guard notificationTestStatus != .sending else { return }
        notificationTestStatus = .sending
        notificationSender.send(CoreGuardStrings.localized("This is a test from CoreGuard.")) {
            [weak self] result in
            self?.notificationTestStatus =
                switch result {
                case .accepted: .accepted
                case .denied: .denied
                case .failed: .failed
                }
        }
    }

    func clearNotificationHistory() {
        notificationHistoryStore.clear()
        notificationHistory = notificationHistoryStore.entries
    }

    func clearUnassignedNotificationHistory() {
        unassignedNotificationHistoryStore.clear()
        unassignedNotificationHistory = unassignedNotificationHistoryStore.entries
    }

    func clearHistory() {
        historyStore.clear()
        history = []
    }
}
