import CryptoKit
import Darwin
import Dispatch
import Foundation

@main
enum CoreGuardTorControlIntegrationTests {
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CoreGuardTorControl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let cookie = Data((0..<32).map(UInt8.init))
        let cookieURL = directory.appendingPathComponent("control_auth_cookie")
        try cookie.write(to: cookieURL, options: .atomic)

        let server = try FakeTorControlPort(cookie: cookie, cookieFilePath: cookieURL.path)
        let settings = CoreGuardTorControlSettings(
            host: "127.0.0.1", port: server.port, cookieFilePath: cookieURL.path)
        let proxy = "127.0.0.1:9050"
        let sourceAddress = "127.0.0.1:41000"
        let monitor = CoreGuardTorStreamEventMonitor(settings: settings)
        defer {
            monitor.stop()
            server.stop()
        }

        monitor.start(for: proxy)
        precondition(server.waitForSubscription(timeout: 5), "Tor event subscription timed out")

        let eventDeadline = Date().addingTimeInterval(5)
        while monitor.sourcesSnapshot()["41"] == nil && Date() < eventDeadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        precondition(
            monitor.sourcesSnapshot()["41"] == sourceAddress,
            "The subscribed STREAM event source address was not recorded"
        )

        let framing = try TorControlConnection(host: "127.0.0.1", port: server.port)
        precondition(framing.authenticate(cookieFilePath: cookieURL.path))
        let framed = try framing.getInfo("test-framing")
        precondition(framed.dataLines == [".escaped"])
        let event = try framing.readNextEventLine()
        precondition(event == "650 STREAM 99 CLOSED 0 example:1")
        for (command, expected) in [
            ("version\r\nQUIT", "invalidCommand"), ("test-mixed-codes", "invalidReply"),
            ("test-long-line", "replyTooLarge"),
        ] {
            let client = try TorControlConnection(host: "127.0.0.1", port: server.port)
            precondition(client.authenticate(cookieFilePath: cookieURL.path))
            do {
                _ = try client.getInfo(command)
                preconditionFailure("Accepted invalid framing")
            } catch {
                precondition(String(describing: error) == expected)
            }
        }
        print("CoreGuard ControlPort reply framing checks passed.")

        let inspector = CoreGuardTorPeerInspector(settings: settings)
        precondition(inspector.inspect(for: nil).status == .notConfigured)

        let independent = inspector.inspectControl()

        precondition(independent.status == .authenticated)
        precondition(independent.streams == nil)

        let missingCookie = CoreGuardTorPeerInspector(
            settings: CoreGuardTorControlSettings(
                host: "127.0.0.1",
                port: server.port,
                cookieFilePath: ""
            )
        )

        precondition(
            missingCookie.inspectControl().status == .cookieNotSelected
        )

        let unavailableControl = CoreGuardTorPeerInspector(
            settings: CoreGuardTorControlSettings(
                host: "127.0.0.1",
                port: 1,
                cookieFilePath: cookieURL.path
            )
        )

        precondition(
            unavailableControl.inspectControl().status == .controlPortUnavailable
        )

        print("CoreGuard independent Tor control checks passed.")

        precondition(inspector.inspect(for: "tor.example:9050").status == .unsupportedProxy)
        precondition(
            CoreGuardTorPeerInspector(
                settings: CoreGuardTorControlSettings(
                    host: "127.0.0.1", port: 1, cookieFilePath: cookieURL.path
                )
            ).inspect(for: proxy).status == .controlPortUnavailable
        )
        let streams = inspector.activeStreams(
            for: proxy,
            sourceAddressesByStreamID: monitor.sourcesSnapshot()
        )
        precondition(server.waitForStreamStatus(timeout: 5), "GETINFO stream-status was not read")
        precondition(
            streams == [
                CoreGuardTorStream(
                    id: "41",
                    status: "SUCCEEDED",
                    circuitID: "7",
                    target: "peer.onion:8333",
                    sourceAddress: sourceAddress
                )
            ])
        let inspection = inspector.inspect(
            for: proxy,
            sourceAddressesByStreamID: monitor.sourcesSnapshot()
        )
        precondition(inspection.status == .available)
        precondition(inspection.streams == streams)

