import Foundation

struct CoreGuardHistorySample: Codable, Equatable, Sendable {
    let date: Date
    let height: Int
    let syncProgress: Double
    let peers: Int?
    let torPeers: Int?
    let bytesReceived: Int?
    let bytesSent: Int?
}

struct CoreGuardHistoryStore {
    static let defaultsKey = "coreguard.history.samples"
    static let retention: TimeInterval = 7 * 24 * 60 * 60
    static let sampleInterval: TimeInterval = 60

    private(set) var samples: [CoreGuardHistorySample]
    private let defaults: UserDefaults
    private let key: String

    init(profileID: UUID? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        key = profileID.map { "\(Self.defaultsKey).\($0.uuidString)" } ?? Self.defaultsKey
        if let data = defaults.data(forKey: key),
            let stored = try? JSONDecoder().decode([CoreGuardHistorySample].self, from: data)
        {
            samples = stored
        } else {
            samples = []
        }
        let previousCount = samples.count
        trim(olderThan: .now.addingTimeInterval(-Self.retention))
        if samples.count != previousCount {
            if samples.isEmpty {
                defaults.removeObject(forKey: key)
            } else if let data = try? JSONEncoder().encode(samples) {
                defaults.set(data, forKey: key)
            }
        }
    }

    @discardableResult
    mutating func record(_ sample: CoreGuardHistorySample) -> Bool {
        if let last = samples.last,
            sample.date.timeIntervalSince(last.date) < Self.sampleInterval
        {
            return false
        }
        samples.append(sample)
        trim(olderThan: sample.date.addingTimeInterval(-Self.retention))
        if let data = try? JSONEncoder().encode(samples) {
            defaults.set(data, forKey: key)
        }
        return true
    }

    mutating func clear() {
        samples = []
        defaults.removeObject(forKey: key)
    }

    private mutating func trim(olderThan cutoff: Date) {
        samples.removeAll { $0.date < cutoff }
    }
}

struct CoreGuardNotificationHistoryEntry: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let date: Date
    let message: String

    init(date: Date = .now, message: String) {
        id = UUID()
        self.date = date
        self.message = message
    }
}

struct CoreGuardNotificationHistoryStore {
    static let legacyKey = "coreguard.notificationHistory"
    static let maximumEntries = 50

    private let defaults: UserDefaults
    private let key: String
    private(set) var entries: [CoreGuardNotificationHistoryEntry]

    init(profileID: UUID, defaults: UserDefaults = .standard) {
        self.init(key: "\(Self.legacyKey).\(profileID.uuidString)", defaults: defaults)
    }

    static func unassigned(defaults: UserDefaults = .standard) -> Self {
        Self(key: legacyKey, defaults: defaults)
    }

    private init(key: String, defaults: UserDefaults) {
        self.defaults = defaults
        self.key = key
        let stored =
            defaults.data(forKey: key).flatMap {
                try? JSONDecoder().decode([CoreGuardNotificationHistoryEntry].self, from: $0)
            } ?? []

        entries = Array(stored.prefix(Self.maximumEntries))

        if stored.count > Self.maximumEntries,
            let data = try? JSONEncoder().encode(entries)
        {
            defaults.set(data, forKey: key)
        }
    }

    mutating func append(_ messages: [String], date: Date) {
        let events = messages.prefix(Self.maximumEntries).map {
            CoreGuardNotificationHistoryEntry(date: date, message: $0)
        }
        entries = Array((events + entries).prefix(Self.maximumEntries))
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: key)
        }
    }

    mutating func clear() {
        entries = []
        defaults.removeObject(forKey: key)
    }
}

struct CoreGuardNodeProfile: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var network: BitcoinCoreNetwork?
    var rpcPort: Int?
    var dataDirectory: String
    var torControlPort: Int
    var torCookiePath: String

    init(
        id: UUID = UUID(),
        name: String,
        network: BitcoinCoreNetwork? = nil,
        rpcPort: Int? = nil,
        dataDirectory: String,
        torControlPort: Int,
        torCookiePath: String
    ) {
        self.id = id
        self.name = name
        self.network = network
        self.rpcPort = rpcPort
        self.dataDirectory = dataDirectory
        self.torControlPort = torControlPort
        self.torCookiePath = torCookiePath
    }
}

enum CoreGuardNodeProfileStore {
    static let profilesKey = "coreguard.nodeProfiles"
    static let selectedIDKey = "coreguard.selectedNodeProfile"

