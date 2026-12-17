import CoreFoundation
import Foundation

struct CoreGuardSnapshot: Sendable {
    let connected: Bool
    let connectionIssue: String?
    let warnings: [String]
    let blockHeight: Int?
    let headers: Int?
    let initialBlockDownload: Bool?
    let syncProgress: Double?
    let lastBlockTime: Date?
    let peers: Int?
    let inboundPeers: Int?
    let outboundPeers: Int?
    let networkActive: Bool?
    let chain: String?
    let coreVersion: String?
    let pruned: Bool?
    let pruneHeight: Int?
    let pruneTargetSizeBytes: Int?
    let chainSizeOnDiskBytes: Int?
    let onionReachable: Bool?
    let onionProxy: String?
    let socksProxyReady: Bool?
    let torControlStatus: CoreGuardTorControlStatus
    let torBootstrapProgress: Int?
    let torCircuitEstablished: Bool?
    let peerSummary: CoreGuardPeerSummary?
    let mempoolTransactions: Int?
    let mempoolSizeMB: Double?
    let networkBytesReceived: Int?
    let networkBytesSent: Int?
}

struct CoreGuardDataCollector: Sendable {
    let rpc: BitcoinCoreRPC
    let expectedNetwork: BitcoinCoreNetwork?
    private let torPeerInspector: CoreGuardTorPeerInspector
    private let torStreamEventMonitor: any CoreGuardTorStreamEventMonitoring

    init(
        rpc: BitcoinCoreRPC,
        expectedNetwork: BitcoinCoreNetwork? = nil,
        torControlSettings: CoreGuardTorControlSettings = .defaults(),
        torStreamEventMonitor: (any CoreGuardTorStreamEventMonitoring)? = nil
    ) {
        self.rpc = rpc
        self.expectedNetwork = expectedNetwork
        torPeerInspector = CoreGuardTorPeerInspector(settings: torControlSettings)
        self.torStreamEventMonitor =
            torStreamEventMonitor
            ?? CoreGuardTorStreamEventMonitor(settings: torControlSettings)
    }

    @concurrent
    func collect(forceTorCheck: Bool = false) async -> CoreGuardSnapshot {
        guard !Task.isCancelled else {
            return disconnectedSnapshot(issue: "RPC unavailable")
        }

        guard let credentials = try? rpc.credentials() else {
            torStreamEventMonitor.start(for: nil)
            return disconnectedSnapshot(
                issue: BitcoinCoreRPC.Failure.cookieUnreadable.message,
                inspectTor: forceTorCheck)
        }
        async let chainResponse = rpc.call(.blockchain, credentials: credentials)
        async let networkResponse = rpc.call(.network, credentials: credentials)
        async let mempoolResponse = rpc.call(.mempool, credentials: credentials)
        async let peerResponse = rpc.call(.peers, credentials: credentials)
        async let totalsResponse = rpc.call(.totals, credentials: credentials)
        let chainData = await chainResponse
        guard !Task.isCancelled else {
            return disconnectedSnapshot(issue: "RPC unavailable")
        }

        let chainJSON: Data
        switch chainData {
        case .success(let data):
            chainJSON = data
        case .failure(let failure):
            torStreamEventMonitor.start(for: nil)
            return disconnectedSnapshot(
                issue: failure.message, inspectTor: forceTorCheck)
        }
        guard let chain = jsonDictionary(from: chainJSON),
            let blockHeight = nonnegativeInteger(chain["blocks"]),
            let syncProgress = synchronizationProgress(chain["verificationprogress"])
        else {
            torStreamEventMonitor.start(for: nil)
            return disconnectedSnapshot(
                issue: "Invalid Core response", inspectTor: forceTorCheck)
        }

        let nodeChain = chain["chain"] as? String
        if let expectedNetwork {
            guard let nodeChain, !nodeChain.isEmpty else {
                torStreamEventMonitor.start(for: nil)
                return disconnectedSnapshot(
                    issue: "Invalid Core response", inspectTor: forceTorCheck)
            }
            guard expectedNetwork.matches(chain: nodeChain) else {
                torStreamEventMonitor.start(for: nil)
                return disconnectedSnapshot(
                    issue: "Bitcoin Core is using a different network", inspectTor: forceTorCheck)
            }
        }

        let network = jsonDictionary(from: try? await networkResponse.get())
        guard !Task.isCancelled else { return disconnectedSnapshot(issue: "RPC unavailable") }
        let networkEntries = network?["networks"] as? [[String: Any]] ?? []
        let onion = networkEntries.first {
            ($0["name"] as? String)?.lowercased() == "onion"
        }
        let onionProxy = onion?["proxy"] as? String
        torStreamEventMonitor.start(for: onionProxy)
        let socksProxyReady = CoreGuardProxyProbe.socks5NoAuthenticationAvailable(for: onionProxy)
        let (mempoolData, peerData, totalsData) = await (
            mempoolResponse, peerResponse, totalsResponse
        )

        let coreVersion = (network?["subversion"] as? String)?
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let warnings = Array(
            Set(stringValues(chain["warnings"]) + stringValues(network?["warnings"]))
        ).sorted()
        var proxyByNetwork: [String: String] = [:]
        for entry in networkEntries {
            guard let name = entry["name"] as? String,
                let proxy = entry["proxy"] as? String,
                !proxy.isEmpty
            else { continue }
            proxyByNetwork[name] = proxy
        }
        guard !Task.isCancelled else { return disconnectedSnapshot(issue: "RPC unavailable") }
        let torInspection = torPeerInspector.inspect(
            for: onionProxy,
            sourceAddressesByStreamID: torStreamEventMonitor.sourcesSnapshot(),
            allowMissingProxy: forceTorCheck && (onionProxy?.isEmpty != false)
        )
        let peerSummary = CoreGuardPeerSummary.make(
            peers: jsonArray(from: try? peerData.get()),
            torStreams: torInspection.streams,
            proxyByNetwork: proxyByNetwork,
            torProxy: onionProxy
        )
        let mempool = jsonDictionary(from: try? mempoolData.get())
        let totals = jsonDictionary(from: try? totalsData.get())

        return CoreGuardSnapshot(
            connected: true,
            connectionIssue: nil,
            warnings: warnings,
            blockHeight: blockHeight,
            headers: nonnegativeInteger(chain["headers"]),
            initialBlockDownload: jsonBoolean(chain["initialblockdownload"]),
            syncProgress: syncProgress,
            lastBlockTime: epochDate(chain["time"]),
            peers: nonnegativeInteger(network?["connections"]),
            inboundPeers: nonnegativeInteger(network?["connections_in"]),
            outboundPeers: nonnegativeInteger(network?["connections_out"]),
            networkActive: jsonBoolean(network?["networkactive"]),
            chain: nodeChain,
            coreVersion: coreVersion,
            pruned: jsonBoolean(chain["pruned"]),
            pruneHeight: nonnegativeInteger(chain["pruneheight"]),
            pruneTargetSizeBytes: nonnegativeInteger(chain["prune_target_size"]),
            chainSizeOnDiskBytes: nonnegativeInteger(chain["size_on_disk"]),
            onionReachable: jsonBoolean(onion?["reachable"]),
            onionProxy: onionProxy,
            socksProxyReady: socksProxyReady,
            torControlStatus: torInspection.status,
            torBootstrapProgress: torInspection.bootstrapProgress,
            torCircuitEstablished: torInspection.circuitEstablished,
            peerSummary: peerSummary,
            mempoolTransactions: nonnegativeInteger(mempool?["size"]),
            mempoolSizeMB: mempoolSizeInMegabytes(mempool?["bytes"]),
            networkBytesReceived: nonnegativeInteger(totals?["totalbytesrecv"]),
            networkBytesSent: nonnegativeInteger(totals?["totalbytessent"])
        )
    }