        server.rejectInfoCommand("GETINFO net/listeners/socks")

        let listenerFailure = inspector.inspect(for: proxy)
        precondition(listenerFailure.status == .listenerDataUnavailable)
        precondition(listenerFailure.streams == nil)
        precondition(listenerFailure.bootstrapProgress == nil)
        precondition(listenerFailure.circuitEstablished == nil)

        precondition(inspector.inspectControl().status == .authenticated)

        server.rejectInfoCommand(nil)

        let listenerRecovery = inspector.inspect(for: proxy)
        precondition(listenerRecovery.status == .available)
        precondition(listenerRecovery.streams?.count == 1)

        server.rejectInfoCommand("GETINFO stream-status")

        let streamFailure = inspector.inspect(for: proxy)
        precondition(streamFailure.status == .streamDataUnavailable)
        precondition(streamFailure.streams == nil)
        precondition(streamFailure.bootstrapProgress == nil)
        precondition(streamFailure.circuitEstablished == nil)

        precondition(inspector.inspectControl().status == .authenticated)

        server.rejectInfoCommand(nil)

        let streamRecovery = inspector.inspect(for: proxy)
        precondition(streamRecovery.status == .available)
        precondition(streamRecovery.streams?.count == 1)
        precondition(streamRecovery.bootstrapProgress == 100)
        precondition(streamRecovery.circuitEstablished == true)

        let controlDiagnostics = inspector.inspectControl()
        precondition(controlDiagnostics.status == .authenticated)
        precondition(controlDiagnostics.bootstrapProgress == 100)
        precondition(controlDiagnostics.circuitEstablished == true)

        server.rejectInfoCommand(
            "GETINFO status/bootstrap-phase status/circuit-established"
        )

        let unavailableDiagnostics = inspector.inspect(for: proxy)
        precondition(unavailableDiagnostics.status == .available)
        precondition(unavailableDiagnostics.streams?.count == 1)
        precondition(unavailableDiagnostics.bootstrapProgress == nil)
        precondition(unavailableDiagnostics.circuitEstablished == nil)

        server.rejectInfoCommand(nil)

        let recoveredDiagnostics = inspector.inspect(for: proxy)
        precondition(recoveredDiagnostics.bootstrapProgress == 100)
        precondition(recoveredDiagnostics.circuitEstablished == true)
        precondition(server.failure == nil)

        print("CoreGuard ControlPort command isolation checks passed.")

        for progress in [0, 95, 100] {
            precondition(
                CoreGuardTorPeerInspector.parseBootstrapProgress([
                    "250-status/bootstrap-phase=NOTICE BOOTSTRAP PROGRESS=" + String(progress)
                ]) == progress
            )
        }

        for invalid in ["-1", "101", "invalid", ""] {
            precondition(
                CoreGuardTorPeerInspector.parseBootstrapProgress([
                    "250-status/bootstrap-phase=NOTICE BOOTSTRAP PROGRESS=" + invalid
                ]) == nil
            )
        }

        precondition(
            CoreGuardTorPeerInspector.parseCircuitEstablished([
                "250-status/circuit-established=0"
            ]) == false
        )
        precondition(
            CoreGuardTorPeerInspector.parseCircuitEstablished([
                "250-status/circuit-established=1"
            ]) == true
        )
        precondition(
            CoreGuardTorPeerInspector.parseCircuitEstablished([
                "250-status/circuit-established=2"
            ]) == nil
        )
        precondition(CoreGuardTorPeerInspector.parseBootstrapProgress([]) == nil)
        precondition(CoreGuardTorPeerInspector.parseCircuitEstablished([]) == nil)

        print("CoreGuard Tor bootstrap and circuit diagnostic checks passed.")

