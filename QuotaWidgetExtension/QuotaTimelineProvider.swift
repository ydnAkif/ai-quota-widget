import Foundation
import WidgetKit

struct QuotaTimelineEntry: TimelineEntry {
    let date: Date
    let snapshot: QuotaSnapshot?
    let language: AppLanguage
    let theme: AppTheme
    let isPlaceholder: Bool

    var isStale: Bool {
        if isPlaceholder { return false }
        guard let snapshot else { return true }
        return snapshot.isStale(at: date)
    }
}

struct QuotaTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuotaTimelineEntry {
        let settings = AppGroup.loadSettings()
        return QuotaTimelineEntry(
            date: Date(),
            snapshot: .placeholder(),
            language: settings.language,
            theme: settings.theme,
            isPlaceholder: true
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (QuotaTimelineEntry) -> Void) {
        let now = Date()
        let settings = AppGroup.loadSettings()
        let existing = AppGroup.loadSnapshot()
        if context.isPreview {
            let snap = existing ?? .placeholder(at: now)
            completion(QuotaTimelineEntry(
                date: now,
                snapshot: snap,
                language: settings.language,
                theme: settings.theme,
                isPlaceholder: existing == nil
            ))
            return
        }
        completion(QuotaTimelineEntry(
            date: now,
            snapshot: existing,
            language: settings.language,
            theme: settings.theme,
            isPlaceholder: false
        ))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<QuotaTimelineEntry>) -> Void) {
        let now = Date()
        let settings = AppGroup.loadSettings()
        let snapshot = AppGroup.loadSnapshot()

        guard let snapshot else {
            let entry = QuotaTimelineEntry(
                date: now,
                snapshot: nil,
                language: settings.language,
                theme: settings.theme,
                isPlaceholder: false
            )
            let nextCheck = now.addingTimeInterval(2 * 60)
            completion(Timeline(entries: [entry], policy: .after(nextCheck)))
            return
        }

        let staleAt = snapshot.generatedAt.addingTimeInterval(QuotaSnapshot.staleThreshold)
        var dates: [Date] = [now]

        // Schedule 1-minute updates for the next 15 minutes so reset countdowns stay fresh
        for minuteOffset in 1...15 {
            let candidate = now.addingTimeInterval(Double(minuteOffset) * 60.0)
            if candidate < staleAt {
                dates.append(candidate)
            }
        }

        // Ensure an exact transition entry right when the snapshot crosses the 15-minute stale threshold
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
                isPlaceholder: false
            )
        }

        let nextReload = now.addingTimeInterval(5 * 60)
        completion(Timeline(entries: entries, policy: .after(nextReload)))
    }
}
