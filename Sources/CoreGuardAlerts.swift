import Foundation

enum CoreGuardAlert: Hashable, Sendable {
    case connectionLost
    case warning(String)
    case noPeers
    case lowPeerCount(Int)
    case networkInactive
    case onionUnreachable
    case syncStalled
    case lowTorShare(Int)

    func message(connectionIssue: String? = nil) -> String {
        switch self {
        case .connectionLost:
            if let connectionIssue {
                return CoreGuardStrings.format(
                    "Bitcoin Core unavailable (%@)", CoreGuardStrings.localized(connectionIssue))
            }
            return CoreGuardStrings.localized("Bitcoin Core unavailable")
        case .warning(let warning):
            return CoreGuardStrings.format("Bitcoin Core warning: %@", warning)
        case .noPeers:
            return CoreGuardStrings.localized("No peers are connected")
        case .lowPeerCount(let threshold):
            return CoreGuardStrings.format("Bitcoin Core peer count below %d", threshold)
        case .networkInactive:
            return CoreGuardStrings.localized("Bitcoin Core networking is inactive")
        case .onionUnreachable:
            return CoreGuardStrings.localized("Bitcoin Core reports Onion unreachable")
        case .syncStalled:
            return CoreGuardStrings.localized("Bitcoin Core synchronization appears stalled")
        case .lowTorShare(let threshold):
            return CoreGuardStrings.format("Tor peer share below %d%%", threshold)
        }
    }
}

extension CoreGuardNotificationPreferences {
    func allows(_ alert: CoreGuardAlert) -> Bool {
        guard enabled else { return false }
        return switch alert {
        case .connectionLost: nodeUnavailable
        case .warning: warnings
        case .noPeers: peerWarningsEnabled
        case .lowPeerCount: peerWarningsEnabled && peerWarningThreshold > 1
        case .onionUnreachable: onionUnreachable
        case .syncStalled: syncStalled
        case .networkInactive, .lowTorShare: false
        }
    }
}

struct CoreGuardAlertTracker: Sendable {
    private var previousAlerts: Set<CoreGuardAlert>?
    private(set) var activeAlerts: Set<CoreGuardAlert> = []

    mutating func newlyActiveAlerts(
        connected: Bool,
        peers: Int?,
        networkActive: Bool?,
        onionReachable: Bool?,
        warnings: [String],
        syncStalled: Bool = false,
        minimumPeers: Int = 0,
        minimumTorPercent: Int = 0,
        torPeers: Int? = nil,
        outboundPeers: Int? = nil
    ) -> Set<CoreGuardAlert> {
        var current = Set<CoreGuardAlert>()
        if !connected {
            current.insert(CoreGuardAlert.connectionLost)
        } else {
            if minimumPeers > 1, let peers, peers < minimumPeers {
                current.insert(.lowPeerCount(minimumPeers))
            } else if peers == 0 {
                current.insert(.noPeers)
            }
            if minimumTorPercent > 0, let torPeers, let outboundPeers, outboundPeers > 0 {
                let share = torPeers * 100 / outboundPeers
                if share < minimumTorPercent {
                    current.insert(.lowTorShare(minimumTorPercent))
                }
            }
            if networkActive == false { current.insert(.networkInactive) }
            if onionReachable == false { current.insert(.onionUnreachable) }
            if syncStalled { current.insert(.syncStalled) }
            for warning in warnings {
                current.insert(.warning(warning))
            }
        }

        let newlyActive =
            previousAlerts.map { current.subtracting($0) }
            ?? (connected ? [] : current)
        previousAlerts = current
        activeAlerts = current
        return newlyActive
    }
}

struct CoreGuardAlertDelivery {
    private static let outageDelay: TimeInterval = 60
    private var pending: Set<CoreGuardAlert> = []
    private var outageStartedAt: Date?

    var outageDeadline: Date? {
        guard pending.contains(CoreGuardAlert.connectionLost) else {
            return nil
        }
        return outageStartedAt?.addingTimeInterval(Self.outageDelay)
    }

    mutating func readyToSend(
        newlyActive: Set<CoreGuardAlert>, active: Set<CoreGuardAlert>,
        preferences: CoreGuardNotificationPreferences, at now: Date
    ) -> Set<CoreGuardAlert> {
        let outage = CoreGuardAlert.connectionLost
        if active.contains(outage) {
            if outageStartedAt == nil { outageStartedAt = now }
        } else {
            outageStartedAt = nil
        }
        pending.formUnion(newlyActive)
        pending.formIntersection(active)
        pending = pending.filter(preferences.allows)
        guard !preferences.isQuiet(at: now) else { return [] }

        var ready = pending
        if let outageDeadline, now < outageDeadline {
            ready.remove(outage)
        }
        pending.subtract(ready)
        return ready
    }
}
