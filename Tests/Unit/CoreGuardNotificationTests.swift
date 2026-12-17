import Foundation
import UserNotifications

@MainActor
@main
enum CoreGuardNotificationTests {
    static func main() async {
        checkAlertTransitions()
        checkOutageDelay()
        checkNotificationPreferences()
        checkSystemNotificationRequest()
        await checkNotificationAuthorizationAndDelivery()
        print("CoreGuard notification checks passed.")
    }

    private static func checkNotificationPreferences() {
        let suiteName = "CoreGuardNotificationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        var preferences = CoreGuardNotificationPreferences.load(from: defaults)
        precondition(!preferences.allows(.noPeers))
        precondition(!preferences.allows(.onionUnreachable))
        precondition(preferences.allows(.connectionLost))
        precondition(preferences.allows(.syncStalled))
        defaults.set(true, forKey: "notifyNetworkInactive")
        defaults.set(true, forKey: "notifyLowTorShare")
        defaults.set(true, forKey: CoreGuardNotificationPreferences.onionKey)
        preferences = CoreGuardNotificationPreferences.load(from: defaults)
        precondition(preferences.allows(.onionUnreachable))
        precondition(!preferences.allows(.networkInactive))
        precondition(!preferences.allows(.lowTorShare(50)))
        preferences.noPeers = false
        preferences.save(to: defaults)
        precondition(
            !CoreGuardNotificationPreferences.load(from: defaults).allows(.noPeers))
        precondition(
            CoreGuardNotificationPreferences.load(from: defaults).allows(
                .warning("mock")))
        preferences = CoreGuardNotificationPreferences.load(from: defaults)
        preferences.quietHoursEnabled = true
        preferences.quietStartHour = 22
        preferences.quietEndHour = 8
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let quietTime = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 23))!
        let daytime = calendar.date(from: DateComponents(year: 2026, month: 1, day: 2, hour: 10))!
        precondition(preferences.isQuiet(at: quietTime, calendar: calendar))
        precondition(!preferences.isQuiet(at: daytime, calendar: calendar))

        var thresholdTracker = CoreGuardAlertTracker()
        _ = thresholdTracker.newlyActiveAlerts(
            connected: true,
            peers: 5,
            networkActive: true,
            onionReachable: true,
            warnings: []
        )
        let thresholdAlerts = thresholdTracker.newlyActiveAlerts(
            connected: true,
            peers: 2,
            networkActive: true,
            onionReachable: true,
            warnings: [],
            syncStalled: true,
            minimumPeers: 3,
            minimumTorPercent: 60,
            torPeers: 1,
            outboundPeers: 3
        )
        precondition(
            thresholdAlerts == [
                .lowPeerCount(3),
                .syncStalled,
                .lowTorShare(60),
            ])
        let zeroPeers = thresholdTracker.newlyActiveAlerts(
            connected: true,
            peers: 0,
            networkActive: true,
            onionReachable: true,
            warnings: [],
            minimumPeers: 3
        )
        precondition(zeroPeers.isEmpty, "Zero peers is part of the same below-threshold condition")

        defaults.set(true, forKey: CoreGuardNotificationPreferences.peersKey)
        var legacy = CoreGuardNotificationPreferences.load(from: defaults)
        precondition(legacy.peerWarningThreshold == 1)
        legacy.peerWarningThreshold = 3
        legacy.peerWarningsEnabled = false
        legacy.save(to: defaults)
        var restored = CoreGuardNotificationPreferences.load(from: defaults)
        precondition(!restored.peerWarningsEnabled && restored.peerWarningThreshold == 3)
        restored.peerWarningsEnabled = true
        precondition(restored.peerWarningThreshold == 3)
        precondition(restored.allows(.noPeers))
        precondition(restored.allows(.lowPeerCount(3)))

        preferences.enabled = false
        precondition(!preferences.allows(.warning("mock")))
    }

    private static func checkAlertTransitions() {
        var tracker = CoreGuardAlertTracker()
        let cleanNode = alertSnapshot(warnings: [])
        precondition(cleanNode.newlyActiveAlerts(using: &tracker) == [])

        let warningNode = alertSnapshot(warnings: ["mock warning"])
        let firstWarning = warningNode.newlyActiveAlerts(using: &tracker)
        precondition(firstWarning == [.warning("mock warning")])
        precondition(
            CoreGuardAlert.warning("mock warning").message()
                == CoreGuardStrings.format("Bitcoin Core warning: %@", "mock warning"))
        precondition(warningNode.newlyActiveAlerts(using: &tracker) == [])
        precondition(cleanNode.newlyActiveAlerts(using: &tracker) == [])
        precondition(warningNode.newlyActiveAlerts(using: &tracker) == firstWarning)

        let unhealthyNode = alertSnapshot(
            peers: 0,
            networkActive: false,
            onionReachable: false,
            warnings: []
        )
        precondition(
            unhealthyNode.newlyActiveAlerts(using: &tracker) == [
                .networkInactive,
                .onionUnreachable,
                .noPeers,
            ]
        )
    }

    private static func checkOutageDelay() {
        let outage = CoreGuardAlert.connectionLost
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let preferences = CoreGuardNotificationPreferences()
        var tracker = CoreGuardAlertTracker()
        var delivery = CoreGuardAlertDelivery()
        let offline = alertSnapshot(connected: false, warnings: [])
        let online = alertSnapshot(warnings: [])
        func update(_ sample: AlertSnapshot, after seconds: TimeInterval) -> Set<CoreGuardAlert> {
            let alerts = sample.newlyActiveAlerts(using: &tracker)
            return delivery.readyToSend(
                newlyActive: alerts, active: tracker.activeAlerts, preferences: preferences,
                at: start.addingTimeInterval(seconds)
            )
        }
        precondition(update(offline, after: 0).isEmpty)
        precondition(delivery.outageDeadline == start.addingTimeInterval(60))
        precondition(update(offline, after: 59).isEmpty)
        precondition(update(online, after: 59).isEmpty)
        precondition(delivery.outageDeadline == nil)

        precondition(update(offline, after: 70).isEmpty)
        precondition(update(offline, after: 129).isEmpty)
        precondition(update(offline, after: 130) == [outage])
        precondition(update(offline, after: 200).isEmpty)

        var muted = preferences
        muted.enabled = false
        let historyAlert = CoreGuardAlert.networkInactive
        precondition(
            delivery.readyToSend(
                newlyActive: [historyAlert], active: [historyAlert], preferences: muted, at: start
            ).isEmpty)
    }

    private static func checkNotificationAuthorizationAndDelivery() async {
        let client = FakeCoreGuardNotificationClient()
        let sender = CoreGuardNotificationSender(client: client)

        let transient = FakeCoreGuardNotificationClient()
        let result: CoreGuardNotificationSender.DeliveryResult = await withCheckedContinuation {
            continuation in
            CoreGuardNotificationSender(client: transient).send("Transient sender") {
                continuation.resume(returning: $0)
            }
            transient.resolveNextAuthorization(granted: true)
        }
        precondition(result == .accepted)

        let denied: CoreGuardNotificationSender.DeliveryResult = await withCheckedContinuation {
            continuation in
            sender.send("Bitcoin Core warning: mock warning") { continuation.resume(returning: $0) }
            precondition(client.authorizationRequests == 1)
            client.resolveNextAuthorization(granted: false)
        }
        precondition(denied == .denied && client.deliveredNotifications.isEmpty)

        let accepted: CoreGuardNotificationSender.DeliveryResult = await withCheckedContinuation {
            continuation in
            sender.send("Bitcoin Core warning: mock warning") { continuation.resume(returning: $0) }
            precondition(client.authorizationRequests == 2)
            client.resolveNextAuthorization(granted: true)
        }
        precondition(accepted == .accepted)
        let delivery = await client.nextDelivery()
        precondition(
            delivery
                == FakeCoreGuardNotificationClient.Delivery(
                    title: "CoreGuard", body: "Bitcoin Core warning: mock warning")
        )

        client.deliveryError = CocoaError(.fileWriteUnknown)
        let failed: CoreGuardNotificationSender.DeliveryResult = await withCheckedContinuation {
            continuation in
            sender.send("Test notification") { continuation.resume(returning: $0) }
            client.resolveNextAuthorization(granted: true)
        }
        precondition(failed == .failed)
    }

    private static func checkSystemNotificationRequest() {
        let center = FakeSystemNotificationCenter()
        let client = SystemCoreGuardNotificationClient(center: center)
        precondition(center.delegate != nil)
        precondition(
            SystemCoreGuardNotificationClient.foregroundPresentationOptions == [.banner, .sound]
        )

        client.requestAuthorization { _ in }
        precondition(center.requestedOptions == [.alert, .sound])

        client.addNotification(title: "CoreGuard", body: "Test warning")
        guard let request = center.addedRequest else {
            preconditionFailure("The system notification request was not submitted")
        }
        precondition(request.identifier.hasPrefix("coreguard-"))
        precondition(request.content.title == "CoreGuard")
        precondition(request.content.body == "Test warning")
        precondition(request.content.sound != nil)
        precondition(request.trigger == nil)
    }

    private static func alertSnapshot(
        connected: Bool = true,
        peers: Int? = 3,
        networkActive: Bool? = true,
        onionReachable: Bool? = true,
        warnings: [String]
    ) -> AlertSnapshot {
        AlertSnapshot(
            connected: connected,
            peers: peers,
            networkActive: networkActive,
            onionReachable: onionReachable,
            warnings: warnings
        )
    }

}

