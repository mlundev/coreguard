import CryptoKit
import Darwin
import Foundation
import os

enum CoreGuardTorCookie {
    static func read(path: String) throws -> Data {
        try CookieFile.read(URL(filePath: path), limit: 33)
    }
}

struct CoreGuardTorControlSettings: Sendable, Equatable {
    let host: String
    let port: Int
    let cookieFilePath: String

    static func defaults(homeDirectory: String = NSHomeDirectory()) -> CoreGuardTorControlSettings {
        CoreGuardTorControlSettings(
            host: "127.0.0.1",
            port: 9051,
            cookieFilePath: (homeDirectory as NSString)
                .appendingPathComponent(".tor/control_auth_cookie")
        )
    }
}

struct CoreGuardTorStream: Sendable, Equatable {
    let id: String
    let status: String
    let circuitID: String
    let target: String
    let sourceAddress: String?

    init(
        id: String,
        status: String,
        circuitID: String,
        target: String,
        sourceAddress: String? = nil
    ) {
        self.id = id
        self.status = status
        self.circuitID = circuitID
        self.target = target
        self.sourceAddress = sourceAddress
    }

    var hasActiveCircuit: Bool {
        status == "SUCCEEDED" && (UInt64(circuitID) ?? 0) > 0
    }
}

enum CoreGuardTorControlStatus: Sendable, Equatable {
    case notConfigured
    case unsupportedProxy
    case controlPortUnavailable
    case cookieNotSelected
    case cookieUnreadable
    case invalidCookieFormat
    case authenticationFailed
    case socksListenerMismatch
    case listenerDataUnavailable
    case streamDataUnavailable
    case authenticated
    case available

    var localizationKey: String {
        switch self {
        case .notConfigured: "Not configured"
        case .unsupportedProxy: "Unsupported proxy"
        case .controlPortUnavailable: "ControlPort unavailable"
        case .cookieNotSelected: "Cookie not selected"
        case .cookieUnreadable: "Cookie unreadable"
        case .invalidCookieFormat: "Invalid cookie format"
        case .authenticationFailed: "Cookie authentication failed"
        case .socksListenerMismatch: "SOCKS listener mismatch"
        case .listenerDataUnavailable: "Unavailable"
        case .streamDataUnavailable: "Stream data unavailable"
        case .authenticated: "Connected"
        case .available: "Connected"
        }
    }
}

struct CoreGuardTorInspection: Sendable {
    let status: CoreGuardTorControlStatus
    let streams: [CoreGuardTorStream]?
    let bootstrapProgress: Int?
    let circuitEstablished: Bool?

    init(
        status: CoreGuardTorControlStatus,
        streams: [CoreGuardTorStream]?,
        bootstrapProgress: Int? = nil,
        circuitEstablished: Bool? = nil
    ) {
        self.status = status
        self.streams = streams
        self.bootstrapProgress = bootstrapProgress
        self.circuitEstablished = circuitEstablished
    }
}

struct CoreGuardTorPeerInspector: Sendable {
    let settings: CoreGuardTorControlSettings

    /// Reads active stream status through SAFECOOKIE and read-only GETINFO commands.
    func activeStreams(
        for socksProxy: String?, sourceAddressesByStreamID: [String: String] = [:]
    ) -> [CoreGuardTorStream]? {
        inspect(for: socksProxy, sourceAddressesByStreamID: sourceAddressesByStreamID).streams
    }

    func inspectControl() -> CoreGuardTorInspection {
        inspect(for: nil, allowMissingProxy: true)
    }

