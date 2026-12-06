import AppKit
import Foundation
import WidgetKit

@main
struct QuotaMonitorEntry {
    static func main() {
        if CommandLine.arguments.contains("--once") {
            runOnceAndExit()
            return
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }

    private static func runOnceAndExit() {
        let semaphore = DispatchSemaphore(value: 0)
        let coordinator = QuotaCollectorCoordinator()

        Task {
            let snapshot = await coordinator.collectAndSave()
            let now = Date()
            let settings = AppGroup.loadSettings()
            let lang = settings.language
            let l10n = L10n(lang)
            print("Quota snapshot written to: \(AppGroup.quotaFileURL?.path ?? "<unavailable>")")
            print("Language: \(lang.nativeName) | Theme: \(l10n.themeName(settings.theme)) | Generated at: \(QuotaTimeFormatter.clockTime(snapshot.generatedAt, language: lang))")
            for svc in snapshot.services where settings.isServiceEnabled(svc.id) {
                if svc.status == .ok, let primary = svc.primary {
                    let pct = Int(primary.effectivePercent(at: now).rounded())
                    let reset = QuotaTimeFormatter.resetCaption(until: primary.resetsAt, from: now, language: lang)
                    var line = "  - \(svc.id.displayName): \(pct)% (\(l10n.windowLabel(primary.label))) | \(reset)"
                    if let sec = svc.secondary {
                        let secPct = Int(sec.effectivePercent(at: now).rounded())
                        line += " | \(l10n.windowLabel(sec.label)): \(secPct)%"
                    } else if let badge = svc.detailBadge {
                        line += " | \(badge)"
                    }
                    print(line)
                } else {
                    print("  - \(svc.id.displayName): \(l10n.localizedNote(svc.note))")
                }
            }
            semaphore.signal()
        }

        semaphore.wait()
        exit(0)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let refreshInterval: TimeInterval = 5 * 60

    private let coordinator = QuotaCollectorCoordinator()
    private let loginItemManager = LoginItemManager()

    private var statusItem: NSStatusItem?
    private var refreshTimer: Timer?
    private var directoryWatcher: DirectoryWatcher?
    private var refreshIPCToken: DarwinObserverToken?
    private var settingsIPCToken: DarwinObserverToken?

    private var settings: AppSettings = AppGroup.loadSettings()
    private var lastSnapshot: QuotaSnapshot?
    private var isRefreshing = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyAppAppearance(settings.theme)
        loginItemManager.ensureRegisteredIfNeeded()
        updateStatusItemVisibility()
        schedulePeriodicRefresh()
        observeSystemWake()
        setupDarwinIPC()
        setupDirectoryWatcher()

        if let existing = AppGroup.loadSnapshot() {
            lastSnapshot = existing
            rebuildMenu()
        }

        Task {
            await coordinator.prepareNotificationsIfEnabled()
        }

        triggerRefresh()
    }

    /// Re-opening QuotaMonitor.app from Spotlight/Finder restores the menu bar icon if it was hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !settings.showMenuBarIcon {
            settings.showMenuBarIcon = true
            AppGroup.saveSettings(settings)
            updateStatusItemVisibility()
        }
        triggerRefresh()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        refreshTimer?.invalidate()
        directoryWatcher?.stop()
        refreshIPCToken?.invalidate()
        settingsIPCToken?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    // MARK: - Status Item Visibility

