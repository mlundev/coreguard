import CoreGraphics
import Darwin
import Dispatch
import Foundation
import os

@main
enum CoreGuardProxyProbeTests {
    static func main() async throws {
        try await checkTransportBoundaries()
        checkDashboardPlacement()
        checkRetryPolicy()
        checkPeerSummary()
        checkActiveTorPeerSummary()
        checkTorStreamParsing()
        try await checkCollectorReadsLargePeerResponse()
        try await checkCollectorCapsOversizedPeerResponse()
        try await checkCollectorStartsTorMonitoringBeforePeerResponse()
        try await checkRPCFailureMessages()
        print("CoreGuard Bitcoin RPC checks passed.")
        if CommandLine.arguments.contains("--rpc-only") { return }

        try checkHandshake(with: [0x05, 0x00], expected: true)
        try checkHandshake(with: [0x05], expected: false)
        try checkHandshake(with: [0x04, 0x00], expected: false)
        try checkHandshake(with: [0x05, 0x02], expected: false)
        try checkHandshake(with: nil, expected: false, responseDelayMilliseconds: 1_000)

        precondition(
            CoreGuardProxyProbe.socks5NoAuthenticationAvailable(for: "proxy.example:9050") == nil,
            "Non-loopback proxies must not be probed"
        )
        print("CoreGuard proxy probe checks passed.")
    }

    private static func checkDashboardPlacement() {
        let size = CGSize(width: 428, height: 438)
        let screen = CGRect(x: 0, y: 48, width: 1_440, height: 828)
        let anchor = CGRect(x: 1_020, y: 876, width: 24, height: 24)
        let normal = CGRect(x: 818, y: 420, width: 428, height: 456)
        let clipped = normal.offsetBy(dx: 0, dy: 62)
        let detached = normal.offsetBy(dx: 0, dy: -18)

        precondition(
            CoreGuardDashboardPlacement.contentSize(
                preferred: size, anchor: anchor, visible: screen) == size)
        precondition(
            CoreGuardDashboardPlacement.constrained(
                normal, anchor: anchor, visible: screen) == normal)
        precondition(
            CoreGuardDashboardPlacement.constrained(
                detached, anchor: anchor, visible: screen) == normal.offsetBy(dx: 0, dy: -2))

        let corrected = CoreGuardDashboardPlacement.constrained(
            clipped, anchor: anchor, visible: screen)
        precondition(corrected.midX == anchor.midX)
        precondition(corrected.maxY == screen.maxY - 2)
        precondition(corrected.size == clipped.size && screen.contains(corrected))

        // A short secondary screen can have a negative origin and a Dock on its edge.
        let secondary = CGRect(x: -480, y: -340, width: 390, height: 270)
        let edge = CGRect(x: -113, y: -70, width: 23, height: 25)
        let smallSize = CoreGuardDashboardPlacement.contentSize(
            preferred: size, anchor: edge, visible: secondary)
        precondition(smallSize == CGSize(width: 366, height: 238))
        let overflowing = CGRect(x: -260, y: -330, width: 404, height: 420)
        let clamped = CoreGuardDashboardPlacement.constrained(
            overflowing, anchor: edge, visible: secondary)
        precondition(secondary.contains(clamped))
        precondition(clamped.maxY < edge.minY && clamped.minY == secondary.minY + 6)

        // An auto-hidden menu bar may be included in the visible frame.
        let autoHide = CGRect(x: 0, y: 0, width: 1_440, height: 900)
        let belowBar = CoreGuardDashboardPlacement.constrained(
            normal.offsetBy(dx: 0, dy: 12), anchor: anchor, visible: autoHide)
        precondition(belowBar.maxY == anchor.minY - 2)
    }

