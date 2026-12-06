import AppIntents
import SwiftUI
import WidgetKit

struct QuotaWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: QuotaTimelineEntry

    private var palette: WidgetPalette {
        WidgetPalette(
            theme: entry.theme,
            systemColorScheme: systemColorScheme,
            renderingMode: renderingMode
        )
    }

    var body: some View {
        Group {
            switch family {
            case .systemSmall:
                SmallQuotaView(entry: entry, palette: palette)
            default:
                MediumQuotaView(entry: entry, palette: palette)
            }
        }
        .opacity(entry.isStale ? 0.45 : 1.0)
        .saturation(entry.isStale ? 0.35 : 1.0)
        .modifier(WidgetBackgroundModifier(theme: entry.theme, renderingMode: renderingMode))
    }
}

// MARK: - Explicit Light / Dark Palette (works even when macOS Desktop ignores colorScheme overrides)

struct WidgetPalette {
    let isDark: Bool
    let isFullColor: Bool

    init(theme: AppTheme, systemColorScheme: ColorScheme, renderingMode: WidgetRenderingMode) {
        self.isFullColor = (renderingMode == .fullColor)
        switch theme {
        case .system:
            self.isDark = (systemColorScheme == .dark)
        case .light:
            self.isDark = false
        case .dark:
            self.isDark = true
        }
    }

    var primaryText: Color {
        guard isFullColor else { return .primary }
        return isDark
            ? Color(red: 0.96, green: 0.97, blue: 0.99)
            : Color(red: 0.09, green: 0.10, blue: 0.14)
    }

    var secondaryText: Color {
        guard isFullColor else { return .secondary }
        return isDark
            ? Color(red: 0.65, green: 0.68, blue: 0.75)
            : Color(red: 0.38, green: 0.41, blue: 0.49)
    }

    var staleText: Color {
        guard isFullColor else { return .secondary }
        return isDark
            ? Color(red: 0.98, green: 0.66, blue: 0.25)
            : Color(red: 0.82, green: 0.43, blue: 0.08)
    }

    var badgeFill: Color {
        guard isFullColor else { return Color.primary.opacity(0.08) }
        return isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.07)
    }

    func trackFill(active: Bool) -> Color {
        guard isFullColor else { return Color.primary.opacity(active ? 0.12 : 0.08) }
        if isDark {
            return Color.white.opacity(active ? 0.13 : 0.07)
        } else {
            return Color.black.opacity(active ? 0.10 : 0.06)
        }
    }
}

private struct WidgetBackgroundModifier: ViewModifier {
    let theme: AppTheme
    let renderingMode: WidgetRenderingMode

