import SwiftUI
import WidgetKit

struct AIQuotaWidget: Widget {
    let kind: String = "\(AppGroup.bundleID).AIQuotaWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: QuotaTimelineProvider()) { entry in
            QuotaWidgetView(entry: entry)
        }
        .configurationDisplayName("AI Kotaları")
        .description("Codex, Claude, Kimi, Gemini ve GitHub Copilot kullanım yüzdeleri ve sıfırlanma süreleri.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct QuotaWidgetBundle: WidgetBundle {
    var body: some Widget {
        AIQuotaWidget()
    }
}
