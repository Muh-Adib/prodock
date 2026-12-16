import AppKit
import SwiftUI
import Combine
import DiskArbitration
import UserNotifications
import ProDockCore

private func diskAppearedCallback(disk: DADisk, context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    let delegate = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
    DispatchQueue.main.async {
        delegate.handleDiskArbitrationEvent()
    }
}

private func diskDisappearedCallback(disk: DADisk, context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    let delegate = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
    DispatchQueue.main.async {
        delegate.handleDiskArbitrationEvent()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var mainWindow: NSWindow?
    private var daSession: DASession?
    private var cancellables = Set<AnyCancellable>()

    let viewModel = AppViewModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        setupStatusItem()
        setupPopover()
        setupCallbacks()
        setupWorkspaceObservers()
        setupDiskArbitration()
        requestNotificationPermissionIfBundled()
        bindStatusIcon()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let session = daSession {
            DASessionSetDispatchQueue(session, nil)
        }
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(handleStatusBarClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateStatusItemAppearance()
    }

    private func setupPopover() {
        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        let rootView = MenuBarPopoverView(viewModel: viewModel)
        popover.contentViewController = NSHostingController(rootView: rootView)
    }

    private func setupCallbacks() {
        viewModel.onOpenMainWindow = { [weak self] section in
            self?.openMainWindow(section: section)
        }
        viewModel.onQuit = {
            NSApp.terminate(nil)
        }
    }

    private func bindStatusIcon() {
        viewModel.$snapshots
            .combineLatest(viewModel.$busyPoolIDs)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in
                self?.updateStatusItemAppearance()
            }
            .store(in: &cancellables)
    }

    private func updateStatusItemAppearance() {
        guard let button = statusItem.button else { return }
        let info = viewModel.overallMenuBarIcon
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [info.color]))
        let img = NSImage(systemSymbolName: info.symbol, accessibilityDescription: "ProDock")?
            .withSymbolConfiguration(config)
        img?.isTemplate = false
        button.image = img
        button.toolTip = info.tooltip

        let activeHoldersCount = viewModel.externalSnapshots.reduce(0) { $0 + $1.activeHolders.count }
        button.title = activeHoldersCount > 0 ? " \(activeHoldersCount)" : ""
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu(from: sender)
        } else {
            togglePopover()
        }
    }

    private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
            viewModel.setForegroundActive(false)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
            viewModel.setForegroundActive(true)
        }
    }

    private func showContextMenu(from button: NSStatusBarButton) {
        let menu = NSMenu()

        let openItem = NSMenuItem(title: "Buka ProDock...", action: #selector(contextOpenMain), keyEquivalent: "o")
        openItem.target = self
        menu.addItem(openItem)
        menu.addItem(.separator())

        let externals = viewModel.externalSnapshots
        if externals.isEmpty {
            let item = NSMenuItem(title: "Mode Internal-Only (0 SSD eksternal)", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        } else {
            for snap in externals {
                if snap.targetMounted {
                    let ejectItem = NSMenuItem(
                        title: "Safe Eject: \(snap.pool.name)",
                        action: #selector(contextEjectPool(_:)),
                        keyEquivalent: ""
                    )
                    ejectItem.target = self
                    ejectItem.representedObject = snap.pool.id
                    menu.addItem(ejectItem)
                } else if snap.hostConnected {
                    let mountItem = NSMenuItem(
                        title: "Mount Aman: \(snap.pool.name)",
                        action: #selector(contextMountPool(_:)),
                        keyEquivalent: ""
                    )
                    mountItem.target = self
                    mountItem.representedObject = snap.pool.id
                    menu.addItem(mountItem)
                } else {
                    let offItem = NSMenuItem(
                        title: "\(snap.pool.name) (\(snap.phase.badgeText))",
                        action: nil,
                        keyEquivalent: ""
                    )
                    offItem.isEnabled = false
                    menu.addItem(offItem)
                }
            }

            if externals.contains(where: { $0.targetMounted || $0.hostConnected }) {
                menu.addItem(.separator())
                let ejectAll = NSMenuItem(title: "Eject Semua SSD", action: #selector(contextEjectAll), keyEquivalent: "")
                ejectAll.target = self
                menu.addItem(ejectAll)
            }
        }

        menu.addItem(.separator())
        let reposItem = NSMenuItem(title: "Repos & Projections...", action: #selector(contextOpenRepos), keyEquivalent: "r")
        reposItem.target = self
        menu.addItem(reposItem)

        let cacheItem = NSMenuItem(title: "Cache & Build Artifacts...", action: #selector(contextOpenCache), keyEquivalent: "k")
        cacheItem.target = self
        menu.addItem(cacheItem)

        let contextItem = NSMenuItem(title: "Context & Roadmap...", action: #selector(contextOpenContext), keyEquivalent: "j")
        contextItem.target = self
        menu.addItem(contextItem)

        let logsItem = NSMenuItem(title: "SSD Health & Debug Log...", action: #selector(contextOpenLogs), keyEquivalent: "l")
        logsItem.target = self
        menu.addItem(logsItem)

        let quitItem = NSMenuItem(title: "Keluar ProDock", action: #selector(contextQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func contextOpenMain() {
        openMainWindow(section: .drivesGuard)
    }

    @objc private func contextOpenRepos() {
        openMainWindow(section: .reposProjections)
    }

    @objc private func contextOpenCache() {
        openMainWindow(section: .cacheArtifacts)
    }

    @objc private func contextOpenContext() {
        openMainWindow(section: .contextRoadmap)
    }

    @objc private func contextOpenLogs() {
        openMainWindow(section: .healthLogs)
    }

    @objc private func contextEjectPool(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let pool = viewModel.config.storagePools.first(where: { $0.id == id }) else { return }
        viewModel.safeEject(pool: pool)
    }

    @objc private func contextMountPool(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let pool = viewModel.config.storagePools.first(where: { $0.id == id }) else { return }
        viewModel.safeMount(pool: pool)
    }

    @objc private func contextEjectAll() {
        viewModel.safeEjectAllExternal()
    }

    @objc private func contextQuit() {
        NSApp.terminate(nil)
    }

    // MARK: - Main Workspace Window

    func openMainWindow(section: SidebarSection) {
        popover.performClose(nil)
        viewModel.selectedSection = section
        viewModel.setForegroundActive(true)

        if let win = mainWindow {
            win.makeKeyAndOrderFront(nil)
        } else {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1040, height: 680),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.title = "ProDock"
            win.minSize = NSSize(width: 880, height: 560)
            win.center()
            win.isReleasedWhenClosed = false
            win.contentViewController = NSHostingController(rootView: MainWorkspaceView(viewModel: viewModel))
            win.makeKeyAndOrderFront(nil)
            mainWindow = win
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Workspace & DiskArbitration Events

    private func setupWorkspaceObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleDiskArbitrationEvent() }
        }
        nc.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.viewModel.notePoolUnmountedDuringSleep()
                self?.handleDiskArbitrationEvent()
            }
        }
        nc.addObserver(forName: NSWorkspace.willUnmountNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleDiskArbitrationEvent() }
        }
        nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.viewModel.handleWillSleepSynchronously(budgetSeconds: 3.5)
            }
        }
        nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.viewModel.handleDidWake { title, body in
                    self?.postNotification(title: title, body: body)
                }
                self?.handleDiskArbitrationEvent()
            }
        }
    }

    private func setupDiskArbitration() {
        guard let session = DASessionCreate(kCFAllocatorDefault) else { return }
        daSession = session
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        DARegisterDiskAppearedCallback(session, nil, diskAppearedCallback, ctx)
        DARegisterDiskDisappearedCallback(session, nil, diskDisappearedCallback, ctx)
        DASessionSetDispatchQueue(session, DispatchQueue.main)
    }

    func handleDiskArbitrationEvent() {
        viewModel.handleDiskTopologyChanged { [weak self] title, body in
            self?.postNotification(title: title, body: body)
        }
    }

    private func requestNotificationPermissionIfBundled() {
        guard Bundle.main.bundleURL.pathExtension == "app",
              Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func postNotification(title: String, body: String) {
        guard Bundle.main.bundleURL.pathExtension == "app",
              Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }
}