        precondition(server.failure == nil)

        print("CoreGuard Tor listener failure checks passed.")
        print("CoreGuard Tor stream failure checks passed.")
        print("CoreGuard Tor diagnostic recovery checks passed.")
        precondition(
            inspector.inspect(for: "127.0.0.1:9051").status == .socksListenerMismatch
        )
        let wrongCookieInspector = CoreGuardTorPeerInspector(
            settings: CoreGuardTorControlSettings(
                host: "127.0.0.1", port: server.port,
                cookieFilePath: directory.appendingPathComponent("wrong-cookie").path
            )
        )
        precondition(wrongCookieInspector.inspect(for: proxy).status == .cookieUnreadable)

        func cookieStatus(_ path: String) -> CoreGuardTorControlStatus {
            CoreGuardTorPeerInspector(
                settings: CoreGuardTorControlSettings(
                    host: "127.0.0.1",
                    port: server.port,
                    cookieFilePath: path
                )
            ).inspect(for: proxy).status
        }

        precondition(cookieStatus("") == .cookieNotSelected)

        let invalidCookie = directory.appendingPathComponent("invalid-cookie")
        try Data([0, 1, 2]).write(to: invalidCookie)
        precondition(cookieStatus(invalidCookie.path) == .invalidCookieFormat)

        for size in [0, 31, 33, 1_048_576] {
            let candidate = directory.appendingPathComponent("cookie-\(size)")
            try Data(repeating: 0x42, count: size).write(to: candidate)

            precondition(
                cookieStatus(candidate.path) == .invalidCookieFormat,
                "Invalid cookie size was accepted: \(size)"
            )
        }

        precondition(cookieStatus(directory.path) == .cookieUnreadable)
        precondition(cookieStatus(cookieURL.path) == .available)

        print("CoreGuard Tor cookie boundary checks passed.")

        let otherCookie = directory.appendingPathComponent("other-cookie")
        try cookie.write(to: otherCookie)
        precondition(cookieStatus(otherCookie.path) == .authenticationFailed)
        precondition(server.waitForDeclinedChallenge())
        precondition(server.failure == nil, server.failure ?? "Unexpected control-port failure")

        monitor.stop()

        precondition(!monitor.subscriptionActiveSnapshot())
        precondition(monitor.sourcesSnapshot().isEmpty)

        monitor.start(for: proxy)

        precondition(
            server.waitForSubscription(timeout: 5),
            "Tor resubscription timed out"
        )

        let restartDeadline = Date().addingTimeInterval(5)

        while monitor.sourcesSnapshot()["41"] == nil
            && Date() < restartDeadline
        {
            Thread.sleep(forTimeInterval: 0.01)
        }

        precondition(monitor.subscriptionActiveSnapshot())
        precondition(monitor.sourcesSnapshot()["41"] == sourceAddress)

        monitor.stop()

        precondition(!monitor.subscriptionActiveSnapshot())
        precondition(monitor.sourcesSnapshot().isEmpty)

        server.stop()

        try checkPartialResponses(cookie: cookie, cookieURL: cookieURL)
        try checkEventBuffer(cookie: cookie, cookieURL: cookieURL)
        try checkAutomaticRecovery(cookie: cookie, cookieURL: cookieURL)
        try checkCommandDeadline(cookie: cookie, cookieURL: cookieURL)
        try checkStreamLimit(cookie: cookie, cookieURL: cookieURL)

