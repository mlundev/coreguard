import Foundation
import SwiftUI

@MainActor
@main
enum CoreGuardSettingsIntegrationTests {
    private static func checkStoredSettingsNormalization() throws {
        let suiteName = "CoreGuardNormalizationTests.\(UUID().uuidString)"

        guard let defaults = UserDefaults(suiteName: suiteName) else {
            preconditionFailure("Could not create isolated test defaults")
        }

        defer { defaults.removePersistentDomain(forName: suiteName) }

        let originalID = UUID()

        let profiles = [
            CoreGuardNodeProfile(
                id: originalID,
                name: "Original",
                network: .testnet4,
                rpcPort: 65536,
                dataDirectory: "",
                torControlPort: 0,
                torCookiePath: ""),
            CoreGuardNodeProfile(
                id: originalID,
                name: "Duplicate",
                rpcPort: -1,
                dataDirectory: "",
                torControlPort: 65536,
                torCookiePath: ""),
            CoreGuardNodeProfile(
                name: "Valid minimum",
                rpcPort: 1,
                dataDirectory: "",
                torControlPort: 1,
                torCookiePath: ""),
            CoreGuardNodeProfile(
                name: "Valid maximum",
                rpcPort: 65535,
                dataDirectory: "",
                torControlPort: 65535,
                torCookiePath: ""),
        ]

        CoreGuardNodeProfileStore.save(
            profiles, selectedID: originalID, to: defaults)

        let recovered = CoreGuardNodeProfileStore.load(from: defaults)

        precondition(recovered.profiles.count == profiles.count)
        precondition(Set(recovered.profiles.map { $0.id }).count == profiles.count)
        precondition(recovered.selectedID == originalID)
        precondition(recovered.profiles[0].id == originalID)
        precondition(recovered.profiles[1].id != originalID)
        precondition(recovered.profiles[1].name == "Duplicate")

        precondition(recovered.profiles[0].network == .testnet4)
        precondition(recovered.profiles[0].rpcPort == nil)
        precondition(recovered.profiles[1].rpcPort == nil)
        precondition(recovered.profiles[0].torControlPort == 9051)
        precondition(recovered.profiles[1].torControlPort == 9051)

        precondition(recovered.profiles[2] == profiles[2])
        precondition(recovered.profiles[3] == profiles[3])

        let restored = CoreGuardNodeProfileStore.load(from: defaults)

        precondition(restored.profiles == recovered.profiles)
        precondition(restored.selectedID == recovered.selectedID)

        let entries = (0..<100).map {
            CoreGuardNotificationHistoryEntry(message: "Event \($0)")
        }

        let data = try JSONEncoder().encode(entries)
        let historyKey =
            CoreGuardNotificationHistoryStore.legacyKey + "." + originalID.uuidString

        defaults.set(data, forKey: historyKey)
        defaults.set(data, forKey: CoreGuardNotificationHistoryStore.legacyKey)

        let history = CoreGuardNotificationHistoryStore(
            profileID: originalID, defaults: defaults)

        let unassigned = CoreGuardNotificationHistoryStore.unassigned(
            defaults: defaults)

        let expected = Array(
            entries.prefix(CoreGuardNotificationHistoryStore.maximumEntries))

        precondition(history.entries == expected)
        precondition(unassigned.entries == expected)

        for key in [historyKey, CoreGuardNotificationHistoryStore.legacyKey] {
            guard let saved = defaults.data(forKey: key) else {
                preconditionFailure("Normalized history was not persisted")
            }

            let decoded = try JSONDecoder().decode(
                [CoreGuardNotificationHistoryEntry].self, from: saved)

            precondition(decoded == expected)
        }

        print("CoreGuard stored settings normalization checks passed.")
    }

    private static func checkDeletedProfileHistoryCleanup() {
        let suiteName = "CoreGuardDeletionTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let removed = UUID()
        let retained = UUID()
        let prefixes = [
            CoreGuardHistoryStore.defaultsKey,
            CoreGuardNotificationHistoryStore.legacyKey,
        ]
        for prefix in prefixes {
            defaults.set(Data([1]), forKey: "\(prefix).\(removed.uuidString)")
            defaults.set(Data([2]), forKey: "\(prefix).\(retained.uuidString)")
            defaults.set(Data([3]), forKey: prefix)
        }
        CoreGuardNodeProfileStore.clearHistory(for: removed, defaults: defaults)
        for prefix in prefixes {
            precondition(defaults.object(forKey: "\(prefix).\(removed.uuidString)") == nil)
            precondition(defaults.data(forKey: "\(prefix).\(retained.uuidString)") == Data([2]))
            precondition(defaults.data(forKey: prefix) == Data([3]))
        }
    }