    private static func checkPeerSummary() {
        let peers: [[String: Any]] = [
            [
                "addr": "198.51.100.10:8333", "addrbind": "127.0.0.1:10001", "network": "ipv4",
                "inbound": false,
            ],
            [
                "addr": "nodeexample.onion:8333", "addrbind": "127.0.0.1:10002", "network": "onion",
                "inbound": false,
            ],
            [
                "addr": "[2001:db8::1]:8333", "addrbind": "127.0.0.1:10003", "network": "ipv6",
                "inbound": false,
            ],
            ["addr": "inbound.onion:8333", "network": "onion", "inbound": true],
        ]
        let summary = CoreGuardPeerSummary.make(
            peers: peers,
            torStreams: [
                CoreGuardTorStream(
                    id: "1", status: "SUCCEEDED", circuitID: "5", target: "198.51.100.10:8333",
                    sourceAddress: "127.0.0.1:10001"),
                CoreGuardTorStream(
                    id: "2", status: "SUCCEEDED", circuitID: "6", target: "nodeexample.onion:8333",
                    sourceAddress: "127.0.0.1:10002"),
            ],
            proxyByNetwork: ["ipv4": "127.0.0.1:9050", "onion": "127.0.0.1:9050"],
            torProxy: "127.0.0.1:9050"
        )
        precondition(summary?.total == 3)
        precondition(summary?.peersOnActiveTorCircuits == 2)
        precondition(summary?.confirmedTorPeers == 2)

        let unavailable = CoreGuardPeerSummary.make(
            peers: peers,
            torStreams: nil,
            proxyByNetwork: [:],
            torProxy: nil
        )
        precondition(unavailable?.total == 3)
        precondition(unavailable?.peersOnActiveTorCircuits == nil)
        precondition(unavailable?.confirmedTorPeers == nil)
    }

    private static func checkActiveTorPeerSummary() {
        let address = "peer.onion:8333"
        let peers: [[String: Any]] = [
            ["addr": address, "addrbind": "127.0.0.1:21000", "network": "onion", "inbound": false],
            [
                "addr": "other.onion:8333", "addrbind": "127.0.0.1:21001", "network": "onion",
                "inbound": false,
            ],
            ["addr": address, "network": "onion", "inbound": true],
        ]
        let streams = [
            CoreGuardTorStream(
                id: "1", status: "SUCCEEDED", circuitID: "10", target: address,
                sourceAddress: "127.0.0.1:21000"),
            CoreGuardTorStream(
                id: "2", status: "SUCCEEDED", circuitID: "0", target: "other.onion:8333"),
            CoreGuardTorStream(id: "3", status: "NEW", circuitID: "11", target: "other.onion:8333"),
        ]
        let summary = CoreGuardPeerSummary.make(
            peers: peers,
            torStreams: streams,
            proxyByNetwork: ["onion": "127.0.0.1:9050"],
            torProxy: "127.0.0.1:9050"
        )
        precondition(summary?.total == 2)
        precondition(summary?.proxyRoutedPeers == 2)
        precondition(summary?.peersOnActiveTorCircuits == nil)
        precondition(summary?.confirmedTorPeers == 1)
        precondition(summary?.peersAwaitingAttribution == 1)

        let ambiguous = CoreGuardPeerSummary.make(
            peers: peers + [
                [
                    "addr": address, "addrbind": "127.0.0.1:21000", "network": "onion",
                    "inbound": false,
                ]
            ],
            torStreams: streams,
            proxyByNetwork: ["onion": "127.0.0.1:9050"],
            torProxy: "127.0.0.1:9050"
        )
        precondition(ambiguous?.peersOnActiveTorCircuits == nil)
        precondition(ambiguous?.proxyRoutedPeers == 3)
        precondition(ambiguous?.confirmedTorPeers == 0)
        precondition(ambiguous?.peersAwaitingAttribution == 3)

        let duplicateStreams = CoreGuardPeerSummary.make(
            peers: peers,
            torStreams: streams + [
                CoreGuardTorStream(id: "4", status: "SUCCEEDED", circuitID: "10", target: address)
            ],
            proxyByNetwork: ["onion": "127.0.0.1:9050"],
            torProxy: "127.0.0.1:9050"
        )
        precondition(duplicateStreams?.peersOnActiveTorCircuits == nil)
        precondition(duplicateStreams?.proxyRoutedPeers == 2)
        precondition(duplicateStreams?.confirmedTorPeers == 0)
        precondition(duplicateStreams?.peersAwaitingAttribution == 2)

        let existingUnattributed = CoreGuardPeerSummary.make(
            peers: peers,
            torStreams: [
                CoreGuardTorStream(id: "5", status: "SUCCEEDED", circuitID: "15", target: address)
            ],
            proxyByNetwork: ["onion": "127.0.0.1:9050"],
            torProxy: "127.0.0.1:9050"
        )
        precondition(existingUnattributed?.peersOnActiveTorCircuits == nil)
        precondition(existingUnattributed?.proxyRoutedPeers == 2)
        precondition(existingUnattributed?.confirmedTorPeers == 0)
        precondition(existingUnattributed?.peersAwaitingAttribution == 2)
    }

