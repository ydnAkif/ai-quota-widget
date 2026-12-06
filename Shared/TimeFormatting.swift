import Foundation

public enum QuotaTimeFormatter {
    /// Formats remaining duration in concise Turkish ("1s 42dk", "3g 12s") or English ("1h 42m", "3d 12h").
    public static func remainingDuration(
        until resetDate: Date?,
        from now: Date = Date(),
        language: AppLanguage = .turkish
    ) -> String? {
        guard let resetDate else { return nil }
        let l10n = L10n(language)
        let interval = resetDate.timeIntervalSince(now)
        if interval <= 0 {
            return l10n.resetDone
        }

        let totalMinutes = Int(ceil(interval / 60.0))
        if totalMinutes < 1 {
            return language == .turkish ? "<1dk" : "<1m"
        }

        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60

        let dUnit = language == .turkish ? "g" : "d"
        let hUnit = language == .turkish ? "s" : "h"
        let mUnit = language == .turkish ? "dk" : "m"

        if days > 0 {
            if hours > 0 {
                return "\(days)\(dUnit) \(hours)\(hUnit)"
            }
            return "\(days)\(dUnit)"
        }

        if hours > 0 {
            if minutes > 0 {
                return "\(hours)\(hUnit) \(minutes)\(mUnit)"
            }
            return "\(hours)\(hUnit)"
        }

        return "\(minutes)\(mUnit)"
    }

    /// Formats full reset caption for Medium widget: e.g. "sıfırlanma: 1s 42dk" or "resets in 1h 42m".
    public static func resetCaption(
        until resetDate: Date?,
        from now: Date = Date(),
        language: AppLanguage = .turkish
    ) -> String {
        let l10n = L10n(language)
        guard let duration = remainingDuration(until: resetDate, from: now, language: language) else {
            return l10n.resetUnknown
        }
        if duration == l10n.resetDone {
            return l10n.resetDone
        }
        return l10n.resetIn(duration)
    }

    /// Formats compact 24-hour clock time (HH:mm) for last update timestamp.
    public static func clockTime(_ date: Date, language: AppLanguage = .turkish) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: language.localeIdentifier)
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    /// Parses ISO-8601 date strings with or without fractional seconds.
    public static func parseISO8601(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: string) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: string)
    }
}