    private func updateStatusItemVisibility() {
        if settings.showMenuBarIcon {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                if let button = item.button {
                    let l10n = L10n(settings.language)
                    let image = NSImage(
                        systemSymbolName: "gauge.with.dots.needle.67percent",
                        accessibilityDescription: l10n.mediumHeaderTitle
                    )
                    image?.isTemplate = true
                    button.image = image
                    button.toolTip = l10n.appTooltip
                }
                statusItem = item
            }
            rebuildMenu()
        } else if let existing = statusItem {
            NSStatusBar.system.removeStatusItem(existing)
            statusItem = nil
        }
    }

    // MARK: - Background Triggers (Timer, Wake, Darwin IPC, FSEvents)

    private func schedulePeriodicRefresh() {
        refreshTimer?.invalidate()
        let timer = Timer.scheduledTimer(
            withTimeInterval: Self.refreshInterval,
            repeats: true
        ) { [weak self] _ in
            Task { @MainActor in
                self?.triggerRefresh()
            }
        }
        timer.tolerance = 15
        refreshTimer = timer
    }

    private func observeSystemWake() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    private func setupDarwinIPC() {
        refreshIPCToken = DarwinIPC.observe(DarwinIPC.refreshRequestedName) { [weak self] in
            Task { @MainActor in
                self?.triggerRefresh()
            }
        }

        settingsIPCToken = DarwinIPC.observe(DarwinIPC.settingsChangedName) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                let updated = AppGroup.loadSettings()
                guard updated != self.settings else { return }
                self.settings = updated
                self.applyAppAppearance(updated.theme)
                self.statusItem?.button?.toolTip = L10n(updated.language).appTooltip
                self.updateStatusItemVisibility()
            }
        }
    }

    private func setupDirectoryWatcher() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let watchedPaths = [
            home.appendingPathComponent(".codex/sessions").path,
            home.appendingPathComponent(".kimi-code/credentials").path
        ]
        let watcher = DirectoryWatcher(paths: watchedPaths, debounceInterval: 3.0, minimumCooldown: 15.0) { [weak self] in
            Task { @MainActor in
                self?.triggerRefresh()
            }
        }
        watcher.start()
        directoryWatcher = watcher
    }

    // MARK: - Menu Actions

    @objc private func handleSystemWake() {
        triggerRefresh()
    }

    @objc private func handleManualRefresh() {
        triggerRefresh()
    }

    @objc private func handleToggleLoginItem() {
        let currentlyEnabled = loginItemManager.isEnabled
        loginItemManager.setEnabled(!currentlyEnabled)
        rebuildMenu()
    }

    @objc private func handleToggleNotifications() {
        settings.notificationsEnabled.toggle()
        AppGroup.saveSettings(settings)
        if settings.notificationsEnabled {
            Task { await coordinator.prepareNotificationsIfEnabled() }
        }
        rebuildMenu()
    }

    @objc private func handleToggleService(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let id = ServiceID(rawValue: raw) else {
            return
        }
        var current = settings.enabledServices
        if let idx = current.firstIndex(of: id) {
            // Keep at least one service visible
            guard current.count > 1 else { return }
            current.remove(at: idx)
        } else {
            // Preserve canonical ServiceID order
            current = ServiceID.allCases.filter { $0 == id || current.contains($0) }
        }
        settings.enabledServices = current
        AppGroup.saveSettings(settings)
        rebuildMenu()
        WidgetCenter.shared.reloadAllTimelines()
    }

    @objc private func handleSelectLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let selected = AppLanguage(rawValue: raw),
              selected != settings.language else {
            return
        }
        settings.language = selected
        AppGroup.saveSettings(settings)
        statusItem?.button?.toolTip = L10n(selected).appTooltip
        rebuildMenu()
        WidgetCenter.shared.reloadAllTimelines()
    }

    @objc private func handleSelectTheme(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let selected = AppTheme(rawValue: raw),
              selected != settings.theme else {
            return
        }
        settings.theme = selected
        AppGroup.saveSettings(settings)
        applyAppAppearance(selected)
        rebuildMenu()
        WidgetCenter.shared.reloadAllTimelines()
    }

    @objc private func handleHideMenuBarIcon() {
        settings.showMenuBarIcon = false
        AppGroup.saveSettings(settings)
        updateStatusItemVisibility()
    }

    @objc private func handleQuit() {
        NSApp.terminate(nil)
    }

    private func applyAppAppearance(_ theme: AppTheme) {
        switch theme {
        case .system:
            NSApp.appearance = nil
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    private func triggerRefresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        rebuildMenu()

        Task {
            let snapshot = await coordinator.collectAndSave()
            await MainActor.run {
                self.lastSnapshot = snapshot
                self.isRefreshing = false
                self.rebuildMenu()
            }
        }
    }

    private func rebuildMenu() {
        guard let statusItem else { return }
        let menu = NSMenu()
        let now = Date()
        let lang = settings.language
        let l10n = L10n(lang)

        let headerTitle: String
        if isRefreshing {
            headerTitle = l10n.menuUpdating
        } else if let snap = lastSnapshot {
            headerTitle = l10n.menuLastUpdated(QuotaTimeFormatter.clockTime(snap.generatedAt, language: lang))
        } else {
            headerTitle = l10n.mediumHeaderTitle
        }
        let headerItem = NSMenuItem(title: headerTitle, action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)
        menu.addItem(.separator())

        for serviceID in settings.enabledServices {
            let svc = lastSnapshot?.service(for: serviceID) ?? .unavailable(serviceID, at: now)
            let line: String
            if svc.status == .ok, let primary = svc.primary {
                let pct = Int(primary.effectivePercent(at: now).rounded())
                let pctText = l10n.formatPercent(pct)
                let reset = QuotaTimeFormatter.resetCaption(until: primary.resetsAt, from: now, language: lang)
                if let secondary = svc.secondary {
                    let secPct = l10n.formatPercent(Int(secondary.effectivePercent(at: now).rounded()))
                    let secLabel = l10n.windowLabel(secondary.label)
                    line = "\(serviceID.displayName): \(pctText) (\(reset)) · \(secLabel): \(secPct)"
                } else if let badge = svc.detailBadge {
                    line = "\(serviceID.displayName): \(pctText) (\(reset)) · \(badge)"
                } else {
                    line = "\(serviceID.displayName): \(pctText) (\(reset))"
                }
            } else {
                line = "\(serviceID.displayName): \(l10n.localizedNote(svc.note))"
            }
            let row = NSMenuItem(title: line, action: nil, keyEquivalent: "")
            row.isEnabled = false
            menu.addItem(row)
        }

        menu.addItem(.separator())

        let refreshItem = NSMenuItem(
            title: l10n.menuRefreshNow,
            action: #selector(handleManualRefresh),
            keyEquivalent: "r"
        )
        refreshItem.target = self
        refreshItem.isEnabled = !isRefreshing
        menu.addItem(refreshItem)

        let loginItem = NSMenuItem(
            title: l10n.menuLaunchAtLogin,
            action: #selector(handleToggleLoginItem),
            keyEquivalent: ""
        )
        loginItem.target = self
        loginItem.state = loginItemManager.isEnabled ? .on : .off
        menu.addItem(loginItem)

        let alertsItem = NSMenuItem(
            title: l10n.menuNotifications,
            action: #selector(handleToggleNotifications),
            keyEquivalent: ""
        )
        alertsItem.target = self
        alertsItem.state = settings.notificationsEnabled ? .on : .off
        menu.addItem(alertsItem)

        // Visible Services submenu
        let servicesItem = NSMenuItem(title: l10n.menuServices, action: nil, keyEquivalent: "")
        let servicesSubmenu = NSMenu()
        for id in ServiceID.allCases {
            let opt = NSMenuItem(
                title: id.displayName,
                action: #selector(handleToggleService(_:)),
                keyEquivalent: ""
            )
            opt.target = self
            opt.representedObject = id.rawValue
            opt.state = settings.isServiceEnabled(id) ? .on : .off
            servicesSubmenu.addItem(opt)
        }
        servicesItem.submenu = servicesSubmenu
        menu.addItem(servicesItem)

        // Language submenu
        let languageItem = NSMenuItem(title: l10n.menuLanguage, action: nil, keyEquivalent: "")
        let languageSubmenu = NSMenu()
        for languageOption in AppLanguage.allCases {
            let opt = NSMenuItem(
                title: languageOption.nativeName,
                action: #selector(handleSelectLanguage(_:)),
                keyEquivalent: ""
            )
            opt.target = self
            opt.representedObject = languageOption.rawValue
            opt.state = (languageOption == settings.language) ? .on : .off
            languageSubmenu.addItem(opt)
        }
        languageItem.submenu = languageSubmenu
        menu.addItem(languageItem)

        // Appearance submenu
        let themeItem = NSMenuItem(title: l10n.menuAppearance, action: nil, keyEquivalent: "")
        let themeSubmenu = NSMenu()
        for themeOption in AppTheme.allCases {
            let opt = NSMenuItem(
                title: l10n.themeName(themeOption),
                action: #selector(handleSelectTheme(_:)),
                keyEquivalent: ""
            )
            opt.target = self
            opt.representedObject = themeOption.rawValue
            opt.state = (themeOption == settings.theme) ? .on : .off
            themeSubmenu.addItem(opt)
        }
        themeItem.submenu = themeSubmenu
        menu.addItem(themeItem)

        // Hide Menu Bar Icon (Widget-only mode)
        let hideTrayItem = NSMenuItem(
            title: l10n.menuShowTrayIcon,
            action: #selector(handleHideMenuBarIcon),
            keyEquivalent: ""
        )
        hideTrayItem.target = self
        menu.addItem(hideTrayItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: l10n.menuQuit,
            action: #selector(handleQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }
}