    func stopMonitoring() {
        torStreamEventMonitor.stop()
    }

    private func disconnectedSnapshot(
        issue: String, inspectTor: Bool = false
    ) -> CoreGuardSnapshot {
        let torInspection =
            inspectTor && !Task.isCancelled
            ? torPeerInspector.inspectControl()
            : CoreGuardTorInspection(status: .notConfigured, streams: nil)

        return CoreGuardSnapshot(
            connected: false,
            connectionIssue: issue,
            warnings: [],
            blockHeight: nil,
            headers: nil,
            initialBlockDownload: nil,
            syncProgress: nil,
            lastBlockTime: nil,
            peers: nil,
            inboundPeers: nil,
            outboundPeers: nil,
            networkActive: nil,
            chain: nil,
            coreVersion: nil,
            pruned: nil,
            pruneHeight: nil,
            pruneTargetSizeBytes: nil,
            chainSizeOnDiskBytes: nil,
            onionReachable: nil,
            onionProxy: nil,
            socksProxyReady: nil,
            torControlStatus: torInspection.status,
            torBootstrapProgress: torInspection.bootstrapProgress,
            torCircuitEstablished: torInspection.circuitEstablished,
            peerSummary: nil,
            mempoolTransactions: nil,
            mempoolSizeMB: nil,
            networkBytesReceived: nil,
            networkBytesSent: nil
        )
    }

    private func jsonDictionary(from data: Data?) -> [String: Any]? {
        guard let data,
            let object = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        return object as? [String: Any]
    }

    private func jsonArray(from data: Data?) -> [[String: Any]]? {
        guard let data,
            let object = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        return object as? [[String: Any]]
    }

    // Foundation bridges JSON booleans and numeric 0/1 to each other's Swift types.
    private func jsonBoolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID()
        else { return nil }
        return number.boolValue
    }

    private func jsonNumber(_ value: Any?) -> NSNumber? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID()
        else { return nil }
        return number
    }

    private func nonnegativeInteger(_ value: Any?) -> Int? {
        guard let value = jsonNumber(value) as? Int, value >= 0 else { return nil }
        return value
    }

    private func synchronizationProgress(_ value: Any?) -> Double? {
        guard let progress = jsonNumber(value)?.doubleValue,
            progress.isFinite,
            (0...1).contains(progress)
        else { return nil }
        return progress
    }

    private func stringValues(_ value: Any?) -> [String] {
        if let values = value as? [String] {
            return values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        if let value = value as? String {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? [] : [trimmed]
        }
        return []
    }

    private func mempoolSizeInMegabytes(_ value: Any?) -> Double? {
        guard let bytes = jsonNumber(value)?.doubleValue,
            bytes.isFinite,
            bytes >= 0
        else { return nil }
        return bytes / 1_000_000
    }

    private func epochDate(_ value: Any?) -> Date? {
        guard let timestamp = jsonNumber(value)?.doubleValue, timestamp.isFinite, timestamp > 0
        else {
            return nil
        }
        return Date(timeIntervalSince1970: timestamp)
    }
}