    private static func checkExpiredHistoryCleanup() throws {
        let suiteName = "CoreGuardRetentionTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let profileID = UUID()
        let key = CoreGuardHistoryStore.defaultsKey + "." + profileID.uuidString
        let expired = CoreGuardHistorySample(
            date: .now.addingTimeInterval(-CoreGuardHistoryStore.retention - 60),
            height: 1, syncProgress: 1, peers: nil, torPeers: nil,
            bytesReceived: nil, bytesSent: nil)
        let current = CoreGuardHistorySample(
            date: .now, height: 2, syncProgress: 1, peers: nil, torPeers: nil,
            bytesReceived: nil, bytesSent: nil)
        defaults.set(try JSONEncoder().encode([expired, current]), forKey: key)
        let store = CoreGuardHistoryStore(profileID: profileID, defaults: defaults)
        precondition(store.samples == [current])
        let persisted = try JSONDecoder().decode(
            [CoreGuardHistorySample].self, from: defaults.data(forKey: key)!)
        precondition(persisted == [current])
        defaults.set(try JSONEncoder().encode([expired]), forKey: key)
        let emptyStore = CoreGuardHistoryStore(profileID: profileID, defaults: defaults)
        precondition(emptyStore.samples.isEmpty)
        precondition(defaults.object(forKey: key) == nil)
    }

    private static func checkCorruptedSettings() {
        let suiteName = "CoreGuardCorruptionTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            preconditionFailure("Could not create isolated test defaults")
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let invalidPayloads = [
            Data("invalid JSON".utf8),
            Data("{}".utf8),
            Data("[]".utf8),
            Data([0xFF, 0xFE, 0xFD]),
        ]

        for payload in invalidPayloads {
            defaults.removePersistentDomain(forName: suiteName)

            defaults.set(
                payload,
                forKey: CoreGuardNodeProfileStore.profilesKey)

            defaults.set(
                "invalid-uuid",
                forKey: CoreGuardNodeProfileStore.selectedIDKey)

            let recovered = CoreGuardNodeProfileStore.load(from: defaults)

            precondition(recovered.profiles.count == 1)
            precondition(recovered.selectedID == recovered.profiles[0].id)
            precondition(!recovered.profiles[0].name.isEmpty)

            let restored = CoreGuardNodeProfileStore.load(from: defaults)

            precondition(restored.profiles == recovered.profiles)
            precondition(restored.selectedID == recovered.selectedID)
        }

        let state = CoreGuardNodeProfileStore.load(from: defaults)

        defaults.set(
            UUID().uuidString,
            forKey: CoreGuardNodeProfileStore.selectedIDKey)

        let recovered = CoreGuardNodeProfileStore.load(from: defaults)

        precondition(recovered.profiles == state.profiles)
        precondition(recovered.selectedID == state.profiles[0].id)

        defaults.set(
            "unsupported-display-mode",
            forKey: CoreGuardMenuBarDisplay.defaultsKey)

        precondition(CoreGuardMenuBarDisplay.load(from: defaults) == .health)

        let profileID = recovered.selectedID

        defaults.set(
            Data("invalid history".utf8),
            forKey: CoreGuardHistoryStore.defaultsKey + "." + profileID.uuidString)

        let history = CoreGuardHistoryStore(
            profileID: profileID, defaults: defaults)

        precondition(history.samples.isEmpty)

        defaults.set(
            Data("invalid notifications".utf8),
            forKey: CoreGuardNotificationHistoryStore.legacyKey + "." + profileID.uuidString)

        let notifications = CoreGuardNotificationHistoryStore(
            profileID: profileID, defaults: defaults)

        precondition(notifications.entries.isEmpty)

        defaults.set(
            Data("invalid legacy notifications".utf8),
            forKey: CoreGuardNotificationHistoryStore.legacyKey)

        let unassigned = CoreGuardNotificationHistoryStore.unassigned(
            defaults: defaults)

        precondition(unassigned.entries.isEmpty)

        print("CoreGuard corrupted settings recovery checks passed.")
    }

