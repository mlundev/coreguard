import Foundation

@main
enum CoreGuardTorCorrelationTests {
    static func main() {
        precondition(
            TorControlConnection.offersSafeCookie(
                #"250-AUTH METHODS=COOKIE,SAFECOOKIE COOKIEFILE="/tmp/cookie""#))
        for line in [
            #"250-AUTH METHODS=COOKIE COOKIEFILE="/tmp/SAFECOOKIE""#,
            #"250-AUTH METHODS=NOTSAFECOOKIE COOKIEFILE="/tmp/cookie""#,
            "250-AUTH METHODS=SAFECOOKIE",
        ] {
            precondition(!TorControlConnection.offersSafeCookie(line))
        }
        let target = "example.onion:8333"
        let bind = "127.0.0.1:40000"
        let peer: [String: Any] = [
            "addr": target, "addrbind": bind, "network": "onion", "inbound": false,
        ]
        for circuit in ["0", "00", "-1", "invalid"] {
            precondition(
                !CoreGuardTorStream(
                    id: "1", status: "SUCCEEDED", circuitID: circuit,
                    target: target, sourceAddress: bind
                ).hasActiveCircuit)
        }
        let summary = CoreGuardPeerSummary.make(
            peers: [peer, ["inbound": 0]],
            torStreams: [
                CoreGuardTorStream(
                    id: "1", status: "SUCCEEDED", circuitID: "8", target: target,
                    sourceAddress: bind),
                CoreGuardTorStream(
                    id: "2", status: "SUCCEEDED", circuitID: "9", target: target,
                    sourceAddress: "invalid"),
            ], proxyByNetwork: ["onion": "127.0.0.1:9050"], torProxy: "127.0.0.1:9050")
        precondition(summary?.total == 1 && summary?.confirmedTorPeers == 0)
        checkEventParsing()
        checkStreamSourceAttachment()
        checkExactPeerCorrelation()
        checkUnattributedExistingStream()
        print("CoreGuard exact Tor correlation checks passed.")
    }

    private static func checkEventParsing() {
        let event = CoreGuardTorStreamEvent.parse(
            "650 STREAM 41 NEW 0 peer.onion:8333 SOURCE_ADDR=127.0.0.1:41000"
        )
        precondition(event?.id == "41")
        precondition(event?.status == "NEW")
        precondition(event?.sourceAddress == "127.0.0.1:41000")
        precondition(CoreGuardTorStreamEvent.parse("650 STREAM malformed") == nil)
    }

    private static func checkStreamSourceAttachment() {
        let streams = CoreGuardTorPeerInspector.parseStreams(
            ["41 SUCCEEDED 7 peer.onion:8333"],
            sourceAddressesByStreamID: ["41": "127.0.0.1:41000"]
        )
        precondition(streams.count == 1)
        precondition(streams[0].hasActiveCircuit)
        precondition(streams[0].sourceAddress == "127.0.0.1:41000")
    }

    private static func checkExactPeerCorrelation() {
        let address = "peer.onion:8333"
        let peers: [[String: Any]] = [
            [
                "addr": address, "addrbind": "127.0.0.1:41000", "network": "onion",
                "inbound": false,
            ],
            [
                "addr": "other.onion:8333", "addrbind": "127.0.0.1:41001", "network": "onion",
                "inbound": false,
            ],
            ["addr": "inbound.onion:8333", "network": "onion", "inbound": true],
        ]
        let summary = CoreGuardPeerSummary.make(
            peers: peers,
            torStreams: [
                CoreGuardTorStream(
                    id: "41", status: "SUCCEEDED", circuitID: "7", target: address,
                    sourceAddress: "127.0.0.1:41000"
                ),
                CoreGuardTorStream(
                    id: "42", status: "SUCCEEDED", circuitID: "8", target: "unrelated.onion:8333",
                    sourceAddress: "127.0.0.1:41002"
                ),
            ],
            proxyByNetwork: ["onion": "127.0.0.1:9050"],
            torProxy: "127.0.0.1:9050"
        )
        precondition(summary?.total == 2)
        precondition(summary?.peersOnActiveTorCircuits == nil)
        precondition(summary?.confirmedTorPeers == 1)
        precondition(summary?.peersAwaitingAttribution == 1)
    }

    private static func checkUnattributedExistingStream() {
        let address = "peer.onion:8333"
        let summary = CoreGuardPeerSummary.make(
            peers: [
                [
                    "addr": address, "addrbind": "127.0.0.1:41000", "network": "onion",
                    "inbound": false,
                ]
            ],
            torStreams: [
                CoreGuardTorStream(id: "41", status: "SUCCEEDED", circuitID: "7", target: address)
            ],
            proxyByNetwork: ["onion": "127.0.0.1:9050"],
            torProxy: "127.0.0.1:9050"
        )
        precondition(summary?.peersOnActiveTorCircuits == nil)
        precondition(summary?.confirmedTorPeers == 0)
        precondition(summary?.peersAwaitingAttribution == 1)
    }
}
