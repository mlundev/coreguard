import Foundation

@main
enum CoreGuardTorLiveIntegrationTests {
    static func main() throws {
        guard let torBinary = ProcessInfo.processInfo.environment["COREGUARD_TOR_BINARY"],
            FileManager.default.isExecutableFile(atPath: torBinary)
        else {
            print("Live Tor ControlPort checks skipped (Tor executable not found).")
            return
        }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CoreGuardLiveTor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let controlPort = Int.random(in: 20_000...40_000)
        let cookieFile = directory.appendingPathComponent("control_auth_cookie")
        let logFile = directory.appendingPathComponent("tor.log")
        let torrc = directory.appendingPathComponent("torrc")
        let configuration = [
            "DataDirectory \(directory.path)",
            "ControlPort 127.0.0.1:\(controlPort)",
            "CookieAuthentication 1",
            "CookieAuthFile \(cookieFile.path)",
            "SocksPort 0",
            "DisableNetwork 1",
            "AvoidDiskWrites 1",
            "Log notice file \(logFile.path)",
        ].joined(separator: "\n")
        try configuration.write(to: torrc, atomically: true, encoding: .utf8)

        let tor = Process()
        guard FileManager.default.createFile(atPath: logFile.path, contents: Data()) else {
            throw LiveTorTestFailure.logSetup
        }
        let logHandle = try FileHandle(forWritingTo: logFile)
        defer { try? logHandle.close() }
        tor.executableURL = URL(fileURLWithPath: torBinary)
        tor.arguments = ["-f", torrc.path]
        tor.standardInput = FileHandle.nullDevice
        tor.standardOutput = logHandle
        tor.standardError = logHandle
        try tor.run()

        defer {
            if tor.isRunning {
                tor.terminate()
                tor.waitUntilExit()
            }
        }

        let deadline = ContinuousClock.now + .seconds(15)
        var connection: TorControlConnection?
        while ContinuousClock.now < deadline, tor.isRunning {
            if let candidate = try? TorControlConnection(host: "127.0.0.1", port: controlPort),
                candidate.authenticate(cookieFilePath: cookieFile.path)
            {
                connection = candidate
                break
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        guard let connection else {
            let log = (try? String(contentsOf: logFile, encoding: .utf8)) ?? "No Tor log available"
            if log.contains("Operation not permitted"), log.localizedCaseInsensitiveContains("bind")
            {
                print(
                    "Live Tor ControlPort checks skipped (environment blocked Tor loopback bind).")
                return
            }
            throw LiveTorTestFailure.startup(log)
        }
        let version = try connection.getInfo("version")
        precondition(
            version.code == 250 && version.lines.contains(where: { $0.hasPrefix("250-version=") }),
            "Tor did not return the documented GETINFO version value: \(version.lines)"
        )
        try connection.subscribeToStreamEvents()
        print("Live Tor SAFECOOKIE, GETINFO, and SETEVENTS checks passed.")
    }

}

private enum LiveTorTestFailure: Error, CustomStringConvertible {
    case logSetup
    case startup(String)

    var description: String {
        switch self {
        case .logSetup:
            "Could not prepare the Tor test log."
        case .startup(let log):
            "The isolated Tor instance did not become ready. Tor log:\n\(log)"
        }
    }
}