@MainActor
private final class FakeSystemNotificationCenter: CoreGuardUserNotificationCenter {
    private(set) var requestedOptions: UNAuthorizationOptions = []
    private(set) var addedRequest: UNNotificationRequest?
    private(set) var delegate: UNUserNotificationCenterDelegate?

    func requestAuthorization(
        options: UNAuthorizationOptions,
        completionHandler: @escaping @Sendable (Bool, (any Error)?) -> Void
    ) {
        requestedOptions = options
        completionHandler(true, nil)
    }

    func add(
        _ request: UNNotificationRequest,
        withCompletionHandler completionHandler: (@Sendable ((any Error)?) -> Void)?
    ) {
        addedRequest = request
        completionHandler?(nil)
    }

    func setDelegate(_ delegate: UNUserNotificationCenterDelegate?) {
        self.delegate = delegate
    }
}

@MainActor
private final class FakeCoreGuardNotificationClient: CoreGuardNotificationClient {
    struct Delivery: Equatable {
        let title: String
        let body: String
    }

    private var authorizationCompletions: [@Sendable (Bool) -> Void] = []
    private var pendingDeliveryContinuations: [CheckedContinuation<Delivery, Never>] = []
    private var nextDeliveryIndex = 0
    private(set) var authorizationRequests = 0
    private(set) var deliveredNotifications: [Delivery] = []
    var deliveryError: (any Error)?