    func inspect(
        for socksProxy: String?,
        sourceAddressesByStreamID: [String: String] = [:],
        allowMissingProxy: Bool = false
    ) -> CoreGuardTorInspection {
        let expectedListener = Self.normalizedEndpoint(socksProxy)

        if !allowMissingProxy {
            guard let socksProxy, !socksProxy.isEmpty else {
                return CoreGuardTorInspection(status: .notConfigured, streams: nil)
            }

            guard expectedListener != nil else {
                return CoreGuardTorInspection(status: .unsupportedProxy, streams: nil)
            }
        }

        guard !settings.cookieFilePath.isEmpty else {
            return CoreGuardTorInspection(status: .cookieNotSelected, streams: nil)
        }

        guard
            let cookie = try? CoreGuardTorCookie.read(path: settings.cookieFilePath)
        else {
            return CoreGuardTorInspection(status: .cookieUnreadable, streams: nil)
        }

        guard cookie.count == 32 else {
            return CoreGuardTorInspection(status: .invalidCookieFormat, streams: nil)
        }

        guard let connection = try? TorControlConnection(host: settings.host, port: settings.port)
        else {
            return CoreGuardTorInspection(status: .controlPortUnavailable, streams: nil)
        }

        guard connection.authenticate(cookieFilePath: settings.cookieFilePath, cookie: cookie)
        else {
            return CoreGuardTorInspection(status: .authenticationFailed, streams: nil)
        }

        func inspection(
            status: CoreGuardTorControlStatus,
            streams: [CoreGuardTorStream]? = nil
        ) -> CoreGuardTorInspection {
            let reply = try? connection.getInfo(
                "status/bootstrap-phase status/circuit-established"
            )
            let lines = reply?.lines ?? []

            return CoreGuardTorInspection(
                status: status,
                streams: streams,
                bootstrapProgress: Self.parseBootstrapProgress(lines),
                circuitEstablished: Self.parseCircuitEstablished(lines)
            )
        }

        guard let expectedListener else {
            return inspection(status: .authenticated)
        }

        guard let listenerReply = try? connection.getInfo("net/listeners/socks") else {
            return CoreGuardTorInspection(status: .listenerDataUnavailable, streams: nil)
        }
        guard
            Self.quotedValues(for: "net/listeners/socks", in: listenerReply.lines)
                .contains(expectedListener)
        else {
            return inspection(status: .socksListenerMismatch)
        }
        guard let streamReply = try? connection.getInfo("stream-status") else {
            return CoreGuardTorInspection(status: .streamDataUnavailable, streams: nil)
        }

        return inspection(
            status: .available,
            streams: Self.parseStreams(
                streamReply.dataLines, sourceAddressesByStreamID: sourceAddressesByStreamID
            )
        )
    }

    static func parseBootstrapProgress(_ lines: [String]) -> Int? {
        let prefix = "250-status/bootstrap-phase="
        guard let line = lines.first(where: { $0.hasPrefix(prefix) }),
            let field = line.dropFirst(prefix.count)
                .split(separator: " ")
                .first(where: { $0.hasPrefix("PROGRESS=") }),
            let progress = Int(field.dropFirst("PROGRESS=".count)),
            (0...100).contains(progress)
        else { return nil }

        return progress
    }

    static func parseCircuitEstablished(_ lines: [String]) -> Bool? {
        let prefix = "250-status/circuit-established="
        guard let line = lines.first(where: { $0.hasPrefix(prefix) })
        else { return nil }

        switch line.dropFirst(prefix.count) {
        case "1": return true
        case "0": return false
        default: return nil
        }
    }

    static func parseStreams(
        _ lines: [String], sourceAddressesByStreamID: [String: String] = [:]
    ) -> [CoreGuardTorStream] {
        lines.compactMap { line in
            let fields = line.split(separator: " ", maxSplits: 3).map(String.init)
            guard fields.count == 4,
                !fields[0].isEmpty,
                !fields[1].isEmpty,
                !fields[2].isEmpty,
                !fields[3].isEmpty
            else { return nil }
            return CoreGuardTorStream(
                id: fields[0],
                status: fields[1],
                circuitID: fields[2],
                target: fields[3],
                sourceAddress: sourceAddressesByStreamID[fields[0]]
            )
        }
    }

    static func normalizedEndpoint(_ value: String?) -> String? {
        LoopbackEndpoint(value)?.normalized
    }

    fileprivate static func quotedValues(for key: String, in lines: [String]) -> [String] {
        let prefix = "250-\(key)="
        guard let line = lines.first(where: { $0.hasPrefix(prefix) }) else { return [] }
        return TorControlString.quotedValues(String(line.dropFirst(prefix.count)))
    }
}

struct CoreGuardTorStreamEvent: Sendable, Equatable {
    let id: String
    let status: String
    let circuitID: String
    let target: String
    let sourceAddress: String?

