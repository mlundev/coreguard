import AppKit
import Darwin
import SwiftUI

@MainActor
enum CGAssets {
    static let bitcoinLogo = Bundle.main.url(forResource: "bitcoin-128", withExtension: "png")
        .flatMap(NSImage.init(contentsOf:))

    static let coreGuardLogo: NSImage? = {
        guard let url = Bundle.main.url(forResource: "CoreGuard", withExtension: "icns") else {
            return nil
        }
        return NSImage(contentsOf: url)
    }()
}

@MainActor
@main
final class CoreGuardAppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private static var retainedDelegate: CoreGuardAppDelegate?

    private let node = NodeMonitor()
    private let settings = CoreGuardSettingsModel()
    private let popover = NSPopover()
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?
    private var statusItem: NSStatusItem?
    private var preferencesWindow: NSWindow?
    private var lastStatusContent: String?
    private var lastStatusTooltip: String?
    private var lastStatusBadge: StatusBadge?

    static func main() {
        if CommandLine.arguments.contains(CoreGuardNotificationSmokeTest.commandLineArgument) {
            Darwin.exit(CoreGuardNotificationSmokeTest.run())
        }

        let app = NSApplication.shared
        let delegate = CoreGuardAppDelegate()
        retainedDelegate = delegate
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem?.button {
            button.font = .systemFont(ofSize: 12, weight: .regular)
            button.imagePosition = .imageLeading
            button.imageHugsTitle = true
            button.imageScaling = .scaleProportionallyDown
            button.setAccessibilityLabel(
                CoreGuardStrings.localized("CoreGuard Bitcoin Core status"))
            button.target = self
            button.action = #selector(toggleDashboard(_:))
        }

        let host = NSHostingController(
            rootView: CoreGuardDashboard(
                node: node,
                settings: settings,
                onRefresh: { [weak self] in self?.node.refresh() },
                onConnect: { [weak self] in self?.chooseBitcoinFolder() },
                onSettings: { [weak self] in self?.showPreferences() },
                onConnectionSettings: { [weak self] in self?.showPreferences(tab: .node) },
                onAbout: { [weak self] in self?.showAbout() },
                onQuit: { NSApplication.shared.terminate(nil) }
            )
        )
        host.sizingOptions = []
        popover.contentViewController = host
        popover.behavior = .transient
        popover.delegate = self

        settings.onSave = { [weak self] in self?.applyConnectionSettings() }
        settings.onPreferencesChanged = { [weak self] in self?.updateStatusItem() }
        node.onSnapshot = { [weak self] in self?.updateStatusItem() }
        node.startMonitoring()
        applyConnectionSettings()
        if !settings.hasDataDirectoryAccess
            && !UserDefaults.standard.bool(forKey: "coreguard.didShowWelcome")
        {
            DispatchQueue.main.async { [weak self] in
                guard let self, let button = self.statusItem?.button,
                    button.window != nil, !self.popover.isShown
                else { return }
                self.showDashboard(relativeTo: button)
                if self.popover.isShown {
                    UserDefaults.standard.set(true, forKey: "coreguard.didShowWelcome")
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopMonitoringOutsideClicks()
        popover.performClose(nil)
        node.stopMonitoring()
    }

    private func applyConnectionSettings() {
        node.configure(settings.configuration, profileID: settings.selectedProfileID)
    }

    private func chooseBitcoinFolder() {
        popover.performClose(nil)
        NSApplication.shared.activate()
        settings.chooseDataDirectory()
        if let button = statusItem?.button { showDashboard(relativeTo: button) }
    }

    private func showAbout() {
        popover.performClose(nil)
        NSApplication.shared.activate()
        NSApplication.shared.orderFrontStandardAboutPanel(nil)
    }

    private func showPreferences(tab: CoreGuardPreferencesTab? = nil) {
        stopMonitoringOutsideClicks()

        if popover.isShown {
            popover.animates = false
            popover.close()
        }

        DispatchQueue.main.async { [weak self] in
            NSApplication.shared.activate()
            self?.presentPreferences(tab: tab)
        }
    }

    private func presentPreferences(tab: CoreGuardPreferencesTab?) {
        if let tab, settings.preferencesTab != tab {
            settings.preferencesTab = tab
        }
        if preferencesWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 600, height: 550),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered, defer: false
            )
            window.title = CoreGuardStrings.localized("CoreGuard Settings")
            window.isReleasedWhenClosed = false
            window.contentViewController = NSHostingController(
                rootView: CoreGuardPreferences(
                    settings: settings,
                    node: node,
                    onTorTest: { [weak self] in self?.node.refresh(forceTorCheck: true) }
                )
            )
            window.center()
            preferencesWindow = window
        }
        guard let window = preferencesWindow else { return }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)

    }

    @objc private func toggleDashboard(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(sender)
        } else {
            showDashboard(relativeTo: sender)
        }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        if popover.isShown, let button = statusItem?.button {
            showDashboard(relativeTo: button)
        }
    }

    func popoverDidShow(_ notification: Notification) {
        constrainDashboardToVisibleScreen()
        startMonitoringOutsideClicks()
    }

    func popoverWillClose(_ notification: Notification) {
        stopMonitoringOutsideClicks()
    }

    private func startMonitoringOutsideClicks() {
        stopMonitoringOutsideClicks()
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
            self?.dismissDashboardIfOutside(NSEvent.mouseLocation)
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: clicks) {
            [weak self] event in
            if let window = event.window {
                self?.dismissDashboardIfOutside(
                    window.convertPoint(toScreen: event.locationInWindow))
            }
            return event
        }
    }

    private func dismissDashboardIfOutside(_ point: CGPoint) {
        guard popover.isShown,
            let panel = popover.contentViewController?.view.window,
            !panel.frame.contains(point)
        else { return }

        if let button = statusItem?.button, let position = dashboardPosition(relativeTo: button),
            position.anchor.contains(point)
        {
            return
        }
        popover.performClose(nil)
    }

    private func stopMonitoringOutsideClicks() {
        if let globalClickMonitor { NSEvent.removeMonitor(globalClickMonitor) }
        if let localClickMonitor { NSEvent.removeMonitor(localClickMonitor) }
        globalClickMonitor = nil
        localClickMonitor = nil
    }

    private func showDashboard(relativeTo button: NSStatusBarButton) {
        guard let position = dashboardPosition(relativeTo: button) else { return }
        let size = CoreGuardDashboardPlacement.contentSize(
            preferred: CGSize(
                width: 428, height: node.connected || !settings.hasDataDirectoryAccess ? 438 : 390),
            anchor: position.anchor, visible: position.visible
        )
        guard size.width > 0, size.height > 0 else { return }

        // Giving AppKit the content size before showing keeps SwiftUI layout from
        // resizing the popover during the opening animation.
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popover.contentSize = size
        let bottomEdge: NSRectEdge = button.isFlipped ? .maxY : .minY
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: bottomEdge)
        constrainDashboardToVisibleScreen()
    }

    private func dashboardPosition(relativeTo button: NSStatusBarButton) -> (
        anchor: CGRect, visible: CGRect
    )? {
        guard let window = button.window else { return nil }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let screen =
            NSScreen.screens.first { $0.frame.contains(CGPoint(x: anchor.midX, y: anchor.midY)) }
            ?? window.screen ?? NSScreen.main
        guard let screen else { return nil }
        return (anchor, screen.visibleFrame)
    }

    private func constrainDashboardToVisibleScreen() {
        guard popover.isShown, let button = statusItem?.button,
            let position = dashboardPosition(relativeTo: button),
            let window = popover.contentViewController?.view.window,
            window !== button.window
        else { return }

        // Keep the popover close to its anchor and within the visible screen.
        let frame = CoreGuardDashboardPlacement.constrained(
            window.frame, anchor: position.anchor, visible: position.visible
        )
        if !frame.isEmpty && frame != window.frame {
            if frame.size == window.frame.size {
                window.setFrameOrigin(frame.origin)
            } else {
                window.setFrame(frame, display: true)
            }
        }
    }

    private func updateStatusItem() {
        guard let button = statusItem?.button else { return }
        let badge: StatusBadge
        let status: String
        if !settings.hasDataDirectoryAccess {
            badge = .offline
            status = CoreGuardStrings.localized("Connect to Bitcoin Core")
        } else if !node.connected {
            badge = node.lastUpdated == nil ? .syncing : .offline
            status = CoreGuardStrings.localized(
                node.lastUpdated == nil ? "Connecting…" : "Disconnected")
        } else if !node.operationalWarnings.isEmpty {
            badge = .warning
            status = CoreGuardStrings.localized("Attention needed")
        } else {
            badge = node.isSyncUnverified ? .warning : (node.isSynced ? .none : .syncing)
            status = node.syncHealthLabel
        }

        let display = settings.menuBarDisplay
        let title = node.menuBarValue(for: display)
        var tooltipParts = [settings.activeProfile.name, status]
        if !title.isEmpty {
            tooltipParts.append("\(display.title) \(title)")
        }
        let tooltip = tooltipParts.joined(separator: " · ")
        if lastStatusBadge != badge {
            button.image = menuBarIcon(badge: badge)
            lastStatusBadge = badge
        }
        if lastStatusContent != title {
            button.title = title
            button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
            lastStatusContent = title
        }
        if lastStatusTooltip != tooltip {
            button.toolTip = tooltip
            button.setAccessibilityValue(tooltip)
            lastStatusTooltip = tooltip
        }
    }
    private func menuBarIcon(badge: StatusBadge) -> NSImage? {
        guard let logo = CGAssets.bitcoinLogo else {
            return NSImage(
                systemSymbolName: "bitcoinsign.circle.fill", accessibilityDescription: nil)
        }
        let size = NSSize(width: 18, height: 18)
        return NSImage(size: size, flipped: false) { bounds in
            logo.draw(
                in: bounds.insetBy(dx: 0.5, dy: 0.5), from: .zero, operation: .sourceOver,
                fraction: 1)
            if let color = badge.color {
                NSColor.windowBackgroundColor.setFill()
                NSBezierPath(ovalIn: NSRect(x: 11, y: 0, width: 7, height: 7)).fill()
                color.setFill()
                NSBezierPath(ovalIn: NSRect(x: 12, y: 1, width: 5, height: 5)).fill()
            }
            return true
        }
    }

    private enum StatusBadge {
        case none, syncing, warning, offline

        var color: NSColor? {
            switch self {
            case .none: nil
            case .syncing: .systemBlue
            case .warning: .systemOrange
            case .offline: .systemGray
            }
        }
    }
}
