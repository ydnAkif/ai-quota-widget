import AppIntents
import Foundation
import WidgetKit

// MARK: - Interactive Refresh Button Intent

public struct RefreshQuotasIntent: AppIntent {
    public static var title: LocalizedStringResource = "Kotaları Yenile / Refresh Quotas"
    public static var description = IntentDescription("Triggers an immediate quota refresh from the background monitor.")

    public init() {}

    public func perform() async throws -> some IntentResult {
        let beforeMTime = Self.quotaModificationDate()
        AppGroup.writeRefreshRequest()

        // Wait up to 4.5s for the host daemon to write a fresh quota.json so WidgetKit renders updated data immediately
        for _ in 0..<18 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if let currentMTime = Self.quotaModificationDate() {
                if let beforeMTime {
                    if currentMTime > beforeMTime { break }
                } else {
                    break
                }
            }
        }

        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }

    private static func quotaModificationDate() -> Date? {
        guard let url = AppGroup.quotaFileURL else { return nil }
        return try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}

// MARK: - Right-Click "Edit Widget" Configuration Intent

public enum WidgetLanguageChoice: String, AppEnum {
    case appDefault
    case turkish
    case english

    public static var typeDisplayRepresentation: TypeDisplayRepresentation = "Dil / Language"

    public static var caseDisplayRepresentations: [WidgetLanguageChoice: DisplayRepresentation] = [
        .appDefault: "Uygulama Ayarı / App Default",
        .turkish: "Türkçe",
        .english: "English"
    ]
}

public enum WidgetThemeChoice: String, AppEnum {
    case appDefault
    case system
    case light
    case dark

    public static var typeDisplayRepresentation: TypeDisplayRepresentation = "Görünüm / Appearance"

    public static var caseDisplayRepresentations: [WidgetThemeChoice: DisplayRepresentation] = [
        .appDefault: "Uygulama Ayarı / App Default",
        .system: "Sistem / System",
        .light: "Açık / Light",
        .dark: "Koyu / Dark"
    ]
}

public enum WidgetMenuBarChoice: String, AppEnum {
    case appDefault
    case show
    case hide

    public static var typeDisplayRepresentation: TypeDisplayRepresentation = "Menü Çubuğu / Menu Bar"

    public static var caseDisplayRepresentations: [WidgetMenuBarChoice: DisplayRepresentation] = [
        .appDefault: "Değiştirme / Keep Current",
        .show: "Göster / Show Icon",
        .hide: "Gizle (Sadece Widget) / Hide Icon"
    ]
}

public struct QuotaWidgetConfigIntent: WidgetConfigurationIntent {
    public static var title: LocalizedStringResource = "AI Kotaları Ayarları"
    public static var description = IntentDescription("Dil, görünüm, menü çubuğu ikonu ve gösterilecek servisleri özelleştirin.")

    @Parameter(title: "Dil / Language", default: .appDefault)
    public var language: WidgetLanguageChoice

    @Parameter(title: "Görünüm / Appearance", default: .appDefault)
    public var theme: WidgetThemeChoice

    @Parameter(title: "Menü Çubuğu / Menu Bar", default: .appDefault)
    public var menuBar: WidgetMenuBarChoice

    @Parameter(title: "Codex", default: true)
    public var showCodex: Bool

    @Parameter(title: "Claude", default: true)
    public var showClaude: Bool

    @Parameter(title: "Kimi", default: true)
    public var showKimi: Bool

    @Parameter(title: "Gemini", default: true)
    public var showGemini: Bool

    @Parameter(title: "GitHub Copilot", default: true)
    public var showCopilot: Bool

    public init() {}

    public func resolvedLanguage(fallback: AppLanguage) -> AppLanguage {
        switch language {
        case .appDefault: return fallback
        case .turkish: return .turkish
        case .english: return .english
        }
    }

    public func resolvedTheme(fallback: AppTheme) -> AppTheme {
        switch theme {
        case .appDefault: return fallback
        case .system: return .system
        case .light: return .light
        case .dark: return .dark
        }
    }

    public func resolvedServices(fallback: [ServiceID]) -> [ServiceID] {
        var list: [ServiceID] = []
        if showCodex { list.append(.codex) }
        if showClaude { list.append(.claude) }
        if showKimi { list.append(.kimi) }
        if showGemini { list.append(.gemini) }
        if showCopilot { list.append(.copilot) }
        // If all 5 are left at default true, also respect any subset configured from the menu bar
        if list.count == ServiceID.allCases.count && fallback.count < ServiceID.allCases.count {
            return fallback
        }
        return list.isEmpty ? ServiceID.allCases : list
    }
}