    private static func checkFreshInstallation() {
        let suiteName = "CoreGuardFreshInstallTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            preconditionFailure("Could not create isolated test defaults")
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.removePersistentDomain(forName: suiteName)

        let state = CoreGuardNodeProfileStore.load(from: defaults)

        precondition(state.profiles.count == 1)

        let profile = state.profiles[0]

        precondition(state.selectedID == profile.id)
        precondition(!profile.name.isEmpty)
        precondition(profile.dataDirectory.isEmpty)
        precondition(profile.torCookiePath.isEmpty)
        precondition(profile.torControlPort == 9051)
        precondition(profile.rpcPort == nil)
        precondition((profile.network ?? .mainnet) == .mainnet)

        let restored = CoreGuardNodeProfileStore.load(from: defaults)

        precondition(restored.profiles == state.profiles)
        precondition(restored.selectedID == state.selectedID)

        precondition(CoreGuardMenuBarDisplay.load(from: defaults) == .health)

        let history = CoreGuardHistoryStore(
            profileID: profile.id, defaults: defaults)
        precondition(history.samples.isEmpty)

        let notifications = CoreGuardNotificationHistoryStore(
            profileID: profile.id, defaults: defaults)
        precondition(notifications.entries.isEmpty)

        let unassigned = CoreGuardNotificationHistoryStore.unassigned(
            defaults: defaults)
        precondition(unassigned.entries.isEmpty)

        let preferences = CoreGuardNotificationPreferences.load(from: defaults)

        precondition(preferences.enabled)
        precondition(preferences.nodeUnavailable)
        precondition(preferences.warnings)
        precondition(preferences.syncStalled)
        precondition(!preferences.noPeers)
        precondition(!preferences.lowPeerCount)
        precondition(!preferences.onionUnreachable)
        precondition(!preferences.quietHoursEnabled)
        precondition(preferences.minimumPeers == 3)
        precondition(preferences.minimumTorPercent == 50)
        precondition(preferences.syncStallMinutes == 90)
        precondition(preferences.quietStartHour == 22)
        precondition(preferences.quietEndHour == 8)

        print("CoreGuard fresh installation defaults checks passed.")
    }

