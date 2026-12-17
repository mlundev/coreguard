import Foundation

enum CoreGuardStrings {
    static func localized(_ english: String) -> String {
        Bundle.main.localizedString(forKey: english, value: english, table: nil)
    }

    static func format(_ english: String, _ arguments: CVarArg...) -> String {
        String(format: localized(english), locale: Locale.current, arguments: arguments)
    }

}

struct CoreGuardNotificationPreferences {
    static let enabledKey = "notificationsEnabled"
    static let nodeKey = "notifyNodeUnavailable"
    static let warningKey = "notifyWarnings"
    static let peersKey = "notifyNoPeers"
    static let onionKey = "notifyOnionUnreachable"
    static let syncStalledKey = "notifySyncStalled"
    static let lowPeerCountKey = "notifyLowPeerCount"
    static let minimumPeersKey = "notificationMinimumPeers"
    static let minimumTorPercentKey = "notificationMinimumTorPercent"
    static let syncStallMinutesKey = "notificationSyncStallMinutes"
    static let quietHoursEnabledKey = "notificationQuietHoursEnabled"
    static let quietStartHourKey = "notificationQuietStartHour"
    static let quietEndHourKey = "notificationQuietEndHour"

    var enabled = true
    var nodeUnavailable = true
    var warnings = true
    var noPeers = false
    var onionUnreachable = false
    var syncStalled = true
    var lowPeerCount = false
    var minimumPeers = 3
    var minimumTorPercent = 50
    var syncStallMinutes = 90
    var quietHoursEnabled = false
    var quietStartHour = 22
    var quietEndHour = 8

    // Keep the saved keys so existing peer preferences carry forward.
    var peerWarningsEnabled: Bool {
        get { noPeers || lowPeerCount }
        set {
            guard newValue != peerWarningsEnabled else { return }
            if !newValue {
                minimumPeers = peerWarningThreshold
            }
            noPeers = newValue
            lowPeerCount = newValue && minimumPeers > 1
        }
    }

    var peerWarningThreshold: Int {
        get { lowPeerCount || !noPeers ? minimumPeers : 1 }
        set {
            let wasEnabled = peerWarningsEnabled
            minimumPeers = min(50, max(1, newValue))
            if wasEnabled {
                noPeers = true
                lowPeerCount = minimumPeers > 1
            }
        }
    }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        func value(_ key: String, fallback: Bool = true) -> Bool {
            defaults.object(forKey: key) as? Bool ?? fallback
        }
        return Self(
            enabled: value(enabledKey), nodeUnavailable: value(nodeKey),
            warnings: value(warningKey),
            noPeers: value(peersKey, fallback: false),
            onionUnreachable: value(onionKey, fallback: false),
            syncStalled: value(syncStalledKey),
            lowPeerCount: value(lowPeerCountKey, fallback: false),
            minimumPeers: min(50, max(1, defaults.object(forKey: minimumPeersKey) as? Int ?? 3)),
            minimumTorPercent: min(
                100, max(10, defaults.object(forKey: minimumTorPercentKey) as? Int ?? 50)),
            syncStallMinutes: min(
                360, max(15, defaults.object(forKey: syncStallMinutesKey) as? Int ?? 90)),
            quietHoursEnabled: defaults.object(forKey: quietHoursEnabledKey) as? Bool ?? false,
            quietStartHour: min(
                23, max(0, defaults.object(forKey: quietStartHourKey) as? Int ?? 22)),
            quietEndHour: min(23, max(0, defaults.object(forKey: quietEndHourKey) as? Int ?? 8))
        )
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: Self.enabledKey)
        defaults.set(nodeUnavailable, forKey: Self.nodeKey)
        defaults.set(warnings, forKey: Self.warningKey)
        defaults.set(noPeers, forKey: Self.peersKey)
        defaults.set(onionUnreachable, forKey: Self.onionKey)
        defaults.set(syncStalled, forKey: Self.syncStalledKey)
        defaults.set(lowPeerCount, forKey: Self.lowPeerCountKey)
        defaults.set(minimumPeers, forKey: Self.minimumPeersKey)
        defaults.set(minimumTorPercent, forKey: Self.minimumTorPercentKey)
        defaults.set(syncStallMinutes, forKey: Self.syncStallMinutesKey)
        defaults.set(quietHoursEnabled, forKey: Self.quietHoursEnabledKey)
        defaults.set(quietStartHour, forKey: Self.quietStartHourKey)
        defaults.set(quietEndHour, forKey: Self.quietEndHourKey)
    }

    func isQuiet(at date: Date = .now, calendar: Calendar = .current) -> Bool {
        guard quietHoursEnabled else { return false }
        let hour = calendar.component(.hour, from: date)
        if quietStartHour == quietEndHour { return false }
        if quietStartHour < quietEndHour {
            return (quietStartHour..<quietEndHour).contains(hour)
        }
        return hour >= quietStartHour || hour < quietEndHour
    }
}

enum BitcoinCoreNetwork: String, Codable, CaseIterable, Identifiable, Sendable {
    case mainnet, testnet3, testnet4, signet, regtest

    var id: Self { self }

    var title: String {
        switch self {
        case .mainnet: "Mainnet"
        case .testnet3: "Testnet3"
        case .testnet4: "Testnet4"
        case .signet: "Signet"
        case .regtest: "Regtest"
        }
    }

    var port: Int {
        switch self {
        case .mainnet: 8332
        case .testnet3: 18332
        case .testnet4: 48332
        case .signet: 38332
        case .regtest: 18443
        }
    }

    func cookieURL(in directory: URL) -> URL {
        let folder =
            self == .mainnet
            ? directory : directory.appending(path: rawValue, directoryHint: .isDirectory)
        return folder.appending(path: ".cookie", directoryHint: .notDirectory)
    }

    func matches(chain: String) -> Bool {
        switch self {
        case .mainnet: chain == "main"
        case .testnet3: chain == "test"
        default: chain == rawValue
        }
    }
}

struct CoreGuardConfiguration: Sendable {
    let dataDirectory: String
    let torControlPort: Int
    let torCookiePath: String
    var network: BitcoinCoreNetwork = .mainnet
    var rpcPort: Int?

    var bitcoinRPC: BitcoinCoreRPC {
        BitcoinCoreRPC(
            cookieURL: network.cookieURL(
                in: URL(filePath: dataDirectory, directoryHint: .isDirectory)),
            port: rpcPort ?? network.port
        )
    }

    // Used when migrating installations that saved settings before node profiles existed.
    static func loadLegacy(from defaults: UserDefaults) -> Self {
        let dataDirectory = defaults.string(forKey: "bitcoinDataDirectory")
        let torPort = defaults.object(forKey: "torControlPort") as? Int
        return Self(
            dataDirectory: dataDirectory.flatMap { $0.isEmpty ? nil : $0 } ?? "",
            torControlPort: torPort.flatMap { (1...65535).contains($0) ? $0 : nil } ?? 9051,
            torCookiePath: defaults.string(forKey: "torCookieFilePath") ?? ""
        )
    }
}

enum CoreGuardRetryPolicy {
    static func delaySeconds(afterConsecutiveFailures failures: Int) -> Int {
        guard failures > 0 else { return 0 }
        let exponent = min(failures - 1, 4)
        return min(5 * (1 << exponent), 60)
    }
}