    func requestAuthorization(completion: @escaping @Sendable (Bool) -> Void) {
        authorizationRequests += 1
        authorizationCompletions.append(completion)
    }

    func addNotification(
        title: String, body: String, completion: (@Sendable ((any Error)?) -> Void)?
    ) {
        let delivery = Delivery(title: title, body: body)
        deliveredNotifications.append(delivery)
        completion?(deliveryError)
        guard !pendingDeliveryContinuations.isEmpty else { return }
        pendingDeliveryContinuations.removeFirst().resume(returning: delivery)
    }

    func nextDelivery() async -> Delivery {
        if nextDeliveryIndex < deliveredNotifications.count {
            defer { nextDeliveryIndex += 1 }
            return deliveredNotifications[nextDeliveryIndex]
        }
        return await withCheckedContinuation { continuation in
            pendingDeliveryContinuations.append(continuation)
            nextDeliveryIndex += 1
        }
    }

    func resolveNextAuthorization(granted: Bool) {
        precondition(!authorizationCompletions.isEmpty)
        authorizationCompletions.removeFirst()(granted)
    }
}

private struct AlertSnapshot {
    let connected: Bool
    let peers: Int?
    let networkActive: Bool?
    let onionReachable: Bool?
    let warnings: [String]

    func newlyActiveAlerts(using tracker: inout CoreGuardAlertTracker) -> Set<CoreGuardAlert> {
        tracker.newlyActiveAlerts(
            connected: connected,
            peers: peers,
            networkActive: networkActive,
            onionReachable: onionReachable,
            warnings: warnings
        )
    }
}