    private static func checkTorCookieResources() throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)

        try manager.createDirectory(
            at: folder, withIntermediateDirectories: true)

        defer { try? manager.removeItem(at: folder) }

        let cookie = folder.appendingPathComponent("control_auth_cookie")
        let custom = folder.appendingPathComponent("custom_cookie")
        let missing = folder.appendingPathComponent("missing_cookie")
        let valid = Data(repeating: 0x42, count: 32)

        try valid.write(to: cookie)
        try valid.write(to: custom)

        precondition(CoreGuardSettingsModel.isDirectory(folder))
        precondition(!CoreGuardSettingsModel.isDirectory(cookie))

        let folderWithoutHint = URL(
            fileURLWithPath: folder.path, isDirectory: false)

        precondition(CoreGuardSettingsModel.isDirectory(folderWithoutHint))

        precondition(
            CoreGuardSettingsModel.cookiePath(
                in: folder, previousPath: "") == cookie.path)

        precondition(
            CoreGuardSettingsModel.cookiePath(
                in: folderWithoutHint, previousPath: "") == cookie.path)

        precondition(
            CoreGuardSettingsModel.cookiePath(
                in: folder, previousPath: custom.path) == custom.path)

        precondition(
            CoreGuardSettingsModel.cookiePath(
                in: cookie, previousPath: custom.path) == cookie.path)

        precondition(
            CoreGuardSettingsModel.cookiePath(
                in: folder, previousPath: "/") == cookie.path)

        precondition(CoreGuardSettingsModel.isValidTorCookie(at: cookie.path))
        precondition(CoreGuardSettingsModel.isValidTorCookie(at: custom.path))
        precondition(!CoreGuardSettingsModel.isValidTorCookie(at: missing.path))
        precondition(!CoreGuardSettingsModel.isValidTorCookie(at: folder.path))

        for size in [0, 1, 31, 33, 1024, 1_048_576] {
            try Data(repeating: 0, count: size).write(to: cookie)
            precondition(!CoreGuardSettingsModel.isValidTorCookie(at: cookie.path))
        }

        try valid.write(to: cookie)
        precondition(CoreGuardSettingsModel.isValidTorCookie(at: cookie.path))

        try manager.removeItem(at: cookie)
        precondition(!CoreGuardSettingsModel.isValidTorCookie(at: cookie.path))

        let replacement = Data(repeating: 0x24, count: 32)
        try replacement.write(to: cookie, options: .atomic)

        let resolved = CoreGuardSettingsModel.cookiePath(
            in: folder, previousPath: cookie.path)

        precondition(resolved == cookie.path)
        precondition(CoreGuardSettingsModel.isValidTorCookie(at: resolved))

        let recovered = try CoreGuardTorCookie.read(path: resolved)
        precondition(recovered == replacement)

        print("CoreGuard Tor cookie resource checks passed.")
    }

    private static func checkSyncVerification() {
        let scenarios: [(Bool, Int?, Bool?, Bool)] = [
            (true, 12, true, false),
            (true, 1, true, false),
            (true, 0, true, true),
            (true, nil, true, true),
            (true, -1, true, true),
            (true, 12, false, true),
            (true, 12, nil, false),
            (false, 0, true, false),
            (false, nil, nil, false),
            (false, 12, false, false),
        ]

        for (synced, peers, networkActive, expected) in scenarios {
            precondition(
                NodeMonitor.syncRequiresVerification(
                    isSynced: synced,
                    peers: peers,
                    networkActive: networkActive
                ) == expected)
        }

        print("CoreGuard sync verification checks passed.")
    }

    static func main() async throws {
        checkSyncVerification()
        try checkTorCookieResources()
        checkFreshInstallation()
        checkCorruptedSettings()
        try checkStoredSettingsNormalization()
        checkHistoryPersistence()
        try checkExpiredHistoryCleanup()
        checkDeletedProfileHistoryCleanup()
        checkMenuBarDisplay()
        try checkNodeProfilePersistence()
        let suiteName = "CoreGuardProfileSwitchTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let firstProfileID = CoreGuardNodeProfileStore.load(from: defaults).selectedID
        let secondProfileID = UUID()
        var firstAlerts = CoreGuardNotificationHistoryStore(
            profileID: firstProfileID, defaults: defaults)
        firstAlerts.append(["First profile alert"], date: .now)
        var secondAlerts = CoreGuardNotificationHistoryStore(
            profileID: secondProfileID, defaults: defaults)
        secondAlerts.append(["Second profile alert"], date: .now)
        let earlierAlert = CoreGuardNotificationHistoryEntry(message: "Earlier alert")
        defaults.set(
            try JSONEncoder().encode([earlierAlert]),
            forKey: CoreGuardNotificationHistoryStore.legacyKey
        )

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CoreGuardSettingsE2E-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let firstRPC = try MockBitcoinCoreRPC.make(directory: directory) { method in
            if method == .blockchain { try? await Task.sleep(for: .milliseconds(300)) }
            return Self.nodeReply(method, height: 101, initialDownload: false)
        }
        let secondRPC = try MockBitcoinCoreRPC.make(directory: directory, port: 19001) { method in
            Self.nodeReply(method, height: 202, initialDownload: true)
        }
        let unavailableRPC = try MockBitcoinCoreRPC.make(
            directory: directory, port: 19002
        ) { _ in
            (503, Data())
        }

        let unavailableCollector = CoreGuardDataCollector(
            rpc: unavailableRPC,
            torControlSettings: CoreGuardTorControlSettings(
                host: "127.0.0.1",
                port: 9051,
                cookieFilePath: ""
            )
        )

        let automaticSnapshot = await unavailableCollector.collect()

        precondition(!automaticSnapshot.connected)
        precondition(automaticSnapshot.torControlStatus == .notConfigured)
        precondition(automaticSnapshot.torBootstrapProgress == nil)
        precondition(automaticSnapshot.torCircuitEstablished == nil)

        let manualSnapshot = await unavailableCollector.collect(
            forceTorCheck: true
        )

        precondition(!manualSnapshot.connected)
        precondition(manualSnapshot.connectionIssue != nil)
        precondition(manualSnapshot.torControlStatus == .cookieNotSelected)
        precondition(manualSnapshot.socksProxyReady == nil)
        precondition(manualSnapshot.onionReachable == nil)
        precondition(manualSnapshot.onionProxy == nil)
        precondition(manualSnapshot.peerSummary == nil)

        unavailableCollector.stopMonitoring()

        print("CoreGuard RPC outage diagnostics checks passed.")

        let lifecycle = NodeMonitor(
            notificationSender: CoreGuardNotificationSender(client: TestNotificationClient()),
            defaults: defaults, makeRPC: { _ in firstRPC })
        let config = CoreGuardConfiguration(
            dataDirectory: directory.path, torControlPort: 9051, torCookiePath: "")
        lifecycle.configure(config, profileID: firstProfileID)
        lifecycle.startMonitoring()
        lifecycle.startMonitoring()
        lifecycle.stopMonitoring()
        try await Task.sleep(for: .milliseconds(400))
        precondition(!lifecycle.isRefreshing && lifecycle.lastUpdated == nil)
        lifecycle.startMonitoring()
        lifecycle.refresh(forceTorCheck: true, bypassBackoff: false)
        let completed = await waitUntil { lifecycle.lastTorTestDate != nil }
        lifecycle.stopMonitoring()
        precondition(completed && !lifecycle.isTestingTor)
        print("CoreGuard polling cancellation and queued Tor refresh checks passed.")
        if CommandLine.arguments.contains("--without-listeners") { return }

        let torCookie = Data(repeating: 42, count: 32)
        let torCookieURL = directory.appendingPathComponent("test-tor-cookie")

        try torCookie.write(to: torCookieURL)

        let torServer = try FakeTorControlPort(
            cookie: torCookie,
            cookieFilePath: torCookieURL.path
        )

        defer { torServer.stop() }

        let combinedCollector = CoreGuardDataCollector(
            rpc: unavailableRPC,
            torControlSettings: CoreGuardTorControlSettings(
                host: "127.0.0.1",
                port: torServer.port,
                cookieFilePath: torCookieURL.path
            )
        )

        defer { combinedCollector.stopMonitoring() }

        let combinedAutomatic = await combinedCollector.collect()

        precondition(!combinedAutomatic.connected)
        precondition(combinedAutomatic.torControlStatus == .notConfigured)
        precondition(combinedAutomatic.torBootstrapProgress == nil)
        precondition(combinedAutomatic.torCircuitEstablished == nil)

        let combinedManual = await combinedCollector.collect(
            forceTorCheck: true
        )

        precondition(!combinedManual.connected)
        precondition(combinedManual.connectionIssue != nil)
        precondition(combinedManual.torControlStatus == .authenticated)
        precondition(combinedManual.torBootstrapProgress == 100)
        precondition(combinedManual.torCircuitEstablished == true)
        precondition(combinedManual.socksProxyReady == nil)
        precondition(combinedManual.onionReachable == nil)
        precondition(combinedManual.onionProxy == nil)
        precondition(combinedManual.peerSummary == nil)
        precondition(torServer.failure == nil)

        print("CoreGuard combined RPC outage and Tor authentication checks passed.")

        let rpcState = TestRPCConnectionState()

        let recoveringRPC = try MockBitcoinCoreRPC.make(
            directory: directory,
            port: 19003
        ) { method in
            guard await rpcState.isAvailable else {
                return (503, Data())
            }

            return Self.nodeReply(
                method,
                height: 303,
                initialDownload: false
            )
        }

        let recoveringCollector = CoreGuardDataCollector(
            rpc: recoveringRPC,
            torControlSettings: CoreGuardTorControlSettings(
                host: "127.0.0.1",
                port: torServer.port,
                cookieFilePath: torCookieURL.path
            )
        )

        defer { recoveringCollector.stopMonitoring() }

        let initialSnapshot = await recoveringCollector.collect()

        precondition(initialSnapshot.connected)
        precondition(initialSnapshot.blockHeight == 303)
        precondition(initialSnapshot.connectionIssue == nil)

        await rpcState.setAvailable(false)

        let interruptedSnapshot = await recoveringCollector.collect(
            forceTorCheck: true
        )

        precondition(!interruptedSnapshot.connected)
        precondition(interruptedSnapshot.connectionIssue != nil)
        precondition(interruptedSnapshot.blockHeight == nil)
        precondition(interruptedSnapshot.syncProgress == nil)
        precondition(interruptedSnapshot.peers == nil)
        precondition(interruptedSnapshot.peerSummary == nil)
        precondition(interruptedSnapshot.onionProxy == nil)
        precondition(interruptedSnapshot.onionReachable == nil)
        precondition(interruptedSnapshot.socksProxyReady == nil)
        precondition(interruptedSnapshot.torControlStatus == .authenticated)
        precondition(interruptedSnapshot.torBootstrapProgress == 100)
        precondition(interruptedSnapshot.torCircuitEstablished == true)

        await rpcState.setAvailable(true)

        let recoveredSnapshot = await recoveringCollector.collect()

        precondition(recoveredSnapshot.connected)
        precondition(recoveredSnapshot.blockHeight == 303)
        precondition(recoveredSnapshot.connectionIssue == nil)
        precondition(recoveredSnapshot.syncProgress == 1)
        precondition(torServer.failure == nil)

        precondition(recoveredSnapshot.onionProxy == nil)
        precondition(recoveredSnapshot.socksProxyReady == nil)
        precondition(recoveredSnapshot.torControlStatus == .notConfigured)
        precondition(recoveredSnapshot.torBootstrapProgress == nil)
        precondition(recoveredSnapshot.torCircuitEstablished == nil)

        let manualWithoutProxy = await recoveringCollector.collect(
            forceTorCheck: true
        )

        precondition(manualWithoutProxy.connected)
        precondition(manualWithoutProxy.blockHeight == 303)
        precondition(manualWithoutProxy.connectionIssue == nil)
        precondition(manualWithoutProxy.onionProxy == nil)
        precondition(manualWithoutProxy.socksProxyReady == nil)
        precondition(manualWithoutProxy.torControlStatus == .authenticated)
        precondition(manualWithoutProxy.torBootstrapProgress == 100)
        precondition(manualWithoutProxy.torCircuitEstablished == true)

        let automaticWithoutProxy = await recoveringCollector.collect()

        precondition(automaticWithoutProxy.connected)
        precondition(automaticWithoutProxy.torControlStatus == .notConfigured)
        precondition(automaticWithoutProxy.torBootstrapProgress == nil)
        precondition(automaticWithoutProxy.torCircuitEstablished == nil)
        precondition(torServer.failure == nil)

        print("CoreGuard manual Tor diagnostics without Onion proxy checks passed.")

        print("CoreGuard RPC connection recovery checks passed.")
        print("CoreGuard stale snapshot invalidation checks passed.")

        let invalidResponses: [(result: String, issue: String)] = [
            ("{}", "Invalid Core response"),
            (
                #"{"blocks":-1,"verificationprogress":1.0,"chain":"main"}"#,
                "Invalid Core response"
            ),
            (
                #"{"blocks":303,"verificationprogress":1.5,"chain":"main"}"#,
                "Invalid Core response"
            ),
            (
                #"{"blocks":true,"verificationprogress":1.0,"chain":"main"}"#,
                "Invalid Core response"
            ),
            (
                #"{"blocks":303,"verificationprogress":true,"chain":"main"}"#,
                "Invalid Core response"
            ),
            (
                #"{"blocks":303,"verificationprogress":1.0}"#,
                "Invalid Core response"
            ),
            (
                #"{"blocks":303,"verificationprogress":1.0,"chain":"regtest"}"#,
                "Bitcoin Core is using a different network"
            ),
        ]

        for scenario in invalidResponses {
            let invalidRPC = try MockBitcoinCoreRPC.make(
                directory: directory,
                port: 19004
            ) { method in
                if method == .blockchain {
                    return MockBitcoinCoreRPC.reply(
                        method,
                        result: scenario.result
                    )
                }

                return Self.nodeReply(
                    method,
                    height: 303,
                    initialDownload: false
                )
            }

            let invalidCollector = CoreGuardDataCollector(
                rpc: invalidRPC,
                expectedNetwork: .mainnet,
                torControlSettings: CoreGuardTorControlSettings(
                    host: "127.0.0.1",
                    port: torServer.port,
                    cookieFilePath: torCookieURL.path
                )
            )

            let automatic = await invalidCollector.collect()

            precondition(!automatic.connected)
            precondition(automatic.connectionIssue == scenario.issue)
            precondition(automatic.torControlStatus == .notConfigured)

            let manual = await invalidCollector.collect(
                forceTorCheck: true
            )

            precondition(!manual.connected)
            precondition(manual.connectionIssue == scenario.issue)
            precondition(manual.torControlStatus == .authenticated)
            precondition(manual.blockHeight == nil)
            precondition(manual.syncProgress == nil)
            precondition(manual.peerSummary == nil)
            precondition(manual.socksProxyReady == nil)
            precondition(manual.onionReachable == nil)
            precondition(manual.onionProxy == nil)

            invalidCollector.stopMonitoring()
        }

        precondition(torServer.failure == nil)

        print("CoreGuard invalid RPC response checks passed.")
        print("CoreGuard Bitcoin network mismatch checks passed.")
        print("CoreGuard independent Tor diagnostics checks passed.")

        let notificationSender = CoreGuardNotificationSender(client: TestNotificationClient())
        let monitor = NodeMonitor(notificationSender: notificationSender, defaults: defaults) {
            $0.rpcPort == 19001 ? secondRPC : firstRPC
        }
        defer { monitor.stopMonitoring() }
        precondition(monitor.notificationHistory == firstAlerts.entries)
        precondition(monitor.unassignedNotificationHistory == [earlierAlert])
        monitor.startMonitoring()
        monitor.configure(
            CoreGuardConfiguration(
                dataDirectory: directory.path,
                torControlPort: torServer.port,
                torCookiePath: torCookieURL.path),
            profileID: firstProfileID
        )
        precondition(monitor.isRefreshing)
        precondition(monitor.canTestTor)
        precondition(monitor.lastTorTest == nil)

        monitor.refresh(forceTorCheck: true)
        precondition(monitor.isTestingTor)
        precondition(monitor.lastTorTestDate == nil)

        let torTestCompleted = await waitUntil {
            !monitor.isTestingTor && monitor.lastTorTestDate != nil
        }

        precondition(torTestCompleted)
        precondition(monitor.lastTorTest?.connected == true)
        precondition(monitor.lastTorTest?.blockHeight == 101)
        precondition(monitor.isSynced)
        precondition(!monitor.isSyncUnverified)
        precondition(monitor.lastTorTest?.torBootstrapProgress == 100)
        precondition(monitor.lastTorTest?.torCircuitEstablished == true)
        precondition(monitor.torBootstrapProgress == 100)
        precondition(monitor.torCircuitEstablished == true)

        print("CoreGuard NodeMonitor Tor diagnostic data flow checks passed.")

        let testDate = monitor.lastTorTestDate

        monitor.refresh()

        let refreshed = await waitUntil { !monitor.isRefreshing }

        precondition(refreshed)
        precondition(monitor.lastTorTestDate == testDate)
        precondition(monitor.lastTorTest?.blockHeight == 101)

        monitor.refresh(forceTorCheck: true)
        precondition(monitor.isTestingTor)
        monitor.configure(
            CoreGuardConfiguration(
                dataDirectory: directory.path, torControlPort: 19051, torCookiePath: "",
                rpcPort: 19001),
            profileID: secondProfileID
        )
        precondition(!monitor.isTestingTor)
        precondition(monitor.lastTorTest == nil)
        precondition(monitor.lastTorTestDate == nil)
        precondition(monitor.notificationHistory == secondAlerts.entries)
        precondition(monitor.unassignedNotificationHistory == [earlierAlert])
        let updated = await waitUntil { monitor.connected && monitor.blockHeight == 202 }
        precondition(updated && !monitor.isSynced && monitor.lastSuccessfulUpdate != nil)
        precondition(monitor.torBootstrapProgress == nil)
        precondition(monitor.torCircuitEstablished == nil)
        precondition(!monitor.isSyncUnverified)

        print("CoreGuard Tor diagnostic profile isolation checks passed.")
        try await Task.sleep(for: .milliseconds(400))
        precondition(monitor.blockHeight == 202, "Stale data must not replace the new profile")
        monitor.clearNotificationHistory()
        precondition(monitor.notificationHistory.isEmpty)
        precondition(monitor.unassignedNotificationHistory == [earlierAlert])
        monitor.configure(nil, profileID: firstProfileID)
        precondition(monitor.notificationHistory == firstAlerts.entries)
        monitor.clearUnassignedNotificationHistory()
        precondition(monitor.unassignedNotificationHistory.isEmpty)
        precondition(monitor.notificationHistory == firstAlerts.entries)
        monitor.configure(nil, profileID: secondProfileID)
        precondition(monitor.notificationHistory.isEmpty)
        precondition(
            CoreGuardNotificationHistoryStore.unassigned(defaults: defaults).entries.isEmpty)
        precondition(
            !monitor.connected && monitor.blockHeight == 0 && monitor.lastSuccessfulUpdate == nil)
        precondition(!monitor.canTestTor)
        precondition(monitor.torBootstrapProgress == nil)
        precondition(monitor.torCircuitEstablished == nil)
        precondition(!monitor.isSyncUnverified)
        precondition(monitor.lastTorTest == nil)
        precondition(monitor.lastTorTestDate == nil)

        print("CoreGuard manual Tor test lifecycle checks passed.")
        print("CoreGuard settings reload integration checks passed.")
    }

    private static func checkMenuBarDisplay() {
        let suite = "CoreGuardMenuBarTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        precondition(CoreGuardMenuBarDisplay.load(from: defaults) == .health)
        for option in CoreGuardMenuBarDisplay.allCases {
            defaults.set(option.rawValue, forKey: CoreGuardMenuBarDisplay.defaultsKey)
            precondition(CoreGuardMenuBarDisplay.load(from: defaults) == option)
        }

        let locale = Locale(identifier: "en_US")
        func value(
            _ option: CoreGuardMenuBarDisplay, connected: Bool = true,
            synced: Bool = false, progress: Double = 0.845, torPeers: Int? = 0
        ) -> String {
            option.value(
                connected: connected, blockHeight: 977_931, syncProgress: progress,
                isSynced: synced, peers: 12, torPeers: torPeers,
                proxyPeers: 11, outboundPeers: 11,
                mempoolTransactions: 37_398, locale: locale
            )
        }
        precondition(value(.health).isEmpty)
        precondition(value(.blockHeight) == "977,931")
        precondition(value(.peerCount) == "12")
        precondition(value(.torProxyCount) == "11/11")
        precondition(value(.torVerification, torPeers: 1) == "9%")
        precondition(value(.torVerification, torPeers: nil) == "—")
        precondition(value(.mempool) == "37,398 tx")
        precondition(value(.compact) == "977,931 · 12")
        precondition(value(.torPeerCount) == "0" && value(.torPeerCount, torPeers: nil) == "—")
        precondition(value(.synchronization, progress: 1) == "99.9%")
        precondition(value(.synchronization) == "84.5%")
        precondition(value(.synchronization, synced: true) == "100%")
        precondition(
            CoreGuardMenuBarDisplay.allCases.allSatisfy { value($0, connected: false).isEmpty })
    }

    private static func checkHistoryPersistence() {
        let suiteName = "CoreGuardHistoryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let profileID = UUID()
        var store = CoreGuardHistoryStore(profileID: profileID, defaults: defaults)
        let timestamp = Date.now.addingTimeInterval(-120)
        let first = CoreGuardHistorySample(
            date: timestamp,
            height: 900,
            syncProgress: 0.75,
            peers: 8,
            torPeers: 4,
            bytesReceived: 10_000,
            bytesSent: 20_000
        )
        precondition(store.record(first))
        precondition(
            !store.record(
                CoreGuardHistorySample(
                    date: timestamp.addingTimeInterval(30),
                    height: 901,
                    syncProgress: 0.76,
                    peers: 9,
                    torPeers: 5,
                    bytesReceived: 11_000,
                    bytesSent: 21_000
                )))
        let reloaded = CoreGuardHistoryStore(profileID: profileID, defaults: defaults)
        precondition(reloaded.samples == [first])
        store.clear()
        precondition(store.samples.isEmpty)
    }

    private static func checkNodeProfilePersistence() throws {
        let suiteName = "CoreGuardNodeProfileTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("/mock/bitcoin", forKey: "bitcoinDataDirectory")
        defaults.set(19051, forKey: "torControlPort")
        defaults.set("/mock/tor-cookie", forKey: "torCookieFilePath")
        let legacyProfile = Data(
            #"""
            {"id":"00000000-0000-0000-0000-000000000001","name":"Legacy","cliPath":"/mock/cli","dataDirectory":"/mock/bitcoin","torControlPort":19051,"torCookiePath":"/mock/tor-cookie"}
            """#.utf8)
        let decoded = try JSONDecoder().decode(CoreGuardNodeProfile.self, from: legacyProfile)
        precondition(decoded.network == nil && decoded.rpcPort == nil)
        let initial = CoreGuardNodeProfileStore.load(from: defaults)
        precondition(initial.profiles.count == 1)
        precondition(initial.profiles[0].dataDirectory == "/mock/bitcoin")
        let second = CoreGuardNodeProfile(
            name: "Testnet",
            network: .testnet4,
            rpcPort: 19001,
            dataDirectory: "/mock/testnet",
            torControlPort: 19052,
            torCookiePath: "/mock/test-cookie"
        )
        let profiles = initial.profiles + [second]
        CoreGuardNodeProfileStore.save(profiles, selectedID: second.id, to: defaults)
        let restored = CoreGuardNodeProfileStore.load(from: defaults)
        precondition(restored.profiles == profiles)
        precondition(restored.selectedID == second.id)
    }

    nonisolated private static func nodeReply(
        _ method: BitcoinCoreRPC.Method, height: Int, initialDownload: Bool
    ) -> (Int, Data) {
        let result: String
        switch method {
        case .blockchain:
            result =
                #"{"blocks":\#(height),"headers":\#(height),"initialblockdownload":\#(initialDownload),"verificationprogress":1.0,"chain":"main"}"#
        case .network: result = #"{"connections":1,"networkactive":true,"networks":[]}"#
        case .peers: result = #"[]"#
        default: result = "{}"
        }
        return MockBitcoinCoreRPC.reply(method, result: result)
    }

    private static func waitUntil(
        timeout: TimeInterval = 8,
        condition: @MainActor () -> Bool
    ) async -> Bool {
        let deadline = Date.now.addingTimeInterval(timeout)
        while Date.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }
}

@MainActor
private final class TestNotificationClient: CoreGuardNotificationClient {
    func requestAuthorization(completion: @escaping @Sendable (Bool) -> Void) {
        completion(true)
    }

    func addNotification(
        title: String, body: String, completion: (@Sendable ((any Error)?) -> Void)?
    ) { completion?(nil) }
}

private actor TestRPCConnectionState {
    private(set) var isAvailable = true

    func setAvailable(_ available: Bool) {
        isAvailable = available
    }
}