    static func parse(_ line: String) -> CoreGuardTorStreamEvent? {
        let fields = line.split(separator: " ").map(String.init)
        guard fields.count >= 6,
            fields[0] == "650",
            fields[1] == "STREAM",
            !fields[2].isEmpty,
            !fields[3].isEmpty,
            !fields[4].isEmpty,
            !fields[5].isEmpty
        else { return nil }
        let sourceAddress = fields.dropFirst(6).first { $0.hasPrefix("SOURCE_ADDR=") }
            .map { String($0.dropFirst("SOURCE_ADDR=".count)) }
        return CoreGuardTorStreamEvent(
            id: fields[2],
            status: fields[3],
            circuitID: fields[4],
            target: fields[5],
            sourceAddress: sourceAddress
        )
    }
}

protocol CoreGuardTorStreamEventMonitoring: Sendable {
    func start(for socksProxy: String?)
    func sourcesSnapshot() -> [String: String]
    func stop()
}

final class CoreGuardTorStreamEventMonitor: CoreGuardTorStreamEventMonitoring {
    private let worker: StreamWorker

    init(settings: CoreGuardTorControlSettings) {
        worker = StreamWorker(settings: settings)
    }

    deinit { worker.stop() }

    func start(for socksProxy: String?) { worker.start(for: socksProxy) }
    func stop() { worker.stop() }
    func sourcesSnapshot() -> [String: String] { worker.sourcesSnapshot() }
    func subscriptionActiveSnapshot() -> Bool { worker.subscriptionActiveSnapshot() }
}

// A blocking read may retain the worker until its deadline. Dropping the owner
// invalidates the generation immediately and prevents the next reconnect.
private final class StreamWorker: Sendable {
    private struct State: Sendable {
        var listener: String?
        var generation: UInt64 = 0
        var subscribed = false
        var sources: [String: String] = [:]
    }

    private let settings: CoreGuardTorControlSettings
    private let state = OSAllocatedUnfairLock(initialState: State())
    private static let maximumTrackedStreams = 4_096

    init(settings: CoreGuardTorControlSettings) {
        self.settings = settings
    }

    func start(for socksProxy: String?) {
        let listener =
            settings.cookieFilePath.isEmpty
            ? nil : CoreGuardTorPeerInspector.normalizedEndpoint(socksProxy)
        let token = state.withLock { state -> UInt64? in
            guard listener == nil || !Task.isCancelled, state.listener != listener else {
                return nil
            }
            state = State(listener: listener, generation: state.generation &+ 1)
            return state.generation
        }
        guard let token, let listener else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.run(listener: listener, generation: token)
        }
    }

    func stop() { start(for: nil) }

    func sourcesSnapshot() -> [String: String] {
        state.withLock { $0.sources }
    }

    func subscriptionActiveSnapshot() -> Bool {
        state.withLock { $0.subscribed }
    }

    private func isCurrent(_ token: UInt64) -> Bool {
        state.withLock { $0.generation == token && $0.listener != nil }
    }

    private func run(listener: String, generation token: UInt64) {
        while isCurrent(token) {
            do {
                let connection = try TorControlConnection(
                    host: settings.host, port: settings.port
                )

                guard isCurrent(token),
                    connection.authenticate(
                        cookieFilePath: settings.cookieFilePath
                    )
                else { throw TorControlError.socketUnavailable }

                guard isCurrent(token) else { return }
                let reply = try connection.getInfo("net/listeners/socks")

                guard
                    CoreGuardTorPeerInspector.quotedValues(
                        for: "net/listeners/socks", in: reply.lines
                    ).contains(listener)
                else { throw TorControlError.commandFailed }

                guard isCurrent(token) else { return }

                try connection.subscribeToStreamEvents()
                state.withLock { if $0.generation == token { $0.subscribed = true } }

                while isCurrent(token) {
                    guard let line = try connection.readNextEventLine()
                    else { continue }

                    guard let event = CoreGuardTorStreamEvent.parse(line)
                    else { continue }

                    record(event, generation: token)
                }
            } catch {
                state.withLock {
                    guard $0.generation == token else { return }
                    $0.subscribed = false
                    $0.sources.removeAll(keepingCapacity: true)
                }
                guard isCurrent(token) else { return }
                Thread.sleep(forTimeInterval: 1)
            }
        }
    }

    private func record(
        _ event: CoreGuardTorStreamEvent,
        generation token: UInt64
    ) {
        let source = CoreGuardTorPeerInspector.normalizedEndpoint(event.sourceAddress)
        state.withLock { state in
            guard state.generation == token else { return }
            if event.status == "CLOSED" || event.status == "FAILED" {
                state.sources.removeValue(forKey: event.id)
            } else if let source {
                if state.sources[event.id] == nil, state.sources.count >= Self.maximumTrackedStreams
                {
                    state.sources.removeAll(keepingCapacity: true)
                }
                state.sources[event.id] = source
            } else if event.status == "NEW" || event.sourceAddress != nil {
                state.sources.removeValue(forKey: event.id)
            }
        }
    }
}