        print("CoreGuard Tor restart checks passed.")
        print("CoreGuard Tor ControlPort integration checks passed.")
    }

    private static func checkCommandDeadline(cookie: Data, cookieURL: URL) throws {
        let server = try FakeTorControlPort(cookie: cookie, cookieFilePath: cookieURL.path)
        defer { server.stop() }
        let connection = try TorControlConnection(host: "127.0.0.1", port: server.port)
        precondition(connection.authenticate(cookieFilePath: cookieURL.path))
        let start = DispatchTime.now().uptimeNanoseconds
        do {
            _ = try connection.getInfo("test-slow-reply")
            preconditionFailure("Slow reply exceeded the command deadline")
        } catch {
            precondition(String(describing: error) == "readTimedOut")
        }
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        precondition(elapsed >= 4_900_000_000 && elapsed < 7_000_000_000)
    }

    private static func checkStreamLimit(cookie: Data, cookieURL: URL) throws {
        let server = try FakeTorControlPort(cookie: cookie, cookieFilePath: cookieURL.path)
        server.enableStreamFlood()
        let monitor = CoreGuardTorStreamEventMonitor(
            settings: CoreGuardTorControlSettings(
                host: "127.0.0.1", port: server.port, cookieFilePath: cookieURL.path))
        defer {
            monitor.stop()
            server.stop()
        }
        monitor.start(for: "127.0.0.1:9050")
        precondition(server.waitForSubscription(timeout: 5))
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            let sources = monitor.sourcesSnapshot()
            precondition(sources.count <= 4_096)
            if sources["4097"] != nil {
                precondition(sources["1"] == nil)
                return
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
        preconditionFailure("Stream limit test did not receive the final event")
    }

    private static func checkAutomaticRecovery(
        cookie: Data,
        cookieURL: URL
    ) throws {
        let server = try FakeTorControlPort(
            cookie: cookie,
            cookieFilePath: cookieURL.path
        )

        server.enableRecoveryTest()

        let monitor = CoreGuardTorStreamEventMonitor(
            settings: CoreGuardTorControlSettings(
                host: "127.0.0.1",
                port: server.port,
                cookieFilePath: cookieURL.path
            )
        )

        defer {
            monitor.stop()
            server.interruptSubscription()
            server.stop()
        }

        func waitUntil(
            timeout: TimeInterval = 5,
            condition: () -> Bool
        ) -> Bool {
            let deadline = Date().addingTimeInterval(timeout)

            while Date() < deadline {
                if condition() { return true }
                Thread.sleep(forTimeInterval: 0.01)
            }

            return condition()
        }

        monitor.start(for: "127.0.0.1:9050")

        precondition(server.waitForSubscription(timeout: 5))

        precondition(
            waitUntil {
                monitor.subscriptionActiveSnapshot()
                    && monitor.sourcesSnapshot()["41"] == "127.0.0.1:41000"
            }, "Initial subscription was not established")

        server.rejectInfoCommand("GETINFO net/listeners/socks")
        server.interruptSubscription()

        precondition(
            waitUntil {
                !monitor.subscriptionActiveSnapshot()
                    && monitor.sourcesSnapshot().isEmpty
            }, "Stale stream data survived the interruption")

        print("CoreGuard interrupted subscription cleanup checks passed.")

        server.rejectInfoCommand(nil)

        // No manual monitor restart is performed.
        precondition(
            server.waitForSubscription(timeout: 8),
            "Automatic resubscription timed out"
        )

        precondition(
            waitUntil {
                monitor.subscriptionActiveSnapshot()
                    && monitor.sourcesSnapshot()["42"] == "127.0.0.1:42000"
            }, "New stream data was not recorded after recovery")

        precondition(monitor.sourcesSnapshot()["41"] == nil)
        precondition(server.failure == nil)

        monitor.stop()

        precondition(!monitor.subscriptionActiveSnapshot())
        precondition(monitor.sourcesSnapshot().isEmpty)

        print("CoreGuard automatic Tor resubscription checks passed.")
    }

    private static func checkPartialResponses(
        cookie: Data,
        cookieURL: URL
    ) throws {
        let server = try FakeTorControlPort(
            cookie: cookie, cookieFilePath: cookieURL.path)
        defer { server.stop() }

        let settings = CoreGuardTorControlSettings(
            host: "127.0.0.1",
            port: server.port,
            cookieFilePath: cookieURL.path
        )

        let inspector = CoreGuardTorPeerInspector(settings: settings)
        let proxy = "127.0.0.1:9050"

        func checkRecovery() {
            server.timeoutInfoCommand(nil)
            let result = inspector.inspect(for: proxy)
            precondition(result.status == .available)
            precondition(result.streams?.count == 1)
            precondition(result.bootstrapProgress == 100)
            precondition(result.circuitEstablished == true)
            precondition(server.failure == nil)
        }

        for scenario in ["line", "multiline", "data"] {
            let command = "test-partial-" + scenario
            server.timeoutInfoCommand("GETINFO " + command)

            do {
                let connection = try TorControlConnection(
                    host: "127.0.0.1", port: server.port)
                precondition(
                    connection.authenticate(cookieFilePath: cookieURL.path))

                do {
                    _ = try connection.getInfo(command)
                    preconditionFailure("Incomplete response accepted")
                } catch {
                    precondition(String(describing: error) == "readTimedOut")
                }
            }

            checkRecovery()
            print("Partial response timeout passed: " + scenario)
        }

        server.timeoutInfoCommand("GETINFO net/listeners/socks")
        let listener = inspector.inspect(for: proxy)
        precondition(listener.status == .listenerDataUnavailable)
        precondition(listener.streams == nil)
        precondition(listener.bootstrapProgress == nil)
        precondition(listener.circuitEstablished == nil)
        checkRecovery()
        print("Partial listener response recovery passed.")

        server.timeoutInfoCommand("GETINFO stream-status")
        let streams = inspector.inspect(for: proxy)
        precondition(streams.status == .streamDataUnavailable)
        precondition(streams.streams == nil)
        precondition(streams.bootstrapProgress == nil)
        precondition(streams.circuitEstablished == nil)
        checkRecovery()
        print("Partial stream response recovery passed.")

        server.timeoutInfoCommand(
            "GETINFO status/bootstrap-phase status/circuit-established")
        let diagnostics = inspector.inspect(for: proxy)
        precondition(diagnostics.status == .available)
        precondition(diagnostics.streams?.count == 1)
        precondition(diagnostics.bootstrapProgress == nil)
        precondition(diagnostics.circuitEstablished == nil)
        checkRecovery()
        print("Partial diagnostic response recovery passed.")

        precondition(server.failure == nil)
        print("CoreGuard partial response regression checks passed.")
    }

    private static func checkEventBuffer(cookie: Data, cookieURL: URL) throws {
        let server = try FakeTorControlPort(
            cookie: cookie, cookieFilePath: cookieURL.path
        )
        defer { server.stop() }

        let scenarios: [(count: Int, bytes: Int, accepted: Bool)] = [
            (1_024, 64, true),
            (1_025, 64, false),
            (512, 1_024, true),
            (513, 1_024, false),
        ]

        for scenario in scenarios {
            let connection = try TorControlConnection(
                host: "127.0.0.1", port: server.port
            )

            precondition(
                connection.authenticate(cookieFilePath: cookieURL.path)
            )

            let command = "test-events-\(scenario.count)-\(scenario.bytes)"

            if scenario.accepted {
                _ = try connection.getInfo(command)

                for _ in 0..<scenario.count {
                    let event = try connection.readNextEventLine()
                    precondition(event?.utf8.count == scenario.bytes)
                    precondition(event?.hasPrefix("650 ") == true)
                }

                // Refill the same connection after draining its buffer.
                _ = try connection.getInfo(command)

                for _ in 0..<scenario.count {
                    let event = try connection.readNextEventLine()
                    precondition(event?.utf8.count == scenario.bytes)
                }
            } else {
                do {
                    _ = try connection.getInfo(command)
                    preconditionFailure("Excessive event buffer was accepted")
                } catch {
                    precondition(
                        String(describing: error) == "replyTooLarge",
                        "Unexpected error: \(error)"
                    )
                }
            }
        }

        precondition(server.failure == nil)
        print("CoreGuard Tor event buffer boundary checks passed.")
    }
}
