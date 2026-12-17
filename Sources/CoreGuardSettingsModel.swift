import AppKit
import Observation
import ServiceManagement
import UserNotifications

enum CoreGuardPreferencesTab: Hashable {
    case general, node, notifications
}

@MainActor
@Observable
final class CoreGuardSettingsModel {
    private(set) var profiles: [CoreGuardNodeProfile]
    private(set) var selectedProfileID: UUID
    private(set) var hasDataDirectoryAccess = false
    private(set) var folderError: String?
    private(set) var error: String?
    private(set) var launchError: String?
    private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    private(set) var menuBarDisplay = CoreGuardMenuBarDisplay.load()
    private(set) var notificationPermission: NotificationPermission?
    private(set) var notificationPreferences = CoreGuardNotificationPreferences.load()
    var profileName = ""
    var preferencesTab = CoreGuardPreferencesTab.general
    var network = BitcoinCoreNetwork.mainnet
    var rpcPort = ""
    var torPort = ""
    @ObservationIgnored var onSave: (() -> Void)?
    @ObservationIgnored var onPreferencesChanged: (() -> Void)?

    private var scopedDataDirectory: URL?
    private var scopedTorCookie: URL?

    var activeProfile: CoreGuardNodeProfile {
        profiles.first { $0.id == selectedProfileID } ?? profiles[0]
    }

    var dataDirectory: String { scopedDataDirectory?.path ?? activeProfile.dataDirectory }
    var torCookiePath: String {
        resolvedTorCookiePath ?? activeProfile.torCookiePath
    }

    var hasTorCookieAccess: Bool {
        scopedTorCookie != nil
    }

    var hasPersistentTorCookieAccess: Bool {
        guard let scopedTorCookie else { return false }
        return Self.isDirectory(scopedTorCookie)
    }

    private var resolvedTorCookiePath: String? {
        guard let scopedTorCookie else { return nil }

        return Self.cookiePath(
            in: scopedTorCookie,
            previousPath: activeProfile.torCookiePath
        )
    }

    static func isDirectory(_ resource: URL) -> Bool {
        (try? resource.resourceValues(forKeys: [.isDirectoryKey]))?
            .isDirectory == true
    }

    static func cookiePath(
        in resource: URL, previousPath: String
    ) -> String {
        guard isDirectory(resource) else {
            return resource.path
        }

        let filename =
            previousPath.isEmpty
            ? "control_auth_cookie"
            : URL(fileURLWithPath: previousPath).lastPathComponent

        let validFilename =
            !filename.isEmpty && filename != "."
            && filename != ".." && filename != "/"

        return resource.appendingPathComponent(
            validFilename ? filename : "control_auth_cookie",
            isDirectory: false
        ).path
    }

    static func isValidTorCookie(at path: String) -> Bool {
        guard let data = try? CoreGuardTorCookie.read(path: path) else {
            return false
        }

        return data.count == 32
    }

    var configuration: CoreGuardConfiguration? {
        guard let scopedDataDirectory else { return nil }
        let profile = activeProfile
        return CoreGuardConfiguration(
            dataDirectory: scopedDataDirectory.path,
            torControlPort: profile.torControlPort,
            torCookiePath: resolvedTorCookiePath ?? "",
            network: profile.network ?? .mainnet,
            rpcPort: profile.rpcPort
        )
    }

    isolated deinit {
        scopedDataDirectory?.stopAccessingSecurityScopedResource()
        scopedTorCookie?.stopAccessingSecurityScopedResource()
    }

    init() {
        let state = CoreGuardNodeProfileStore.load()
        profiles = state.profiles
        selectedProfileID = state.selectedID
        loadActiveProfile()
    }

    enum NotificationPermission: String {
        case pending = "Permission not requested"
        case blocked = "Disabled in System Settings"
        case allowed = "Banners allowed"
        case noBanners = "Allowed without banners"
    }

    func refreshNotificationPermission() async {
        let system = await UNUserNotificationCenter.current().notificationSettings()
        guard !Task.isCancelled else { return }
        switch system.authorizationStatus {
        case .notDetermined: notificationPermission = .pending
        case .denied: notificationPermission = .blocked
        default:
            notificationPermission =
                system.alertSetting == .enabled && system.alertStyle != .none
                ? .allowed : .noBanners
        }
    }