struct TorControlReply {
    let code: Int
    let lines: [String]
    let dataLines: [String]
}

final class TorControlConnection {
    private static let maximumReplyBytes = 512 * 1_024
    private static let maximumLineBytes = 16_384
    private static let maximumPendingEvents = 1_024
    private static let maximumPendingEventBytes = 512 * 1_024
    private let descriptor: Int32
    private var pendingEvents: ArraySlice<String> = []
    private var pendingEventBytes = 0
    private var bufferedLineBytes: [UInt8] = []
    private var input = [UInt8](repeating: 0, count: 8_192)
    private var unread = 0..<0

    init(host: String, port: Int) throws {
        guard let endpoint = LoopbackEndpoint(host: host, port: port) else {
            throw TorControlError.invalidEndpoint
        }
        guard
            let socket = endpoint.connect(
                deadline: DispatchTime.now().uptimeNanoseconds + 2_000_000_000)
        else { throw TorControlError.socketUnavailable }
        descriptor = socket
    }

    deinit {
        Darwin.close(descriptor)
    }

    func authenticate(cookieFilePath: String) -> Bool {
        guard let cookie = try? CoreGuardTorCookie.read(path: cookieFilePath) else { return false }
        return authenticate(cookieFilePath: cookieFilePath, cookie: cookie)
    }

    static func offersSafeCookie(_ line: String) -> Bool {
        let fields = line.split(separator: " ", maxSplits: 2)
        guard fields.count == 3, fields[0] == "250-AUTH", fields[1].hasPrefix("METHODS="),
            fields[2].hasPrefix("COOKIEFILE=")
        else { return false }
        return fields[1].dropFirst("METHODS=".count).split(separator: ",").contains("SAFECOOKIE")
    }

    fileprivate func authenticate(cookieFilePath: String, cookie: Data) -> Bool {
        do {
            let protocolInfo = try sendCommand("PROTOCOLINFO 1")
            guard protocolInfo.code == 250,
                let authLine = protocolInfo.lines.first(where: { $0.hasPrefix("250-AUTH ") }),
                Self.offersSafeCookie(authLine),
                let reportedPath = TorControlString.quotedValue(after: "COOKIEFILE=", in: authLine),
                URL(fileURLWithPath: reportedPath).standardizedFileURL.path
                    == URL(fileURLWithPath: cookieFilePath).standardizedFileURL.path,
                cookie.count == 32
            else { return false }

            let clientNonce = Self.randomBytes(count: 32)
            guard
                let challenge = try? sendCommand(
                    "AUTHCHALLENGE SAFECOOKIE \(Self.hex(clientNonce))"
                ), challenge.code == 250,
                let serverHashHex = Self.value(named: "SERVERHASH", in: challenge.lines),
                let serverNonceHex = Self.value(named: "SERVERNONCE", in: challenge.lines),
                serverHashHex.utf8.count == 64, serverNonceHex.utf8.count == 64,
                let serverHash = Data(hexadecimal: serverHashHex),
                let serverNonce = Data(hexadecimal: serverNonceHex),
                serverNonce.count == 32
            else { return false }

            let message = cookie + clientNonce + serverNonce
            let serverKey = SymmetricKey(
                data: Data("Tor safe cookie authentication server-to-controller hash".utf8))
            guard
                HMAC<SHA256>.isValidAuthenticationCode(
                    serverHash, authenticating: message, using: serverKey
                )
            else { return false }

            let clientKey = SymmetricKey(
                data: Data("Tor safe cookie authentication controller-to-server hash".utf8))
            let clientHash = HMAC<SHA256>.authenticationCode(for: message, using: clientKey)
            let authenticated = try sendCommand("AUTHENTICATE \(Self.hex(Data(clientHash)))")
            return authenticated.code == 250
        } catch {
            return false
        }
    }

