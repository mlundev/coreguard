import CryptoKit
import Darwin
import Foundation
import os

final class FakeTorControlPort: Sendable {
    private static let serverToControllerKey =
        Data("Tor safe cookie authentication server-to-controller hash".utf8)
    private static let controllerToServerKey =
        Data("Tor safe cookie authentication controller-to-server hash".utf8)

    private let cookie: Data
    private let cookieFilePath: String
    private let listener: Int32
    private struct State: Sendable {
        var isStopped = false
        var nextNonceSeed: UInt8 = 0
        var storedFailure: String?
        var rejectedInfoCommand: String?
        var partialInfoCommand: String?
        var recoveryTestEnabled = false
        var streamFloodEnabled = false
        var subscriptionCount = 0
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let challengeDeclined = DispatchSemaphore(value: 0)

    func waitForDeclinedChallenge() -> Bool {
        challengeDeclined.wait(timeout: .now() + 2) == .success
    }

    private let disconnectSubscription = DispatchSemaphore(value: 0)
    private let subscribed = DispatchSemaphore(value: 0)
    private let streamStatusRead = DispatchSemaphore(value: 0)

    let port: Int

    var failure: String? {
        state.withLock { $0.storedFailure }
    }

    init(cookie: Data, cookieFilePath: String) throws {
        self.cookie = cookie
        self.cookieFilePath = cookieFilePath

        let descriptor = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw FakeTorControlFailure.socketCreation }
        var reuseAddress: Int32 = 1
        _ = Darwin.setsockopt(
            descriptor,
            SOL_SOCKET,
            SO_REUSEADDR,
            &reuseAddress,
            socklen_t(MemoryLayout<Int32>.size)
        )

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        guard inet_pton(AF_INET, "127.0.0.1", &address.sin_addr) == 1 else {
            Darwin.close(descriptor)
            throw FakeTorControlFailure.addressSetup
        }
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                Darwin.bind(descriptor, socketAddress, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else {
            let error = errno
            Darwin.close(descriptor)
            throw FakeTorControlFailure.listenSetup(error)
        }
        guard Darwin.listen(descriptor, 4) == 0 else {
            let error = errno
            Darwin.close(descriptor)
            throw FakeTorControlFailure.listenSetup(error)
        }

        var actualAddress = sockaddr_in()
        var addressLength = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &actualAddress) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                Darwin.getsockname(descriptor, socketAddress, &addressLength)
            }
        }
        guard named == 0 else {
            Darwin.close(descriptor)
            throw FakeTorControlFailure.addressLookup
        }

        listener = descriptor
        port = Int(UInt16(bigEndian: actualAddress.sin_port))
        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.acceptConnections()
        }
    }

    func enableStreamFlood() {
        state.withLock { $0.streamFloodEnabled = true }
    }

    private func shouldFloodStreams() -> Bool {
        state.withLock { $0.streamFloodEnabled }
    }

    func enableRecoveryTest() {
        state.withLock { $0.recoveryTestEnabled = true }
    }

    func interruptSubscription() {
        disconnectSubscription.signal()
    }

    private func subscriptionNumber() -> Int? {
        state.withLock {
            guard $0.recoveryTestEnabled else { return nil }
            $0.subscriptionCount += 1
            return $0.subscriptionCount
        }
    }

    func rejectInfoCommand(_ command: String?) {
        state.withLock { $0.rejectedInfoCommand = command }
    }

    func timeoutInfoCommand(_ command: String?) {
        state.withLock { $0.partialInfoCommand = command }
    }

    private func shouldTimeout(_ command: String) -> Bool {
        state.withLock { $0.partialInfoCommand == command }
    }

    private func shouldReject(_ command: String) -> Bool {
        state.withLock { $0.rejectedInfoCommand == command }
    }

    func waitForSubscription(timeout: TimeInterval) -> Bool {
        subscribed.wait(timeout: .now() + timeout) == .success
    }

    func waitForStreamStatus(timeout: TimeInterval) -> Bool {
        streamStatusRead.wait(timeout: .now() + timeout) == .success
    }

    func stop() {
        let shouldClose = state.withLock {
            if $0.isStopped { return false }
            $0.isStopped = true
            return true
        }
        guard shouldClose else { return }
        _ = Darwin.shutdown(listener, SHUT_RDWR)
        Darwin.close(listener)
    }

    private func acceptConnections() {
        while !stopped() {
            let client = Darwin.accept(listener, nil, nil)
            guard client >= 0 else {
                if errno == EINTR { continue }
                if stopped() { return }
                setFailure("accept failed with errno \(errno)")
                return
            }

            var noSignal: Int32 = 1
            _ = Darwin.setsockopt(
                client,
                SOL_SOCKET,
                SO_NOSIGPIPE,
                &noSignal,
                socklen_t(MemoryLayout<Int32>.size)
            )
            var timeout = timeval(tv_sec: 5, tv_usec: 0)
            _ = Darwin.setsockopt(
                client,
                SOL_SOCKET,
                SO_RCVTIMEO,
                &timeout,
                socklen_t(MemoryLayout<timeval>.size)
            )
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let self else {
                    Darwin.close(client)
                    return
                }
                self.serve(client)
            }
        }
    }

    private func serve(_ client: Int32) {
        defer { Darwin.close(client) }
        guard authenticate(client) else { return }

        var infoCommandRejected = false

        while let command = readLine(from: client) {
            if infoCommandRejected {
                setFailure("Unexpected follow-up command after rejected GETINFO")
                return
            }

            if shouldTimeout(command) {
                let response: String
                switch command {
                case "GETINFO test-partial-line":
                    response = "250-test=part"
                case "GETINFO test-partial-multiline":
                    response = "250-test=value\r\n"
                case "GETINFO test-partial-data":
                    response = "250+test=\r\npartial data\r\n"
                case "GETINFO net/listeners/socks":
                    response = "250-net/listeners/socks="
                case "GETINFO stream-status":
                    response = "250+stream-status=\r\n41 SUCCEEDED 7 peer.onion:8333\r\n"
                case "GETINFO status/bootstrap-phase status/circuit-established":
                    response = "250-status/bootstrap-phase=NOTICE BOOTSTRAP PROGRESS=100\r\n"
                default:
                    setFailure("Unexpected timeout test command")
                    return
                }

                guard send(response, to: client) else { return }

                if readLine(from: client) != nil {
                    setFailure("Follow-up command after partial response")
                }
                return
            }

            if shouldReject(command) {
                infoCommandRejected = true
                guard send("551 Temporary test failure\r\n", to: client)
                else { return }
                continue
            }

            switch command {
            case "GETINFO net/listeners/socks":
                guard
                    send(
                        "250-net/listeners/socks=\"127.0.0.1:9050\"\r\n250 OK\r\n", to: client)
                else { return }
            case "GETINFO status/bootstrap-phase status/circuit-established":
                guard
                    send(
                        "250-status/bootstrap-phase=NOTICE BOOTSTRAP PROGRESS=100 TAG=done SUMMARY=\"Done\"\r\n"
                            + "250-status/circuit-established=1\r\n250 OK\r\n",
                        to: client
                    )
                else { return }
            case "GETINFO stream-status":
                streamStatusRead.signal()
                guard
                    send(
                        "250+stream-status=\r\n41 SUCCEEDED 7 peer.onion:8333\r\n.\r\n250 OK\r\n",
                        to: client
                    )
                else { return }
            case "GETINFO test-framing":
                guard send("250+test=\r\n..escaped\r\n.\r", to: client),
                    send("\n250 OK\r\n650 STREAM 99 CLOSED 0 example:1\r\n", to: client)
                else { return }
            case "GETINFO test-mixed-codes":
                guard send("551-error\r\n250 OK\r\n", to: client) else { return }
            case "GETINFO test-long-line":
                guard send("250 " + String(repeating: "a", count: 16_384) + "\r\n", to: client)
                else { return }
            case "GETINFO test-slow-reply":
                for _ in 0..<12 {
                    guard send("250-test=value\r\n", to: client) else { return }
                    Thread.sleep(forTimeInterval: 0.6)
                }
                guard send("250 OK\r\n", to: client) else { return }
            case "SETEVENTS STREAM":
                if let number = subscriptionNumber() {
                    guard send("250 OK\r\n", to: client)
                    else { return }

                    subscribed.signal()

                    let streamID = number == 1 ? 41 : 42
                    let sourcePort = number == 1 ? 41000 : 42000

                    guard
                        send(
                            "650 STREAM \(streamID) NEW 0 peer.onion:8333 "
                                + "SOURCE_ADDR=127.0.0.1:\(sourcePort)\r\n",
                            to: client
                        )
                    else { return }

                    if number == 1 {
                        if disconnectSubscription.wait(
                            timeout: .now() + 10
                        ) != .success {
                            setFailure("Recovery test interruption timed out")
                        }

                        return
                    }

                    continue
                }

                guard send("250 OK\r\n", to: client) else { return }
                subscribed.signal()
                if shouldFloodStreams() {
                    for id in 1...4_097 {
                        let event =
                            "650 STREAM \(id) NEW 0 peer.onion:8333 "
                            + "SOURCE_ADDR=127.0.0.1:41000\r\n"
                        guard send(event, to: client) else { return }
                    }
                    continue
                }
                guard
                    send(
                        "650 STREAM 41 NEW 0 peer.onion:8333 SOURCE_ADDR=127.0.0.1:41000\r\n",
                        to: client
                    )
                else { return }
            case let value where value.hasPrefix("GETINFO test-events-"):
                let fields = value.split(separator: "-")

                guard fields.count == 4,
                    let count = Int(fields[2]),
                    let bytes = Int(fields[3]),
                    (1...1_025).contains(count),
                    (4...1_024).contains(bytes)
                else {
                    setFailure("Invalid event buffer test request")
                    return
                }

                let event =
                    "650 "
                    + String(repeating: "X", count: bytes - 4)
                    + "\r\n"

                let response =
                    String(repeating: event, count: count)
                    + "250 OK\r\n"

                guard send(response, to: client) else { return }

            default:
                setFailure("unexpected Tor control command: \(command)")
                _ = send("552 Unrecognized command\r\n", to: client)
                return
            }
        }
    }

    private func authenticate(_ client: Int32) -> Bool {
        guard readLine(from: client) == "PROTOCOLINFO 1" else {
            setFailure("expected PROTOCOLINFO 1")
            return false
        }
        guard
            send(
                "250-AUTH METHODS=SAFECOOKIE COOKIEFILE=\"\(cookieFilePath)\"\r\n"
                    + "250-VERSION Tor=\"0.4.9.17\"\r\n250 OK\r\n",
                to: client
            )
        else { return false }
        // A cookie path mismatch should close the connection before AUTHCHALLENGE.
        guard let challengeCommand = readLine(from: client) else {
            challengeDeclined.signal()
            return false
        }
        guard challengeCommand.hasPrefix("AUTHCHALLENGE SAFECOOKIE "),
            let clientNonce = Data(
                testHexadecimal: String(
                    challengeCommand.dropFirst(
                        "AUTHCHALLENGE SAFECOOKIE ".count))),
            clientNonce.count == 32
        else {
            setFailure("invalid SAFECOOKIE challenge request")
            return false
        }

        let serverNonce = makeServerNonce()
        let message = cookie + clientNonce + serverNonce
        let serverHash = Data(
            HMAC<SHA256>.authenticationCode(
                for: message,
                using: SymmetricKey(data: Self.serverToControllerKey)
            ))
        guard
            send(
                "250 AUTHCHALLENGE SERVERHASH=\(serverHash.testHexadecimal) "
                    + "SERVERNONCE=\(serverNonce.testHexadecimal)\r\n",
                to: client
            ),
            let authenticationCommand = readLine(from: client),
            authenticationCommand.hasPrefix("AUTHENTICATE "),
            let clientHash = Data(
                testHexadecimal: String(
                    authenticationCommand.dropFirst(
                        "AUTHENTICATE ".count)))
        else {
            setFailure("invalid SAFECOOKIE authentication request")
            return false
        }

        let expectedClientHash = Data(
            HMAC<SHA256>.authenticationCode(
                for: message,
                using: SymmetricKey(data: Self.controllerToServerKey)
            ))
        guard clientHash == expectedClientHash else {
            setFailure("SAFECOOKIE client authentication hash did not match")
            _ = send("515 Authentication failed\r\n", to: client)
            return false
        }
        return send("250 OK\r\n", to: client)
    }

    private func makeServerNonce() -> Data {
        let seed = state.withLock {
            let seed = $0.nextNonceSeed
            $0.nextNonceSeed &+= 1
            return seed
        }
        return Data((0..<32).map { UInt8(truncatingIfNeeded: Int(seed) + $0 * 7) })
    }

    private func readLine(from descriptor: Int32) -> String? {
        var bytes: [UInt8] = []
        while bytes.count < 4_096 {
            var byte: UInt8 = 0
            let received = Darwin.recv(descriptor, &byte, 1, 0)
            if received == 1 {
                if byte == 0x0A {
                    if bytes.last == 0x0D { bytes.removeLast() }
                    return String(decoding: bytes, as: UTF8.self)
                }
                bytes.append(byte)
            } else if received < 0 && errno == EINTR {
                continue
            } else {
                return nil
            }
        }
        setFailure("client control line exceeded the test limit")
        return nil
    }

    private func send(_ string: String, to descriptor: Int32) -> Bool {
        let bytes = Array(string.utf8)
        return bytes.withUnsafeBytes { buffer in
            guard let baseAddress = buffer.baseAddress else { return false }
            var sent = 0
            while sent < buffer.count {
                let count = Darwin.send(
                    descriptor,
                    baseAddress.advanced(by: sent),
                    buffer.count - sent,
                    0
                )
                if count > 0 {
                    sent += count
                } else if count == 0 || errno != EINTR {
                    return false
                }
            }
            return true
        }
    }

    private func stopped() -> Bool {
        state.withLock { $0.isStopped }
    }

    private func setFailure(_ message: String) {
        state.withLock { if $0.storedFailure == nil { $0.storedFailure = message } }
    }
}

private enum FakeTorControlFailure: Error {
    case socketCreation
    case addressSetup
    case listenSetup(Int32)
    case addressLookup
}

extension Data {
    init?(testHexadecimal string: String) {
        guard string.count.isMultiple(of: 2) else { return nil }
        var bytes: [UInt8] = []
        var index = string.startIndex
        while index < string.endIndex {
            let end = string.index(index, offsetBy: 2)
            guard let byte = UInt8(string[index..<end], radix: 16) else { return nil }
            bytes.append(byte)
            index = end
        }
        self.init(bytes)
    }

    var testHexadecimal: String {
        map { String(format: "%02x", $0) }.joined()
    }
}