    @ViewBuilder
    func body(content: Content) -> some View {
        if renderingMode != .fullColor || theme == .system {
            content
                .containerBackground(.fill.tertiary, for: .widget)
        } else if theme == .light {
            content
                .containerBackground(for: .widget) {
                    LinearGradient(
                        colors: [
                            Color(red: 0.985, green: 0.988, blue: 0.995),
                            Color(red: 0.935, green: 0.945, blue: 0.965)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
        } else {
            content
                .containerBackground(for: .widget) {
                    LinearGradient(
                        colors: [
                            Color(red: 0.12, green: 0.13, blue: 0.17),
                            Color(red: 0.075, green: 0.082, blue: 0.11)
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
    let palette: WidgetPalette

    private var l10n: L10n { L10n(entry.language) }
    private var rowSpacing: CGFloat { entry.visibleServices.count <= 3 ? 8 : (entry.visibleServices.count == 4 ? 6 : 4) }

    var body: some View {
        VStack(alignment: .leading, spacing: rowSpacing) {
            header
            Spacer(minLength: 1)
            ForEach(entry.visibleServices) { serviceID in
                let service = entry.snapshot?.service(for: serviceID) ?? .unavailable(serviceID, at: entry.date)
                SmallServiceRow(service: service, now: entry.date, language: entry.language, palette: palette)
            }
            if entry.visibleServices.count < 5 {
                Spacer(minLength: 0)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text(l10n.smallHeaderTitle)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.primaryText)

            Spacer(minLength: 2)

            if let snap = entry.snapshot {
                HStack(spacing: 3) {
                    if entry.isStale {
                        Image(systemName: "clock.badge.exclamationmark")
                            .font(.system(size: 8.5))
                    }
                    Text(QuotaTimeFormatter.clockTime(snap.generatedAt, language: entry.language))
                        .font(.system(size: 9, weight: .medium).monospacedDigit())
                }
                .foregroundStyle(entry.isStale ? palette.staleText : palette.secondaryText)
            } else {
                Text(l10n.smallWaiting)
                    .font(.system(size: 9))
                    .foregroundStyle(palette.secondaryText)
            }

            RefreshTriggerButton(palette: palette, size: 9.5)
        }
    }
}

private struct SmallServiceRow: View {
    let service: ServiceQuota
    let now: Date
    let language: AppLanguage
    let palette: WidgetPalette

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
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)

                Spacer(minLength: 2)

                if service.status == .ok, let primary = service.primary {
                    let pct = primary.effectivePercent(at: now)
                    if let remaining = QuotaTimeFormatter.remainingDuration(until: primary.resetsAt, from: now, language: language) {
                        Text(remaining)
                            .font(.system(size: 8).monospacedDigit())
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                    }
                    Text("\(Int(pct.rounded()))%")
                        .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(progressColor(for: service.id, percent: pct))
                } else {
                    Text(l10n.localizedNote(service.note))
                        .font(.system(size: 9))
                        .foregroundStyle(palette.secondaryText)
                }
            }

            QuotaProgressBar(
                percent: service.status == .ok ? (service.primary?.effectivePercent(at: now) ?? 0) : nil,
                tint: service.status == .ok
                    ? progressColor(for: service.id, percent: service.primary?.effectivePercent(at: now) ?? 0)
                    : palette.secondaryText,
                trackColor: palette.trackFill(active: service.status == .ok),
                height: 3.5
            )
        }
    }
}

// MARK: - Medium Widget

private struct MediumQuotaView: View {
    let entry: QuotaTimelineEntry
    let palette: WidgetPalette

    private var l10n: L10n { L10n(entry.language) }
    private var rowSpacing: CGFloat { entry.visibleServices.count <= 3 ? 8 : (entry.visibleServices.count == 4 ? 6 : 4.5) }

    var body: some View {
        VStack(alignment: .leading, spacing: rowSpacing) {
            header
            Spacer(minLength: 1)
            ForEach(entry.visibleServices) { serviceID in
                let service = entry.snapshot?.service(for: serviceID) ?? .unavailable(serviceID, at: entry.date)
                MediumServiceRow(service: service, now: entry.date, language: entry.language, palette: palette)
            }
            if entry.visibleServices.count < 5 {
                Spacer(minLength: 0)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Label(l10n.mediumHeaderTitle, systemImage: "gauge.with.dots.needle.67percent")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.primaryText)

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
                .foregroundStyle(entry.isStale ? palette.staleText : palette.secondaryText)
            } else {
                Text(l10n.mediumWaiting)
                    .font(.system(size: 10))
                    .foregroundStyle(palette.secondaryText)
            }

            RefreshTriggerButton(palette: palette, size: 10.5)
        }
    }
}

private struct MediumServiceRow: View {
    let service: ServiceQuota
    let now: Date
    let language: AppLanguage
    let palette: WidgetPalette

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
                        .foregroundStyle(palette.primaryText)
                        .frame(minWidth: 46, alignment: .leading)
                }

                if service.status == .ok {
                    if let secondary = service.secondary {
                        let secPct = Int(secondary.effectivePercent(at: now).rounded())
                        Text("\(l10n.windowLabel(secondary.label)) \(secPct)%")
                            .font(.system(size: 8.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(palette.secondaryText)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 0.5)
                            .background(
                                Capsule()
                                    .fill(palette.badgeFill)
                            )
                    } else if let badge = service.detailBadge {
                        Text(badge)
                            .font(.system(size: 8.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(palette.secondaryText)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 0.5)
                            .background(
                                Capsule()
                                    .fill(palette.badgeFill)
                            )
                    }
                }

                Spacer(minLength: 4)

                if service.status == .ok, let primary = service.primary {
                    let pct = primary.effectivePercent(at: now)
                    Text(QuotaTimeFormatter.resetCaption(until: primary.resetsAt, from: now, language: language))
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)

                    Text("\(Int(pct.rounded()))%")
                        .font(.system(size: 11, weight: .bold).monospacedDigit())
                        .foregroundStyle(progressColor(for: service.id, percent: pct))
                        .frame(minWidth: 32, alignment: .trailing)
                } else {
                    Text(l10n.localizedNote(service.note))
                        .font(.system(size: 10))
                        .foregroundStyle(palette.secondaryText)
                }
            }

            QuotaProgressBar(
                percent: service.status == .ok ? (service.primary?.effectivePercent(at: now) ?? 0) : nil,
                tint: service.status == .ok
                    ? progressColor(for: service.id, percent: service.primary?.effectivePercent(at: now) ?? 0)
                    : palette.secondaryText,
                trackColor: palette.trackFill(active: service.status == .ok),
                height: 4.5
            )
        }
    }
}

// MARK: - Interactive Refresh Button & Progress Bar

private struct RefreshTriggerButton: View {
    let palette: WidgetPalette
    let size: CGFloat

    var body: some View {
        Button(intent: RefreshQuotasIntent()) {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(palette.secondaryText)
                .padding(3)
                .background(
                    Circle()
                        .fill(palette.badgeFill)
                )
        }
        .buttonStyle(.plain)
    }
}

private struct QuotaProgressBar: View {
    let percent: Double?
    let tint: Color
    let trackColor: Color
    let height: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let fraction = min(max((percent ?? 0) / 100.0, 0), 1)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(trackColor)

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