    private static func checkTorStreamParsing() {
        let streams = CoreGuardTorPeerInspector.parseStreams(
            [
                "1 SUCCEEDED 15 peer.onion:8333",
                "2 NEW 0 another.onion:8333",
                "malformed row",
            ], sourceAddressesByStreamID: ["1": "127.0.0.1:43001"])
        precondition(streams.count == 2)
        precondition(streams[0].hasActiveCircuit)
        precondition(!streams[1].hasActiveCircuit)
        precondition(streams[0].sourceAddress == "127.0.0.1:43001")
        let event = CoreGuardTorStreamEvent.parse(
            "650 STREAM 1 NEW 0 peer.onion:8333 SOURCE_ADDR=127.0.0.1:43001")
        precondition(event?.sourceAddress == "127.0.0.1:43001")
        precondition(event?.id == "1")
        precondition(CoreGuardTorStreamEvent.parse("650 STREAM malformed") == nil)
        precondition(
            CoreGuardTorPeerInspector.normalizedEndpoint("127.0.0.1:9050") == "127.0.0.1:9050")
        precondition(CoreGuardTorPeerInspector.normalizedEndpoint("example.com:9050") == nil)
    }

    private static func checkCollectorReadsLargePeerResponse() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CoreGuardCollector-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let rpc = try MockBitcoinCoreRPC.make(directory: directory) { method in
            let result: String
            switch method {
            case .blockchain:
                result =
                    #"{"blocks":100,"verificationprogress":1.0,"warnings":["mock chain warning"]}"#
            case .network:
                result =
                    #"{"connections":1,"networkactive":true,"networks":[],"warnings":"mock network warning"}"#
            case .peers:
                let padding = String(repeating: "x", count: 160_000)
                result = #"[{"network":"ipv4","inbound":false,"padding":"\#(padding)"}]"#
            default: result = "{}"
            }
            return MockBitcoinCoreRPC.reply(method, result: result)
        }
        let snapshot = await CoreGuardDataCollector(rpc: rpc).collect()
        precondition(snapshot.connected && snapshot.peerSummary?.total == 1)
        precondition(snapshot.warnings == ["mock chain warning", "mock network warning"])
    }

    private static func checkCollectorCapsOversizedPeerResponse() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CoreGuardOversizedCollector-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let rpc = try MockBitcoinCoreRPC.make(directory: directory) { method in
            switch method {
            case .blockchain:
                return MockBitcoinCoreRPC.reply(
                    method, result: #"{"blocks":1,"verificationprogress":1}"#)
            case .peers:
                return (200, Data(count: BitcoinCoreRPC.maximumResponseBytes + 1))
            default:
                return MockBitcoinCoreRPC.reply(method, result: "{}")
            }
        }
        let snapshot = await CoreGuardDataCollector(rpc: rpc).collect()
        precondition(snapshot.connected, "Oversized peer data must not hide valid Core status")
        precondition(snapshot.peerSummary == nil)
    }

    private static func checkCollectorStartsTorMonitoringBeforePeerResponse() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CoreGuardEarlyTorMonitor-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let rpc = try MockBitcoinCoreRPC.make(directory: directory) { method in
            switch method {
            case .blockchain:
                return MockBitcoinCoreRPC.reply(
                    method, result: #"{"blocks":100,"verificationprogress":1.0}"#)
            case .network:
                return MockBitcoinCoreRPC.reply(
                    method, result: #"{"networks":[{"name":"onion","proxy":"127.0.0.1:1"}]}"#)
            case .peers:
                try await Task.sleep(for: .seconds(2))
                return MockBitcoinCoreRPC.reply(method, result: "[]")
            default:
                return MockBitcoinCoreRPC.reply(method, result: "{}")
            }
        }
        let monitor = RecordingTorStreamMonitor()
        let collector = CoreGuardDataCollector(
            rpc: rpc,
            torControlSettings: CoreGuardTorControlSettings(
                host: "127.0.0.1", port: 1, cookieFilePath: ""),
            torStreamEventMonitor: monitor
        )
        let collection = Task { await collector.collect() }
        precondition(monitor.waitForStart(timeout: 1), "Tor event monitoring started too late")
        let snapshot = await collection.value
        precondition(snapshot.connected && monitor.startedProxy == "127.0.0.1:1")
    }

    private static func checkRPCFailureMessages() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CoreGuardRPCFailure-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }

        let denied = try MockBitcoinCoreRPC.make(directory: directory) { _ in (401, Data()) }
        let deniedSnapshot = await CoreGuardDataCollector(rpc: denied).collect()
        precondition(
            deniedSnapshot.connectionIssue == BitcoinCoreRPC.Failure.authentication.message)

        let starting = try MockBitcoinCoreRPC.make(directory: directory) { method in
            (500, Data(#"{"id":"\#(method.rawValue)","error":{"code":-28}}"#.utf8))
        }
        let startingSnapshot = await CoreGuardDataCollector(rpc: starting).collect()
        precondition(startingSnapshot.connectionIssue == BitcoinCoreRPC.Failure.warmingUp.message)

        let differentChain = try MockBitcoinCoreRPC.make(directory: directory) { method in
            MockBitcoinCoreRPC.reply(
                method, result: #"{"blocks":1,"verificationprogress":1,"chain":"regtest"}"#)
        }
        let mismatch = await CoreGuardDataCollector(rpc: differentChain, expectedNetwork: .mainnet)
            .collect()
        precondition(mismatch.connectionIssue == "Bitcoin Core is using a different network")

        try FileManager.default.removeItem(at: starting.cookieURL)
        let missingSnapshot = await CoreGuardDataCollector(rpc: starting).collect()
        precondition(
            missingSnapshot.connectionIssue == BitcoinCoreRPC.Failure.cookieUnreadable.message)
    }

    private static func checkRetryPolicy() {
        precondition(CoreGuardRetryPolicy.delaySeconds(afterConsecutiveFailures: 0) == 0)
        precondition(CoreGuardRetryPolicy.delaySeconds(afterConsecutiveFailures: 1) == 5)
        precondition(CoreGuardRetryPolicy.delaySeconds(afterConsecutiveFailures: 2) == 10)
        precondition(CoreGuardRetryPolicy.delaySeconds(afterConsecutiveFailures: 3) == 20)
        precondition(CoreGuardRetryPolicy.delaySeconds(afterConsecutiveFailures: 6) == 60)
        precondition(CoreGuardRetryPolicy.delaySeconds(afterConsecutiveFailures: 10) == 60)
    }

    private static func checkTransportBoundaries() async throws {
        for value in [
            "user@127.0.0.1:1", "127.0.0.1:1/", "127.0.0.1:1?x", "[::1]:1#x",
            "127.0.0.1:0", "[::1]:65536", "127.0.0.1:+1", "localhost:1", "127.0.0.1:1\\n",
        ] {
            precondition(CoreGuardProxyProbe.socks5NoAuthenticationAvailable(for: value) == nil)
            precondition(CoreGuardTorPeerInspector.normalizedEndpoint(value) == nil)
        }
        precondition(LoopbackEndpoint("[::1]:65535")?.normalized == "[::1]:65535")
        precondition(LoopbackEndpoint("127.0.0.1:09050")?.normalized == "127.0.0.1:9050")
        precondition(LoopbackEndpoint(host: "192.0.2.1", port: 9051) == nil)

        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let rpc = try MockBitcoinCoreRPC.make(directory: directory) { method in
            MockBitcoinCoreRPC.reply(method, result: "null")
        }
        let invalid = await rpc.call(.network, credentials: try rpc.credentials())
        guard case .failure(.invalidResponse) = invalid else { preconditionFailure() }
        for body in [
            #"{"id":"wrong","result":{}}"#, #"{"id":"getnetworkinfo","result":[]}"#,
            #"{"id":"getnetworkinfo","result":{},"error":true}"#,
        ] {
            let client = try MockBitcoinCoreRPC.make(directory: directory) { _ in
                (200, Data(body.utf8))
            }
            let response = await client.call(.network, credentials: try client.credentials())
            guard case .failure(.invalidResponse) = response else { preconditionFailure() }
        }

        let attempts = OSAllocatedUnfairLock(initialState: [String]())
        let client = BitcoinCoreRPC(cookieURL: rpc.cookieURL, port: 8332) { request in
            guard let url = request.url else { preconditionFailure() }
            attempts.withLock { $0.append(url.absoluteString) }
            if url.host == "127.0.0.1" { throw URLError(.cannotConnectToHost) }
            throw URLError(.timedOut)
        }
        let timeout = await client.call(.network, credentials: "test")
        guard case .failure(.timedOut) = timeout else { preconditionFailure() }
        precondition(attempts.withLock { $0 } == ["http://127.0.0.1:8332/", "http://[::1]:8332/"])
        let cancelled = Task {
            try? await Task.sleep(for: .seconds(5))
            return await client.call(.network, credentials: "test")
        }
        cancelled.cancel()
        guard case .failure(.unavailable) = await cancelled.value else { preconditionFailure() }
        precondition(attempts.withLock { $0.count } == 2)

        let link = directory.appending(path: "link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: rpc.cookieURL)
        precondition((try? CookieFile.read(link, limit: 33)) == nil)
        precondition((try? CookieFile.read(directory, limit: 33)) == nil)
        for text in [
            "__cookie__:", "name:secret", "__cookie__:bad value",
            "__cookie__:" + String(repeating: "x", count: 502),
        ] {
            try Data(text.utf8).write(to: rpc.cookieURL, options: .atomic)
            precondition((try? rpc.credentials()) == nil)
        }
        try Data("__cookie__:rotated".utf8).write(to: rpc.cookieURL, options: .atomic)
        let token = try rpc.credentials()
        precondition(token == Data("__cookie__:rotated".utf8).base64EncodedString())
        print("CoreGuard loopback, cookie, cancellation and RPC envelope checks passed.")
    }

    private static func checkHandshake(
        with response: [UInt8]?,
        expected: Bool,
        responseDelayMilliseconds: UInt64 = 0
    ) throws {
        let listener = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard listener >= 0 else { throw TestFailure.socketCreation }
        defer { Darwin.close(listener) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        guard inet_pton(AF_INET, "127.0.0.1", &address.sin_addr) == 1 else {
            throw TestFailure.addressSetup
        }
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                Darwin.bind(listener, socketAddress, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { throw TestFailure.bindSetup(Darwin.errno) }
        guard Darwin.listen(listener, 1) == 0 else {
            throw TestFailure.listenSetup(Darwin.errno)
        }

        var actualAddress = sockaddr_in()
        var addressLength = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &actualAddress) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                Darwin.getsockname(listener, socketAddress, &addressLength)
            }
        }
        guard named == 0 else { throw TestFailure.addressLookup }
        let port = UInt16(bigEndian: actualAddress.sin_port)

        let accepted = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            let client = Darwin.accept(listener, nil, nil)
            if client >= 0 {
                var greeting = [UInt8](repeating: 0, count: 3)
                let received = greeting.withUnsafeMutableBytes { buffer in
                    Darwin.recv(client, buffer.baseAddress, buffer.count, 0)
                }
                if received == 3 {
                    if responseDelayMilliseconds > 0 {
                        Thread.sleep(forTimeInterval: Double(responseDelayMilliseconds) / 1_000)
                    }
                    if let response {
                        _ = response.withUnsafeBytes { buffer in
                            Darwin.send(client, buffer.baseAddress, buffer.count, 0)
                        }
                    }
                }
                Darwin.close(client)
            }
            accepted.signal()
        }

        let result = CoreGuardProxyProbe.socks5NoAuthenticationAvailable(
            for: "127.0.0.1:\(port)"
        )
        precondition(
            result == expected, "Unexpected SOCKS5 handshake result: \(String(describing: result))")
        guard accepted.wait(timeout: .now() + 2) == .success else {
            throw TestFailure.serverTimeout
        }
    }

    private enum TestFailure: Error {
        case socketCreation
        case addressSetup
        case bindSetup(Int32)
        case listenSetup(Int32)
        case addressLookup
        case serverTimeout
    }

}

private final class RecordingTorStreamMonitor: CoreGuardTorStreamEventMonitoring {
    private let proxy = OSAllocatedUnfairLock(initialState: String?.none)
    private let started = DispatchSemaphore(value: 0)

    var startedProxy: String? {
        proxy.withLock { $0 }
    }

    func start(for socksProxy: String?) {
        proxy.withLock { $0 = socksProxy }
        started.signal()
    }

    func sourcesSnapshot() -> [String: String] {
        [:]
    }

    func stop() {}

    func waitForStart(timeout: TimeInterval) -> Bool {
        started.wait(timeout: .now() + timeout) == .success
    }
}
