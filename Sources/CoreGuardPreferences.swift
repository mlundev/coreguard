import AppKit
import SwiftUI

struct CoreGuardPreferences: View {
    @Bindable var settings: CoreGuardSettingsModel
    let node: NodeMonitor
    let onTorTest: () -> Void
    var body: some View {
        TabView(
            selection: Binding(
                get: { settings.preferencesTab },
                set: { tab in
                    guard settings.preferencesTab != tab else { return }
                    DispatchQueue.main.async {
                        guard settings.preferencesTab != tab else { return }
                        settings.preferencesTab = tab
                    }
                }
            )
        ) {
            generalSettings
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(CoreGuardPreferencesTab.general)
            nodeSettings
                .tabItem { Label("Node", systemImage: "link") }
                .tag(CoreGuardPreferencesTab.node)
            notificationSettings
                .tabItem { Label("Notifications", systemImage: "bell") }
                .tag(CoreGuardPreferencesTab.notifications)
        }
        .controlSize(.regular)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minWidth: 560, idealWidth: 600, minHeight: 445, idealHeight: 550)
    }

    private var nodeSettings: some View {
        VStack(spacing: 0) {
            Form {
                Section("Connection") {
                    LabeledContent(
                        "Bitcoin Core",
                        value: node.connected
                            ? CoreGuardStrings.localized("Connected") : node.connectionStatusLabel)
                    LabeledContent("Bitcoin data folder") {
                        Button("Choose folder…", action: settings.chooseDataDirectory)
                    }
                    if !settings.dataDirectory.isEmpty { pathLabel(settings.dataDirectory) }
                    if let error = settings.folderError { errorLabel(error) }
                    DisclosureGroup("Advanced RPC settings") {
                        expandedSettings {
                            expandedField("Bitcoin network") {
                                Picker("Bitcoin network", selection: $settings.network) {
                                    ForEach(BitcoinCoreNetwork.allCases) { network in
                                        Text(network.title).tag(network)
                                    }
                                }
                                .labelsHidden()
                            }
                            expandedField("Custom RPC port") {
                                TextField(
                                    "", text: $settings.rpcPort,
                                    prompt: Text(String(settings.network.port))
                                )
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 140)
                                .accessibilityLabel(Text("Custom RPC port"))
                            }
                        }
                    }
                }
                Section("Node profile") {
                    if settings.profiles.count > 1 {
                        Picker(
                            "Node profile",
                            selection: Binding(
                                get: { settings.selectedProfileID }, set: selectProfile
                            )
                        ) {
                            ForEach(settings.profiles) { profile in
                                Text(profile.name).tag(profile.id)
                            }
                        }
                    }
                    TextField("Profile name", text: $settings.profileName)
                    DisclosureGroup("Manage profiles") {
                        expandedSettings {
                            Button("New profile", systemImage: "plus") {
                                settings.addProfile()
                            }
                            Button("Duplicate profile", systemImage: "plus.square.on.square") {
                                settings.addProfile(duplicating: true)
                            }
                            if settings.profiles.count > 1 {
                                Divider()
                                Button(
                                    "Remove profile", systemImage: "trash", role: .destructive,
                                    action: removeProfile)
                            }
                        }
                        .disabled(settings.hasEdits)
                    }
                }
                Section {
                    DisclosureGroup {
                        torSettings
                    } label: {
                        LabeledContent("Tor integration", value: node.torControlStatusLabel)
                    }
                }
            }
            .formStyle(.grouped)
            if settings.hasEdits || settings.error != nil {
                Divider()
                HStack(spacing: 16) {
                    if let error = settings.error { errorLabel(error) }
                    Spacer()
                    Button("Apply changes", action: settings.save)
                        .buttonStyle(.borderedProminent)
                        .disabled(!settings.hasEdits)
                        .keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
        }
    }

    private var torSettings: some View {
        expandedSettings {
            expandedField("Tor ControlPort") {
                TextField("", text: $settings.torPort)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 140)
                    .accessibilityLabel(Text("Tor ControlPort"))
            }
            expandedField("Tor cookie file") {
                VStack(alignment: .leading, spacing: 9) {
                    if !settings.torCookiePath.isEmpty { pathLabel(settings.torCookiePath) }
                    torCookieAccessStatus
                    Button("Choose…", action: settings.chooseTorCookie)
                }
            }
            Divider()
            expandedField("Tor Control") {
                VStack(alignment: .leading, spacing: 10) {
                    Text(node.torControlStatusLabel).foregroundStyle(.secondary)

                    if let snapshot = node.lastTorTest, !node.isTestingTor {
                        torDiagnosticResults(snapshot)
                    }
                    if node.isTestingTor {
                        ProgressView("Testing Tor setup…")
                    } else {
                        Button("Test Tor setup", action: onTorTest)
                            .disabled(!node.canTestTor || settings.hasEdits)
                    }
                }
            }
        }
    }

    private var torCookieAccessStatus: some View {
        VStack(alignment: .leading, spacing: 5) {
            if settings.hasPersistentTorCookieAccess {
                Label("Folder access granted", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else if settings.hasTorCookieAccess {
                Label("File access granted", systemImage: "exclamationmark.circle")
                    .foregroundStyle(.orange)

                Text("Choose the containing folder to retain access when Tor replaces its cookie.")
                    .foregroundStyle(.secondary)
            } else if !settings.torCookiePath.isEmpty {
                Label("Access must be granted again", systemImage: "exclamationmark.circle.fill")
                    .foregroundStyle(.orange)
            } else {
                Label("Cookie not selected", systemImage: "minus.circle")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func torDiagnosticRow(
        _ title: String, result: Bool?, detail: String? = nil
    ) -> some View {
        HStack(spacing: 8) {
            Text(CoreGuardStrings.localized(title))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Image(
                systemName: result == true
                    ? "checkmark.circle.fill"
                    : result == false
                        ? "exclamationmark.circle.fill"
                        : "minus.circle"
            )
            .foregroundStyle(
                result == true
                    ? Color.green
                    : result == false
                        ? Color.orange
                        : Color.secondary
            )
            .accessibilityHidden(true)

            Text(
                detail
                    ?? CoreGuardStrings.localized(
                        result == true
                            ? "Ready"
                            : result == false
                                ? "Unavailable"
                                : "Not checked"
                    )
            )
            .foregroundStyle(.secondary)
        }
        .font(.callout)
    }

    private func torDiagnosticResults(
        _ snapshot: CoreGuardSnapshot
    ) -> some View {
        let status = snapshot.torControlStatus
        let control: Bool? =
            switch status {
            case .available, .authenticated, .listenerDataUnavailable, .authenticationFailed,
                .socksListenerMismatch, .streamDataUnavailable:
                true
            case .controlPortUnavailable:
                false
            default:
                nil
            }

        let authentication: Bool? =
            switch status {
            case .available, .authenticated, .listenerDataUnavailable, .socksListenerMismatch,
                .streamDataUnavailable:
                true
            case .authenticationFailed:
                false
            default:
                nil
            }

        let listener: Bool? =
            switch status {
            case .available, .streamDataUnavailable:
                true
            case .socksListenerMismatch, .listenerDataUnavailable:
                false
            default:
                nil
            }

        let streams: Bool? =
            switch status {
            case .available:
                true
            case .streamDataUnavailable:
                false
            default:
                nil
            }

        return VStack(alignment: .leading, spacing: 9) {
            torDiagnosticRow(
                "Bitcoin Core", result: snapshot.connected)

            torDiagnosticRow(
                "SOCKS5", result: snapshot.socksProxyReady)

            torDiagnosticRow(
                "Tor ControlPort", result: control)

            torDiagnosticRow(
                "SAFECOOKIE", result: authentication)

            torDiagnosticRow(
                "Tor bootstrap",
                result: snapshot.torBootstrapProgress.map { $0 == 100 },
                detail: snapshot.torBootstrapProgress.map {
                    (Double($0) / 100).formatted(.percent.precision(.fractionLength(0)))
                })

            torDiagnosticRow(
                "Tor circuit",
                result: snapshot.torCircuitEstablished)

            torDiagnosticRow(
                "SOCKS listener", result: listener)

            torDiagnosticRow(
                "Tor stream data", result: streams)

            torDiagnosticRow(
                "Onion", result: snapshot.onionReachable)

            Divider()

            if !snapshot.connected {
                Text(
                    CoreGuardStrings.localized(
                        snapshot.connectionIssue ?? "RPC unavailable")
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if status != .available && status != .authenticated {
                Text(CoreGuardStrings.localized(status.localizationKey))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let date = node.lastTorTestDate {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        Text("Last test:")
                        Text(date, format: .dateTime.day().month().hour().minute().second())
                    }
                    .fixedSize(horizontal: true, vertical: false)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Last test:")
                        Text(date, format: .dateTime.day().month().hour().minute().second())
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var notificationSettings: some View {
        Form {
            Section("Notifications") {
                Toggle("Enable notifications", isOn: notificationBinding(\.enabled))
                if let permission = settings.notificationPermission {
                    LabeledContent(
                        "macOS permission", value: CoreGuardStrings.localized(permission.rawValue))
                }
                Button("Send test notification", action: node.sendTestNotification)
                    .disabled(node.notificationTestStatus == .sending)
                if let status = node.notificationTestStatus {
                    Text(CoreGuardStrings.localized(status.rawValue))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Notify me about") {
                Group {
                    Toggle(isOn: notificationBinding(\.nodeUnavailable)) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Connection lost")
                            if settings.notificationPreferences.nodeUnavailable {
                                Text("Notify after one minute offline.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 3)
                    Toggle("Warnings from Bitcoin Core", isOn: notificationBinding(\.warnings))
                    Toggle("Synchronization stalled", isOn: notificationBinding(\.syncStalled))
                }
                .disabled(!settings.notificationPreferences.enabled)
                DisclosureGroup("Advanced alerts") {
                    expandedSettings {
                        if settings.notificationPreferences.syncStalled {
                            Stepper(
                                value: notificationBinding(\.syncStallMinutes), in: 15...360,
                                step: 15
                            ) {
                                Text(
                                    CoreGuardStrings.format(
                                        "Sync stall after %d minutes",
                                        settings.notificationPreferences.syncStallMinutes))
                            }
                            Divider()
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            Toggle(
                                "Too few peers", isOn: notificationBinding(\.peerWarningsEnabled))
                            if settings.notificationPreferences.peerWarningsEnabled {
                                Stepper(
                                    value: notificationBinding(\.peerWarningThreshold),
                                    in: 1...50
                                ) {
                                    Text(
                                        CoreGuardStrings.format(
                                            "Notify below %d peers",
                                            settings.notificationPreferences.peerWarningThreshold))
                                }
                                .padding(.leading, 12)
                            }
                        }
                        if torAlertsAvailable {
                            Divider()
                            Toggle(
                                "Onion unreachable", isOn: notificationBinding(\.onionUnreachable))
                        }
                    }
                }
                .disabled(!settings.notificationPreferences.enabled)
            }
            Section("Quiet hours") {
                Toggle("Quiet hours", isOn: notificationBinding(\.quietHoursEnabled))
                if settings.notificationPreferences.quietHoursEnabled {
                    expandedSettings {
                        hourPicker("Quiet from", keyPath: \.quietStartHour)
                        hourPicker("Quiet until", keyPath: \.quietEndHour)
                    }
                }
            }
            .disabled(!settings.notificationPreferences.enabled)
        }
        .formStyle(.grouped)
        .task(id: node.notificationTestStatus) {
            await settings.refreshNotificationPermission()
        }
        .task {
            for await _ in NotificationCenter.default.notifications(
                named: NSApplication.didBecomeActiveNotification
            ).map({ _ in () }) {
                await settings.refreshNotificationPermission()
            }
        }
    }

    private var torAlertsAvailable: Bool {
        !settings.torCookiePath.isEmpty || node.onionProxy?.isEmpty == false
            || node.onionReachable == true
    }

    private var generalSettings: some View {
        Form {
            Section("Menu bar") {
                Picker(
                    "Menu bar shows",
                    selection: Binding(
                        get: { settings.menuBarDisplay }, set: { settings.setMenuBarDisplay($0) }
                    )
                ) {
                    ForEach(CoreGuardMenuBarDisplay.allCases) { display in
                        Text(display.title).tag(display)
                    }
                }
                LabeledContent("Menu bar preview") {
                    menuBarPreview
                }
                if settings.menuBarDisplay != .health && !node.connected {
                    Text("Values appear when CoreGuard connects to Bitcoin Core.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if (settings.menuBarDisplay == .torPeerCount
                    || settings.menuBarDisplay == .torVerification)
                    && node.torControlStatus != .available
                {
                    Text("The Tor count appears when CoreGuard can confirm active Tor peers.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Login") {
                Toggle(
                    "Start CoreGuard at login",
                    isOn: Binding(
                        get: { settings.launchAtLogin }, set: { settings.setLaunchAtLogin($0) }
                    ))
                if let error = settings.launchError { errorLabel(error) }
            }
            Section {
                DisclosureGroup("Privacy") {
                    expandedSettings {

                        privacyParagraph(
                            "On your Mac",
                            "CoreGuard keeps your settings, node profiles, recent measurements, and alerts on this Mac. It reads the Bitcoin Core and Tor cookies locally to connect to those services."
                        )
                        Divider()
                        privacyParagraph(
                            "Clear your history",
                            "You can clear saved measurements and alerts from Node History and Recent Alerts in the menu bar panel."
                        )
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var menuBarPreview: some View {
        let value = node.menuBarValue(for: settings.menuBarDisplay)
        return HStack(spacing: 5) {
            if let logo = CGAssets.bitcoinLogo {
                Image(nsImage: logo)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "bitcoinsign.circle.fill")
                    .accessibilityHidden(true)
            }
            if !value.isEmpty {
                Text(value)
                    .font(.callout.monospacedDigit())
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityLabel(value.isEmpty ? Text("Icon only") : Text(value))
    }

    private func expandedSettings<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 16, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6)
            .padding(.top, 14)
            .padding(.bottom, 12)
    }

    private func expandedField<Content: View>(
        _ title: LocalizedStringKey, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.callout.weight(.medium))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func privacyParagraph(
        _ heading: LocalizedStringKey, _ description: LocalizedStringKey
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(heading)
                .font(.callout.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(description)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func errorLabel(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle").foregroundStyle(.red)
    }

    private func pathLabel(_ path: String) -> some View {
        Text(path)
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .truncationMode(.middle)
            .textSelection(.enabled)
    }

    private func selectProfile(_ id: UUID) {
        guard id != settings.selectedProfileID else { return }
        if settings.hasEdits {
            let alert = NSAlert()
            alert.messageText = CoreGuardStrings.localized("Discard unsaved changes?")
            alert.addButton(withTitle: CoreGuardStrings.localized("Cancel"))
            alert.addButton(withTitle: CoreGuardStrings.localized("Discard changes"))
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        settings.selectProfile(id)
    }

    private func removeProfile() {
        let alert = NSAlert()
        alert.messageText = CoreGuardStrings.localized("Remove profile?")
        alert.informativeText = CoreGuardStrings.format(
            "CoreGuard will remove the settings for %@.", settings.activeProfile.name)
        alert.addButton(withTitle: CoreGuardStrings.localized("Cancel"))
        alert.addButton(withTitle: CoreGuardStrings.localized("Remove profile"))
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        settings.removeSelectedProfile()
    }

    private func hourPicker(
        _ title: String,
        keyPath: WritableKeyPath<CoreGuardNotificationPreferences, Int>
    ) -> some View {
        Picker(
            title,
            selection: notificationBinding(keyPath)
        ) {
            ForEach(0..<24, id: \.self) { hour in
                Text(String(format: "%02d:00", hour)).tag(hour)
            }
        }
        .accessibilityIdentifier("coreguard.settings.notifications.\(title)")
    }

    private func notificationBinding<Value>(
        _ keyPath: WritableKeyPath<CoreGuardNotificationPreferences, Value>
    ) -> Binding<Value> {
        Binding(
            get: { settings.notificationPreferences[keyPath: keyPath] },
            set: { settings.setNotificationPreference(keyPath, to: $0) }
        )
    }

}