    func getInfo(_ key: String) throws -> TorControlReply {
        let reply = try sendCommand("GETINFO \(key)")
        guard reply.code == 250 else { throw TorControlError.commandFailed }
        return reply
    }

    func subscribeToStreamEvents() throws {
        let reply = try sendCommand("SETEVENTS STREAM")
        guard reply.code == 250 else { throw TorControlError.commandFailed }
    }

    func readNextEventLine() throws -> String? {
        if !pendingEvents.isEmpty {
            let event = pendingEvents.removeFirst()
            pendingEventBytes -= event.utf8.count
            if pendingEvents.isEmpty { pendingEvents = [] }
            return event
        }
        do {
            return try readLine()
        } catch TorControlError.readTimedOut {
            return nil
        }
    }

    private func sendCommand(_ command: String) throws -> TorControlReply {
        guard command.utf8.allSatisfy({ (32...126).contains($0) }) else {
            throw TorControlError.invalidCommand
        }
        let deadline = DispatchTime.now().uptimeNanoseconds + 5_000_000_000
        var bytes = Array(command.utf8)
        bytes.append(contentsOf: [0x0D, 0x0A])
        try bytes.withUnsafeBytes { buffer in
            guard let baseAddress = buffer.baseAddress else { throw TorControlError.writeFailed }
            var sent = 0
            while sent < buffer.count {
                guard try waitForIO(Int16(POLLOUT), deadline: deadline) else {
                    throw TorControlError.writeFailed
                }
                let count = Darwin.send(
                    descriptor,
                    baseAddress.advanced(by: sent),
                    buffer.count - sent,
                    MSG_DONTWAIT
                )
                if count > 0 {
                    sent += count
                } else if count == 0 || (errno != EINTR && errno != EAGAIN && errno != EWOULDBLOCK)
                {
                    throw TorControlError.writeFailed
                }
            }
        }
        return try readReply(deadline: deadline)
    }

    private func readReply(deadline: UInt64) throws -> TorControlReply {
        var lines: [String] = []
        var dataLines: [String] = []
        var totalBytes = 0
        var replyCode: Int?
        while true {
            let line = try readLine(deadline: deadline)
            if line.hasPrefix("650 ") {
                let eventBytes = line.utf8.count

                guard pendingEvents.count < Self.maximumPendingEvents,
                    pendingEventBytes + eventBytes <= Self.maximumPendingEventBytes
                else {
                    throw TorControlError.replyTooLarge
                }

                pendingEvents.append(line)
                pendingEventBytes += eventBytes
                continue
            }
            totalBytes += line.utf8.count + 2
            guard totalBytes <= Self.maximumReplyBytes,
                line.count >= 4,
                let code = Int(line.prefix(3)), (100...599).contains(code),
                replyCode == nil || replyCode == code
            else { throw TorControlError.invalidReply }
            replyCode = code
            lines.append(line)

            let separator = line[line.index(line.startIndex, offsetBy: 3)]
            if separator == "+" {
                while true {
                    let dataLine = try readLine(deadline: deadline)
                    totalBytes += dataLine.utf8.count + 2
                    guard totalBytes <= Self.maximumReplyBytes else {
                        throw TorControlError.replyTooLarge
                    }
                    if dataLine == "." { break }
                    dataLines.append(
                        dataLine.hasPrefix("..") ? String(dataLine.dropFirst()) : dataLine)
                }
            }
            if separator == " " {
                return TorControlReply(code: code, lines: lines, dataLines: dataLines)
            }
            guard separator == "-" || separator == "+" else {
                throw TorControlError.invalidReply
            }
        }
    }

