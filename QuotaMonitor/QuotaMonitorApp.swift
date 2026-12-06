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
            let lang = AppGroup.loadSettings().language
            let l10n = L10n(lang)
            print("Quota snapshot written to: \(AppGroup.quotaFileURL?.path ?? "<unavailable>")")
            print("Language: \(lang.nativeName) | Generated at: \(QuotaTimeFormatter.clockTime(snapshot.generatedAt, language: lang))")
            for svc in snapshot.services {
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
    private var lastSnapshot: QuotaSnapshot?
    private var currentLanguage: AppLanguage = AppGroup.loadSettings().language
    private var currentTheme: AppTheme = AppGroup.loadSettings().theme
    private var isRefreshing = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyAppAppearance(currentTheme)
        loginItemManager.ensureRegisteredIfNeeded()
        setupStatusItem()
        schedulePeriodicRefresh()
        observeSystemWake()

        if let existing = AppGroup.loadSnapshot() {
            lastSnapshot = existing
            rebuildMenu()
        }

        triggerRefresh()
    }

    func applicationWillTerminate(_ notification: Notification) {
        refreshTimer?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let l10n = L10n(currentLanguage)
            let image = NSImage(
                systemSymbolName: "gauge.with.dots.needle.67percent",
                accessibilityDescription: l10n.mediumHeaderTitle
            )
            image?.isTemplate = true
            button.image = image
            button.toolTip = l10n.appTooltip
        }
        statusItem = item
        rebuildMenu()
    }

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

    @objc private func handleSelectLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let selected = AppLanguage(rawValue: raw),
              selected != currentLanguage else {
            return
        }
        currentLanguage = selected
        AppGroup.saveSettings(AppSettings(language: selected, theme: currentTheme))
        statusItem?.button?.toolTip = L10n(selected).appTooltip
        rebuildMenu()
        WidgetCenter.shared.reloadAllTimelines()
    }

    @objc private func handleSelectTheme(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let selected = AppTheme(rawValue: raw),
              selected != currentTheme else {
            return
        }
        currentTheme = selected
        AppGroup.saveSettings(AppSettings(language: currentLanguage, theme: selected))
        applyAppAppearance(selected)
        rebuildMenu()
        WidgetCenter.shared.reloadAllTimelines()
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

    @objc private func handleQuit() {
        NSApp.terminate(nil)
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
        let menu = NSMenu()
        let now = Date()
        let l10n = L10n(currentLanguage)

        let headerTitle: String
        if isRefreshing {
            headerTitle = l10n.menuUpdating
        } else if let snap = lastSnapshot {
            headerTitle = l10n.menuLastUpdated(QuotaTimeFormatter.clockTime(snap.generatedAt, language: currentLanguage))
        } else {
            headerTitle = l10n.mediumHeaderTitle
        }
        let headerItem = NSMenuItem(title: headerTitle, action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)
        menu.addItem(.separator())

        for serviceID in ServiceID.allCases {
            let svc = lastSnapshot?.service(for: serviceID) ?? .unavailable(serviceID, at: now)
            let line: String
            if svc.status == .ok, let primary = svc.primary {
                let pct = Int(primary.effectivePercent(at: now).rounded())
                let pctText = l10n.formatPercent(pct)
                let reset = QuotaTimeFormatter.resetCaption(until: primary.resetsAt, from: now, language: currentLanguage)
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

        // Language submenu (Türkçe / English)
        let languageItem = NSMenuItem(title: l10n.menuLanguage, action: nil, keyEquivalent: "")
        let languageSubmenu = NSMenu()
        for lang in AppLanguage.allCases {
            let opt = NSMenuItem(
                title: lang.nativeName,
                action: #selector(handleSelectLanguage(_:)),
                keyEquivalent: ""
            )
            opt.target = self
            opt.representedObject = lang.rawValue
            opt.state = (lang == currentLanguage) ? .on : .off
            languageSubmenu.addItem(opt)
        }
        languageItem.submenu = languageSubmenu
        menu.addItem(languageItem)

        // Appearance submenu (System / Light / Dark)
        let themeItem = NSMenuItem(title: l10n.menuAppearance, action: nil, keyEquivalent: "")
        let themeSubmenu = NSMenu()
        for theme in AppTheme.allCases {
            let opt = NSMenuItem(
                title: l10n.themeName(theme),
                action: #selector(handleSelectTheme(_:)),
                keyEquivalent: ""
            )
            opt.target = self
            opt.representedObject = theme.rawValue
            opt.state = (theme == currentTheme) ? .on : .off
            themeSubmenu.addItem(opt)
        }
        themeItem.submenu = themeSubmenu
        menu.addItem(themeItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: l10n.menuQuit,
            action: #selector(handleQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
    }
}
