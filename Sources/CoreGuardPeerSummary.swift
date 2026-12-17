import CoreFoundation
import Foundation

struct CoreGuardPeerSummary: Sendable, Equatable {
    let total: Int
    let proxyRoutedPeers: Int
    let confirmedTorPeers: Int?
    let peersAwaitingAttribution: Int

    var peersOnActiveTorCircuits: Int? {
        peersAwaitingAttribution == 0 ? confirmedTorPeers : nil
    }

    static func make(
        peers: [[String: Any]]?,
        torStreams: [CoreGuardTorStream]?,
        proxyByNetwork: [String: String],
        torProxy: String?
    ) -> CoreGuardPeerSummary? {
        guard let peers else { return nil }
        struct Route: Hashable {
            let target: String
            let source: String
        }

        var outbound = 0
        var routed = 0
        var peerCounts: [Route: Int] = [:]
        for peer in peers {
            guard let inbound = peer["inbound"] as? NSNumber,
                CFGetTypeID(inbound) == CFBooleanGetTypeID(), !inbound.boolValue
            else { continue }
            outbound += 1
            guard let network = peer["network"] as? String, let torProxy, !torProxy.isEmpty,
                proxyByNetwork[network] == torProxy
            else { continue }
            routed += 1
            guard torStreams != nil, let target = peer["addr"] as? String, !target.isEmpty,
                let source = LoopbackEndpoint(peer["addrbind"] as? String)?.normalized
            else { continue }
            peerCounts[Route(target: target, source: source), default: 0] += 1
        }

        let confirmed = torStreams.map { streams in
            var ambiguousTargets = Set<String>()
            var streamCounts: [Route: Int] = [:]
            for stream in streams where stream.hasActiveCircuit {
                guard let source = LoopbackEndpoint(stream.sourceAddress)?.normalized else {
                    ambiguousTargets.insert(stream.target)
                    continue
                }
                let route = Route(target: stream.target, source: source)
                streamCounts[route, default: 0] += 1
            }
            return peerCounts.reduce(into: 0) { count, entry in
                if entry.value == 1, streamCounts[entry.key] == 1,
                    !ambiguousTargets.contains(entry.key.target)
                {
                    count += 1
                }
            }
        }
        return CoreGuardPeerSummary(
            total: outbound,
            proxyRoutedPeers: routed,
            confirmedTorPeers: confirmed,
            peersAwaitingAttribution: routed - (confirmed ?? 0)
        )
    }
}