    static func load(from defaults: UserDefaults = .standard) -> (
        profiles: [CoreGuardNodeProfile], selectedID: UUID
    ) {
        let profiles: [CoreGuardNodeProfile]
        if let data = defaults.data(forKey: profilesKey),
            let stored = try? JSONDecoder().decode([CoreGuardNodeProfile].self, from: data),
            !stored.isEmpty
        {
            profiles = normalized(stored)
        } else {
            let configuration = CoreGuardConfiguration.loadLegacy(from: defaults)
            profiles = [
                CoreGuardNodeProfile(
                    name: CoreGuardStrings.localized("Bitcoin node"),
                    dataDirectory: configuration.dataDirectory,
                    torControlPort: configuration.torControlPort,
                    torCookiePath: configuration.torCookiePath
                )
            ]
        }
        let storedID = defaults.string(forKey: selectedIDKey).flatMap(UUID.init(uuidString:))
        let selectedID =
            storedID.flatMap { id in profiles.contains { $0.id == id } ? id : nil }
            ?? profiles[0].id
        save(profiles, selectedID: selectedID, to: defaults)
        return (profiles, selectedID)
    }

    private static func normalized(
        _ profiles: [CoreGuardNodeProfile]
    ) -> [CoreGuardNodeProfile] {
        var seen = Set<UUID>()
        var reserved = Set(profiles.map { $0.id })

        return profiles.map { original in
            var profile = original

            if !seen.insert(profile.id).inserted {
                var replacement = UUID()

                while reserved.contains(replacement) {
                    replacement = UUID()
                }

                profile.id = replacement
                reserved.insert(replacement)
                seen.insert(replacement)
            }

            if let port = profile.rpcPort,
                !(1...65535).contains(port)
            {
                profile.rpcPort = nil
            }

            if !(1...65535).contains(profile.torControlPort) {
                profile.torControlPort = 9051
            }

            return profile
        }
    }

    static func clearHistory(for profileID: UUID, defaults: UserDefaults = .standard) {
        defaults.removeObject(
            forKey: "\(CoreGuardHistoryStore.defaultsKey).\(profileID.uuidString)")
        defaults.removeObject(
            forKey: "\(CoreGuardNotificationHistoryStore.legacyKey).\(profileID.uuidString)")
    }

    static func save(
        _ profiles: [CoreGuardNodeProfile],
        selectedID: UUID,
        to defaults: UserDefaults = .standard
    ) {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        defaults.set(data, forKey: profilesKey)
        defaults.set(selectedID.uuidString, forKey: selectedIDKey)
    }
}

enum CoreGuardMenuBarDisplay: String, CaseIterable, Identifiable {
    case health
    case blockHeight
    case synchronization
    case peerCount
    case torPeerCount
    case torProxyCount
    case torVerification
    case mempool
    case compact

    static let defaultsKey = "coreguard.menuBarDisplay"
    var id: String { rawValue }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let rawValue = defaults.string(forKey: defaultsKey),
            let display = Self(rawValue: rawValue)
        else { return .health }
        return display
    }

    var title: String {
        switch self {
        case .health: CoreGuardStrings.localized("Icon only")
        case .blockHeight: CoreGuardStrings.localized("Block height")
        case .synchronization: CoreGuardStrings.localized("Synchronization percentage")
        case .peerCount: CoreGuardStrings.localized("Total peer connections")
        case .torPeerCount: CoreGuardStrings.localized("Confirmed Tor peers")
        case .torProxyCount: CoreGuardStrings.localized("Tor proxy peers")
        case .torVerification: CoreGuardStrings.localized("Tor verification percentage")
        case .mempool: CoreGuardStrings.localized("Mempool transactions")
        case .compact: CoreGuardStrings.localized("Compact overview")
        }
    }

    func value(
        connected: Bool, blockHeight: Int, syncProgress: Double, isSynced: Bool,
        peers: Int?, torPeers: Int?,
        proxyPeers: Int? = nil,
        outboundPeers: Int? = nil,
        mempoolTransactions: Int? = nil,
        locale: Locale = .current
    ) -> String {
        guard connected else { return "" }

        switch self {
        case .health:
            return ""
        case .blockHeight:
            return blockHeight.formatted(.number.locale(locale))
        case .synchronization:
            guard syncProgress.isFinite && syncProgress >= 0 else { return "—" }
            let progress = isSynced ? 1 : min(syncProgress, 0.999)
            return progress.formatted(.percent.precision(.fractionLength(0...1)).locale(locale))
        case .peerCount:
            return peers?.formatted(.number.locale(locale)) ?? "—"
        case .torPeerCount:
            return torPeers?.formatted(.number.locale(locale)) ?? "—"

        case .torProxyCount:
            guard let proxyPeers, let outboundPeers else { return "—" }
            return
                "\(proxyPeers.formatted(.number.locale(locale)))/\(outboundPeers.formatted(.number.locale(locale)))"

        case .torVerification:
            guard let torPeers, let proxyPeers, proxyPeers > 0 else {
                return "—"
            }
            let share = min(1, max(0, Double(torPeers) / Double(proxyPeers)))
            return share.formatted(
                .percent.precision(.fractionLength(0)).locale(locale)
            )

        case .mempool:
            guard let mempoolTransactions else { return "—" }
            return mempoolTransactions.formatted(.number.locale(locale)) + " tx"

        case .compact:
            let height = blockHeight.formatted(.number.locale(locale))
            let count = peers?.formatted(.number.locale(locale)) ?? "—"
            return "\(height) · \(count)"
        }
    }
}
