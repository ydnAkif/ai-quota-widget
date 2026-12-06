import SwiftUI
import WidgetKit

struct QuotaWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: QuotaTimelineEntry

    var body: some View {
        Group {
            switch family {
            case .systemSmall:
                SmallQuotaView(entry: entry)
            default:
                MediumQuotaView(entry: entry)
            }
        }
        .opacity(entry.isStale ? 0.45 : 1.0)
        .saturation(entry.isStale ? 0.35 : 1.0)
        .modifier(WidgetThemeModifier(theme: entry.theme))
    }
}

private struct WidgetThemeModifier: ViewModifier {
    let theme: AppTheme

    @ViewBuilder
    func body(content: Content) -> some View {
        switch theme {
        case .system:
            content
                .containerBackground(.fill.tertiary, for: .widget)
        case .light:
            content
                .environment(\.colorScheme, .light)
                .containerBackground(for: .widget) {
                    LinearGradient(
                        colors: [Color(white: 0.99), Color(white: 0.94)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
        case .dark:
            content
                .environment(\.colorScheme, .dark)
                .containerBackground(for: .widget) {
                    LinearGradient(
                        colors: [
                            Color(red: 0.12, green: 0.13, blue: 0.17),
                            Color(red: 0.08, green: 0.09, blue: 0.12)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
        }
    }
}

// MARK: - Small Widget

private struct SmallQuotaView: View {
    let entry: QuotaTimelineEntry

    private var l10n: L10n { L10n(entry.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            Spacer(minLength: 1)
            ForEach(ServiceID.allCases) { serviceID in
                let service = entry.snapshot?.service(for: serviceID) ?? .unavailable(serviceID, at: entry.date)
                SmallServiceRow(service: service, now: entry.date, language: entry.language)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text(l10n.smallHeaderTitle)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary)
            Spacer(minLength: 4)
            if let snap = entry.snapshot {
                HStack(spacing: 3) {
                    if entry.isStale {
                        Image(systemName: "clock.badge.exclamationmark")
                            .font(.system(size: 9))
                    }
                    Text(QuotaTimeFormatter.clockTime(snap.generatedAt, language: entry.language))
                        .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                }
                .foregroundStyle(entry.isStale ? .orange : .secondary)
            } else {
                Text(l10n.smallWaiting)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct SmallServiceRow: View {
    let service: ServiceQuota
    let now: Date
    let language: AppLanguage

    private var l10n: L10n { L10n(language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 3.5) {
                Circle()
                    .fill(service.id.brandColor)
                    .frame(width: 5, height: 5)
                    .widgetAccentable()

                Text(service.id.displayName)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)

                Spacer(minLength: 2)

                if service.status == .ok, let primary = service.primary {
                    let pct = primary.effectivePercent(at: now)
                    if let remaining = QuotaTimeFormatter.remainingDuration(until: primary.resetsAt, from: now, language: language) {
                        Text(remaining)
                            .font(.system(size: 8).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Text("\(Int(pct.rounded()))%")
                        .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(progressColor(for: service.id, percent: pct))
                } else {
                    Text(l10n.localizedNote(service.note))
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
            }

            QuotaProgressBar(
                percent: service.status == .ok ? (service.primary?.effectivePercent(at: now) ?? 0) : nil,
                tint: service.status == .ok
                    ? progressColor(for: service.id, percent: service.primary?.effectivePercent(at: now) ?? 0)
                    : .secondary,
                height: 3.5
            )
        }
    }
}

// MARK: - Medium Widget

private struct MediumQuotaView: View {
    let entry: QuotaTimelineEntry

    private var l10n: L10n { L10n(entry.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4.5) {
            header
            Spacer(minLength: 1)
            ForEach(ServiceID.allCases) { serviceID in
                let service = entry.snapshot?.service(for: serviceID) ?? .unavailable(serviceID, at: entry.date)
                MediumServiceRow(service: service, now: entry.date, language: entry.language)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Label(l10n.mediumHeaderTitle, systemImage: "gauge.with.dots.needle.67percent")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary)

            Spacer()

            if let snap = entry.snapshot {
                HStack(spacing: 4) {
                    if entry.isStale {
                        Image(systemName: "clock.badge.exclamationmark")
                            .font(.system(size: 10))
                        Text("\(l10n.stalePrefix) · \(QuotaTimeFormatter.clockTime(snap.generatedAt, language: entry.language))")
                    } else {
                        Text(QuotaTimeFormatter.clockTime(snap.generatedAt, language: entry.language))
                    }
                }
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(entry.isStale ? .orange : .secondary)
            } else {
                Text(l10n.mediumWaiting)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct MediumServiceRow: View {
    let service: ServiceQuota
    let now: Date
    let language: AppLanguage

    private var l10n: L10n { L10n(language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2.5) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(service.id.brandColor)
                        .frame(width: 6, height: 6)
                        .widgetAccentable()

                    Text(service.id.displayName)
                        .font(.system(size: 11, weight: .semibold))
                        .frame(minWidth: 46, alignment: .leading)
                }

                if service.status == .ok {
                    if let secondary = service.secondary {
                        let secPct = Int(secondary.effectivePercent(at: now).rounded())
                        Text("\(l10n.windowLabel(secondary.label)) \(secPct)%")
                            .font(.system(size: 8.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 0.5)
                            .background(
                                Capsule()
                                    .fill(Color.primary.opacity(0.07))
                            )
                    } else if let badge = service.detailBadge {
                        Text(badge)
                            .font(.system(size: 8.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 0.5)
                            .background(
                                Capsule()
                                    .fill(Color.primary.opacity(0.07))
                            )
                    }
                }

                Spacer(minLength: 4)

                if service.status == .ok, let primary = service.primary {
                    let pct = primary.effectivePercent(at: now)
                    Text(QuotaTimeFormatter.resetCaption(until: primary.resetsAt, from: now, language: language))
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Text("\(Int(pct.rounded()))%")
                        .font(.system(size: 11, weight: .bold).monospacedDigit())
                        .foregroundStyle(progressColor(for: service.id, percent: pct))
                        .frame(minWidth: 32, alignment: .trailing)
                } else {
                    Text(l10n.localizedNote(service.note))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            QuotaProgressBar(
                percent: service.status == .ok ? (service.primary?.effectivePercent(at: now) ?? 0) : nil,
                tint: service.status == .ok
                    ? progressColor(for: service.id, percent: service.primary?.effectivePercent(at: now) ?? 0)
                    : .secondary,
                height: 4.5
            )
        }
    }
}

// MARK: - Shared UI Components

private struct QuotaProgressBar: View {
    let percent: Double?
    let tint: Color
    let height: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let fraction = min(max((percent ?? 0) / 100.0, 0), 1)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(percent == nil ? 0.08 : 0.12))

                if percent != nil {
                    Capsule()
                        .fill(tint)
                        .frame(width: fraction > 0 ? max(proxy.size.width * fraction, height) : 0)
                        .widgetAccentable()
                }
            }
        }
        .frame(height: height)
    }
}

private extension ServiceID {
    var brandColor: Color {
        switch self {
        case .codex:
            return Color(red: 0.06, green: 0.64, blue: 0.50)
        case .claude:
            return Color(red: 0.85, green: 0.47, blue: 0.34)
        case .kimi:
            return Color(red: 0.23, green: 0.51, blue: 0.96)
        case .gemini:
            return Color(red: 0.55, green: 0.36, blue: 0.96)
        case .copilot:
            return Color(red: 0.14, green: 0.69, blue: 0.78)
        }
    }
}

private func progressColor(for id: ServiceID, percent: Double) -> Color {
    if percent >= 85 {
        return Color(red: 0.90, green: 0.25, blue: 0.25)
    }
    if percent >= 65 {
        return Color(red: 0.92, green: 0.56, blue: 0.16)
    }
    return id.brandColor
}