    private func readLine(deadline: UInt64? = nil) throws -> String {
        let limit = deadline ?? (DispatchTime.now().uptimeNanoseconds + 2_000_000_000)
        while true {
            try Task.checkCancellation()
            guard DispatchTime.now().uptimeNanoseconds < limit else {
                throw TorControlError.readTimedOut
            }
            if unread.isEmpty {
                guard try waitForIO(Int16(POLLIN), deadline: limit) else {
                    throw TorControlError.readTimedOut
                }
                let count = input.withUnsafeMutableBytes {
                    Darwin.recv(descriptor, $0.baseAddress, $0.count, MSG_DONTWAIT)
                }
                if count < 0 && (errno == EINTR || errno == EAGAIN) { continue }
                guard count > 0 else { throw TorControlError.readFailed }
                unread = 0..<count
            }
            let newline = input[unread].firstIndex(of: 0x0A)
            let end = newline ?? unread.upperBound
            let part = input[unread.lowerBound..<end]
            guard bufferedLineBytes.count + part.count < Self.maximumLineBytes else {
                throw TorControlError.replyTooLarge
            }
            bufferedLineBytes.append(contentsOf: part)
            unread = end..<unread.upperBound
            guard newline != nil else { continue }
            unread = unread.dropFirst()
            if bufferedLineBytes.last == 0x0D { bufferedLineBytes.removeLast() }
            defer { bufferedLineBytes.removeAll(keepingCapacity: true) }
            guard let line = String(bytes: bufferedLineBytes, encoding: .utf8) else {
                throw TorControlError.invalidReply
            }
            return line
        }
    }

    private func waitForIO(_ events: Int16, deadline: UInt64) throws -> Bool {
        try Task.checkCancellation()
        if LoopbackEndpoint.waitForSocket(descriptor, events: events, deadline: deadline) {
            return true
        }
        try Task.checkCancellation()
        if DispatchTime.now().uptimeNanoseconds < deadline {
            throw TorControlError.socketUnavailable
        }
        return false
    }

    private static func value(named key: String, in lines: [String]) -> String? {
        guard lines.count == 1, let line = lines.first, line.hasPrefix("250 AUTHCHALLENGE ") else {
            return nil
        }
        let prefix = "\(key)="
        let matches = line.split(separator: " ").filter { $0.hasPrefix(prefix) }
        guard matches.count == 1, let field = matches.first else { return nil }
        return String(field.dropFirst(prefix.count))
    }

    private static func randomBytes(count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }

    private static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }
}

private enum TorControlError: Error {
    case invalidEndpoint
    case socketUnavailable
    case invalidCommand
    case writeFailed
    case readFailed
    case readTimedOut
    case invalidReply
    case replyTooLarge
    case commandFailed
}

private enum TorControlString {
    static func quotedValue(after key: String, in input: String) -> String? {
        guard let range = input.range(of: key) else { return nil }
        let suffix = input[range.upperBound...].drop(while: \.isWhitespace)
        return decodeQuoted(suffix).value
    }

    static func quotedValues(_ input: String) -> [String] {
        var values: [String] = []
        var remaining = input[...]
        while let quote = remaining.firstIndex(of: "\"") {
            let decoded = decodeQuoted(remaining[quote...])
            guard let value = decoded.value else { return values }
            values.append(value)
            remaining = decoded.remaining
        }
        return values
    }

    private static func decodeQuoted(_ input: Substring) -> (value: String?, remaining: Substring) {
        guard input.first == "\"" else { return (nil, input) }
        var output = ""
        var index = input.index(after: input.startIndex)
        while index < input.endIndex {
            let character = input[index]
            index = input.index(after: index)
            if character == "\"" { return (output, input[index...]) }
            if character != "\\" {
                output.append(character)
                continue
            }
            guard index < input.endIndex else { return (nil, input[index...]) }
            let escaped = input[index]
            index = input.index(after: index)
            switch escaped {
            case "n": output.append("\n")
            case "r": output.append("\r")
            case "t": output.append("\t")
            case "x":
                guard input.distance(from: index, to: input.endIndex) >= 2 else {
                    return (nil, input[index...])
                }
                let end = input.index(index, offsetBy: 2)
                guard let byte = UInt8(input[index..<end], radix: 16) else {
                    return (nil, input[index...])
                }
                output.append(Character(UnicodeScalar(byte)))
                index = end
            default: output.append(escaped)
            }
        }
        return (nil, input[input.endIndex...])
    }
}

extension Data {
    fileprivate init?(hexadecimal string: String) {
        guard string.count.isMultiple(of: 2) else { return nil }
        var data = Data()
        var index = string.startIndex
        while index < string.endIndex {
            let end = string.index(index, offsetBy: 2)
            guard let byte = UInt8(string[index..<end], radix: 16) else { return nil }
            data.append(byte)
            index = end
        }
        self = data
    }
}
