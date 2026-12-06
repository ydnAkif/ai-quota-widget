import AppIntents
import Foundation
import WidgetKit

struct QuotaTimelineEntry: TimelineEntry {
    let date: Date
    let snapshot: QuotaSnapshot?
    let language: AppLanguage
    let theme: AppTheme
    let visibleServices: [ServiceID]
    let isPlaceholder: Bool

    var isStale: Bool {
        if isPlaceholder { return false }
        guard let snapshot else { return true }
        return snapshot.isStale(at: date)
    }
}

struct QuotaTimelineProvider: AppIntentTimelineProvider {
    typealias Entry = QuotaTimelineEntry
    typealias Intent = QuotaWidgetConfigIntent

    func placeholder(in context: Context) -> QuotaTimelineEntry {
        let settings = AppGroup.loadSettings()
        return QuotaTimelineEntry(
            date: Date(),
            snapshot: .placeholder(),
            language: settings.language,
            theme: settings.theme,
            visibleServices: settings.enabledServices,
            isPlaceholder: true
        )
    }

    func snapshot(for configuration: QuotaWidgetConfigIntent, in context: Context) async -> QuotaTimelineEntry {
        let now = Date()
        let settings = syncAndResolveSettings(from: configuration)
        let existing = AppGroup.loadSnapshot()
        let visible = configuration.resolvedServices(fallback: settings.enabledServices)

        if context.isPreview {
            let snap = existing ?? .placeholder(at: now)
            return QuotaTimelineEntry(
                date: now,
                snapshot: snap,
                language: settings.language,
                theme: settings.theme,
                visibleServices: visible,
                isPlaceholder: existing == nil
            )
        }

        return QuotaTimelineEntry(
            date: now,
            snapshot: existing,
            language: settings.language,
            theme: settings.theme,
            visibleServices: visible,
            isPlaceholder: false
        )
    }

    func timeline(for configuration: QuotaWidgetConfigIntent, in context: Context) async -> Timeline<QuotaTimelineEntry> {
        let now = Date()
        let settings = syncAndResolveSettings(from: configuration)
        let visible = configuration.resolvedServices(fallback: settings.enabledServices)
        let snapshot = AppGroup.loadSnapshot()

        guard let snapshot else {
            let entry = QuotaTimelineEntry(
                date: now,
                snapshot: nil,
                language: settings.language,
                theme: settings.theme,
                visibleServices: visible,
                isPlaceholder: false
            )
            let nextCheck = now.addingTimeInterval(2 * 60)
            return Timeline(entries: [entry], policy: .after(nextCheck))
        }

        let staleAt = snapshot.generatedAt.addingTimeInterval(QuotaSnapshot.staleThreshold)
        var dates: [Date] = [now]

        for minuteOffset in 1...15 {
            let candidate = now.addingTimeInterval(Double(minuteOffset) * 60.0)
            if candidate < staleAt {
                dates.append(candidate)
            }
        }

        if staleAt > now {
            dates.append(staleAt.addingTimeInterval(1))
        }

        let uniqueSortedDates = Array(Set(dates)).sorted()
        let entries = uniqueSortedDates.map { date in
            QuotaTimelineEntry(
                date: date,
                snapshot: snapshot,
                language: settings.language,
                theme: settings.theme,
                visibleServices: visible,
                isPlaceholder: false
            )
        }

        let nextReload = now.addingTimeInterval(5 * 60)
        return Timeline(entries: entries, policy: .after(nextReload))
    }

    /// Syncs explicit Edit Widget overrides (language, theme, menu bar visibility) back to shared AppSettings.
    private func syncAndResolveSettings(from config: QuotaWidgetConfigIntent) -> AppSettings {
        var settings = AppGroup.loadSettings()
        var changed = false

        let resolvedLang = config.resolvedLanguage(fallback: settings.language)
        if config.language != .appDefault && settings.language != resolvedLang {
            settings.language = resolvedLang
            changed = true
        }

        let resolvedTheme = config.resolvedTheme(fallback: settings.theme)
        if config.theme != .appDefault && settings.theme != resolvedTheme {
            settings.theme = resolvedTheme
            changed = true
        }

        if config.menuBar == .show && !settings.showMenuBarIcon {
            settings.showMenuBarIcon = true
            changed = true
        } else if config.menuBar == .hide && settings.showMenuBarIcon {
            settings.showMenuBarIcon = false
            changed = true
        }

        if changed {
            AppGroup.saveSettings(settings, notify: true)
        }

        return AppSettings(
            language: resolvedLang,
            theme: resolvedTheme,
            showMenuBarIcon: settings.showMenuBarIcon,
            notificationsEnabled: settings.notificationsEnabled,
            enabledServices: settings.enabledServices
        )
    }
}