    func setNotificationPreference<Value>(
        _ keyPath: WritableKeyPath<CoreGuardNotificationPreferences, Value>, to value: Value
    ) {
        notificationPreferences[keyPath: keyPath] = value
        notificationPreferences.save()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = SMAppService.mainApp.status == .enabled
            launchError = nil
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            launchError = CoreGuardStrings.localized(
                "Could not update the login item. Check System Settings.")
        }
    }

    func setMenuBarDisplay(_ display: CoreGuardMenuBarDisplay) {
        guard menuBarDisplay != display else { return }
        menuBarDisplay = display
        UserDefaults.standard.set(display.rawValue, forKey: CoreGuardMenuBarDisplay.defaultsKey)

        DispatchQueue.main.async { [weak self] in
            self?.onPreferencesChanged?()
        }
    }

    func selectProfile(_ id: UUID) {
        guard selectedProfileID != id, profiles.contains(where: { $0.id == id }) else { return }
        selectedProfileID = id
        loadActiveProfile()
        persist()
    }

    func addProfile(duplicating: Bool = false) {
        let current = activeProfile
        let profile = CoreGuardNodeProfile(
            name: CoreGuardStrings.format("Node %d", profiles.count + 1),
            network: duplicating ? current.network : nil,
            rpcPort: duplicating ? current.rpcPort : nil,
            dataDirectory: duplicating ? dataDirectory : "",
            torControlPort: duplicating ? current.torControlPort : 9051,
            torCookiePath: duplicating ? torCookiePath : ""
        )
        if duplicating {
            for kind in Resource.allCases {
                let bookmark = UserDefaults.standard.data(forKey: kind.key(current.id))
                UserDefaults.standard.set(bookmark, forKey: kind.key(profile.id))
            }
        }
        profiles.append(profile)
        selectProfile(profile.id)
    }

    func removeSelectedProfile() {
        guard profiles.count > 1,
            let index = profiles.firstIndex(where: { $0.id == selectedProfileID })
        else { return }
        for kind in Resource.allCases {
            UserDefaults.standard.removeObject(forKey: kind.key(selectedProfileID))
        }
        CoreGuardNodeProfileStore.clearHistory(for: selectedProfileID)
        profiles.remove(at: index)
        selectProfile(profiles[min(index, profiles.count - 1)].id)
    }

    func chooseDataDirectory() { choose(.bitcoin) }
    func chooseTorCookie() { choose(.tor) }

    private func choose(_ resource: Resource) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = resource == .tor
        panel.canChooseDirectories = true
        panel.showsHiddenFiles = resource == .tor
        panel.prompt = CoreGuardStrings.localized("Choose")
        panel.message = CoreGuardStrings.localized(
            resource == .bitcoin
                ? "Choose the Bitcoin Core data directory."
                : "Choose the Tor ControlPort cookie file or its containing folder.")
        let currentPath = resource == .bitcoin ? dataDirectory : torCookiePath
        if !currentPath.isEmpty {
            let url = URL(fileURLWithPath: currentPath, isDirectory: resource == .bitcoin)
            panel.directoryURL = resource == .bitcoin ? url : url.deletingLastPathComponent()
        } else if resource == .bitcoin {
            let location = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
            if FileManager.default.fileExists(atPath: location.path) {
                panel.directoryURL = location
            }
        }

        guard panel.runModal() == .OK, let url = panel.url else { return }
        let failure = CoreGuardStrings.localized(
            resource == .bitcoin
                ? "CoreGuard could not save access to that folder."
                : "CoreGuard could not save access to that file or folder.")
        do {
            let bookmark = try url.bookmarkData(options: Self.readOnlyBookmark)
            guard let index = profiles.firstIndex(where: { $0.id == selectedProfileID }),
                let scopedURL = resolve(bookmark, key: resource.key(selectedProfileID))
            else {
                if resource == .bitcoin { folderError = failure } else { error = failure }
                return
            }
            if resource == .tor {
                let candidatePath = Self.cookiePath(
                    in: scopedURL,
                    previousPath: profiles[index].torCookiePath
                )

                guard Self.isValidTorCookie(at: candidatePath) else {
                    scopedURL.stopAccessingSecurityScopedResource()
                    error = CoreGuardStrings.localized("Invalid or unreadable Tor cookie file.")
                    return
                }
            }

            UserDefaults.standard.set(bookmark, forKey: resource.key(selectedProfileID))
            switch resource {
            case .bitcoin:
                scopedDataDirectory?.stopAccessingSecurityScopedResource()
                scopedDataDirectory = scopedURL
                profiles[index].dataDirectory = scopedURL.path
                hasDataDirectoryAccess = true
                folderError = nil
            case .tor:
                scopedTorCookie?.stopAccessingSecurityScopedResource()
                scopedTorCookie = scopedURL
                profiles[index].torCookiePath = Self.cookiePath(
                    in: scopedURL,
                    previousPath: profiles[index].torCookiePath
                )
                error = nil
            }
            persist()
        } catch {
            if resource == .bitcoin { folderError = failure } else { self.error = failure }
        }
    }

    private func loadActiveProfile() {
        scopedDataDirectory?.stopAccessingSecurityScopedResource()
        scopedTorCookie?.stopAccessingSecurityScopedResource()
        let profile = activeProfile
        profileName = profile.name
        network = profile.network ?? .mainnet
        rpcPort = profile.rpcPort.map(String.init) ?? ""
        torPort = String(profile.torControlPort)
        scopedDataDirectory = savedURL(for: .bitcoin)
        scopedTorCookie = savedURL(for: .tor)
        hasDataDirectoryAccess = scopedDataDirectory != nil
        folderError = nil
        error = nil
    }

    private func savedURL(for resource: Resource) -> URL? {
        let key = resource.key(selectedProfileID)
        guard let bookmark = UserDefaults.standard.data(forKey: key) else { return nil }
        return resolve(bookmark, key: key, refreshIfStale: true)
    }

    private static let readOnlyBookmark: URL.BookmarkCreationOptions = [
        .withSecurityScope, .securityScopeAllowOnlyReadAccess,
    ]

    private func resolve(_ bookmark: Data, key: String, refreshIfStale: Bool = false) -> URL? {
        var stale = false
        guard
            let url = try? URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope, .withoutUI],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ), url.startAccessingSecurityScopedResource()
        else { return nil }
        if stale && refreshIfStale,
            let renewed = try? url.bookmarkData(options: Self.readOnlyBookmark)
        {
            UserDefaults.standard.set(renewed, forKey: key)
        }
        return url
    }

    var hasEdits: Bool {
        let profile = activeProfile
        return profileName != profile.name || network != (profile.network ?? .mainnet)
            || rpcPort != (profile.rpcPort.map(String.init) ?? "")
            || torPort != String(profile.torControlPort)
    }

    func save() {
        let portText = rpcPort.trimmingCharacters(in: .whitespacesAndNewlines)
        let bitcoinPort = Int(portText)
        guard portText.isEmpty || bitcoinPort.map({ (1...65535).contains($0) }) == true else {
            error = CoreGuardStrings.localized("The Bitcoin RPC port must be between 1 and 65535.")
            return
        }
        guard let port = Int(torPort), (1...65535).contains(port) else {
            error = CoreGuardStrings.localized("Tor ControlPort must be a number from 1 to 65535.")
            return
        }
        guard let index = profiles.firstIndex(where: { $0.id == selectedProfileID }) else { return }
        let name = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        profileName = name.isEmpty ? CoreGuardStrings.localized("Bitcoin node") : name
        rpcPort = bitcoinPort.map(String.init) ?? ""
        profiles[index].name = profileName
        profiles[index].network = network
        profiles[index].rpcPort = bitcoinPort
        profiles[index].torControlPort = port
        error = nil
        persist()
    }

    private func persist() {
        CoreGuardNodeProfileStore.save(profiles, selectedID: selectedProfileID)
        onSave?()
    }

    private enum Resource: CaseIterable {
        case bitcoin, tor

        func key(_ id: UUID) -> String {
            let prefix = self == .bitcoin ? "dataDirectoryBookmark" : "torCookieBookmark"
            return "coreguard.\(prefix).\(id.uuidString)"
        }
    }
}
