import Foundation

public enum AppLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case turkish = "tr"
    case english = "en"

    public var id: String { rawValue }

    public var nativeName: String {
        switch self {
        case .turkish: return "Türkçe"
        case .english: return "English"
        }
    }

    public var localeIdentifier: String {
        switch self {
        case .turkish: return "tr_TR"
        case .english: return "en_US"
        }
    }
}

public enum AppTheme: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    public var id: String { rawValue }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var language: AppLanguage
    public var theme: AppTheme
    public var showMenuBarIcon: Bool
    public var notificationsEnabled: Bool
    public var enabledServices: [ServiceID]

    public init(
        language: AppLanguage = .turkish,
        theme: AppTheme = .system,
        showMenuBarIcon: Bool = true,
        notificationsEnabled: Bool = true,
        enabledServices: [ServiceID] = ServiceID.allCases
    ) {
        self.language = language
        self.theme = theme
        self.showMenuBarIcon = showMenuBarIcon
        self.notificationsEnabled = notificationsEnabled
        self.enabledServices = enabledServices.isEmpty ? ServiceID.allCases : enabledServices
    }

    private enum CodingKeys: String, CodingKey {
        case language
        case theme
        case showMenuBarIcon
        case notificationsEnabled
        case enabledServices
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.language = try container.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .turkish
        self.theme = try container.decodeIfPresent(AppTheme.self, forKey: .theme) ?? .system
        self.showMenuBarIcon = try container.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? true
        self.notificationsEnabled = try container.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? true

        if let rawIDs = try container.decodeIfPresent([String].self, forKey: .enabledServices) {
            let parsed = rawIDs.compactMap(ServiceID.init(rawValue:))
            self.enabledServices = parsed.isEmpty ? ServiceID.allCases : parsed
        } else {
            self.enabledServices = ServiceID.allCases
        }
    }

    public func isServiceEnabled(_ id: ServiceID) -> Bool {
        enabledServices.contains(id)
    }
}

public extension AppGroup {
    static let settingsFileName = "settings.json"
    static let refreshRequestFileName = "refresh.request"

    static var settingsFileURL: URL? {
        containerURL?.appendingPathComponent(settingsFileName, isDirectory: false)
    }

    static var refreshRequestURL: URL? {
        containerURL?.appendingPathComponent(refreshRequestFileName, isDirectory: false)
    }

    static func loadSettings() -> AppSettings {
        if let url = settingsFileURL,
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            return decoded
        }
        return AppSettings()
    }

    static func saveSettings(_ settings: AppSettings, notify: Bool = false) {
        guard let container = containerURL else { return }
        try? FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        let url = container.appendingPathComponent(settingsFileName, isDirectory: false)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(settings) {
            try? data.write(to: url, options: [.atomic])
        }
        if notify {
            DarwinIPC.post(DarwinIPC.settingsChangedName)
        }
    }

    static func writeRefreshRequest() {
        guard let container = containerURL else { return }
        try? FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        let url = container.appendingPathComponent(refreshRequestFileName, isDirectory: false)
        let stamp = String(Date().timeIntervalSince1970)
        try? stamp.data(using: .utf8)?.write(to: url, options: [.atomic])
        DarwinIPC.post(DarwinIPC.refreshRequestedName)
    }
}

public struct L10n: Sendable {
    public let language: AppLanguage

    public init(_ language: AppLanguage) {
        self.language = language
    }

    public static var current: L10n {
        L10n(AppGroup.loadSettings().language)
    }

    // MARK: - Widget Strings

    public var smallHeaderTitle: String {
        switch language {
        case .turkish: return "Kotalar"
        case .english: return "Quotas"
        }
    }

    public var mediumHeaderTitle: String {
        switch language {
        case .turkish: return "AI Kotaları"
        case .english: return "AI Quotas"
        }
    }

    public var smallWaiting: String {
        switch language {
        case .turkish: return "bekleniyor"
        case .english: return "waiting"
        }
    }

    public var mediumWaiting: String {
        switch language {
        case .turkish: return "veri bekleniyor"
        case .english: return "waiting for data"
        }
    }

    public var stalePrefix: String {
        switch language {
        case .turkish: return "eski"
        case .english: return "stale"
        }
    }

    public var noData: String {
        switch language {
        case .turkish: return "veri yok"
        case .english: return "no data"
        }
    }

    public var resetDone: String {
        switch language {
        case .turkish: return "sıfırlandı"
        case .english: return "reset"
        }
    }

    public var resetUnknown: String {
        switch language {
        case .turkish: return "sıfırlanma: —"
        case .english: return "resets: —"
        }
    }

    public func resetIn(_ duration: String) -> String {
        switch language {
        case .turkish: return "sıfırlanma: \(duration)"
        case .english: return "resets in \(duration)"
        }
    }

    public func windowLabel(_ canonical: String) -> String {
        switch language {
        case .turkish:
            switch canonical {
            case "5h": return "5s"
            case "7d": return "7g"
            case "Mo": return "Ay"
            case "Quota": return "Kota"
            default: return canonical
            }
        case .english:
            switch canonical {
            case "5s": return "5h"
            case "7g": return "7d"
            case "Ay": return "Mo"
            case "Kota": return "Quota"
            default: return canonical
            }
        }
    }

    public func localizedNote(_ rawNote: String?) -> String {
        guard let rawNote, !rawNote.isEmpty else { return noData }
        if rawNote == "veri yok" || rawNote == "no data" {
            return noData
        }
        return rawNote
    }

    // MARK: - Menu Bar Strings

    public var appTooltip: String {
        switch language {
        case .turkish: return "AI Kota İzleyici"
        case .english: return "AI Quota Monitor"
        }
    }

    public var menuUpdating: String {
        switch language {
        case .turkish: return "AI Kotaları — Güncelleniyor…"
        case .english: return "AI Quotas — Updating…"
        }
    }

    public func menuLastUpdated(_ timeString: String) -> String {
        switch language {
        case .turkish: return "AI Kotaları — Son: \(timeString)"
        case .english: return "AI Quotas — Updated: \(timeString)"
        }
    }

    public var menuRefreshNow: String {
        switch language {
        case .turkish: return "Şimdi Yenile"
        case .english: return "Refresh Now"
        }
    }

    public var menuLaunchAtLogin: String {
        switch language {
        case .turkish: return "Oturum Açılışında Başlat"
        case .english: return "Launch at Login"
        }
    }

    public var menuNotifications: String {
        switch language {
        case .turkish: return "Kota Bildirimleri"
        case .english: return "Quota Alerts"
        }
    }

    public var menuServices: String {
        switch language {
        case .turkish: return "Gösterilen Servisler"
        case .english: return "Visible Services"
        }
    }

    public var menuShowTrayIcon: String {
        switch language {
        case .turkish: return "Menü Çubuğu İkonunu Gizle"
        case .english: return "Hide Menu Bar Icon"
        }
    }

    public var menuLanguage: String {
        switch language {
        case .turkish: return "Dil"
        case .english: return "Language"
        }
    }

    public var menuAppearance: String {
        switch language {
        case .turkish: return "Görünüm"
        case .english: return "Appearance"
        }
    }

    public func themeName(_ theme: AppTheme) -> String {
        switch (language, theme) {
        case (.turkish, .system): return "Sistem"
        case (.turkish, .light): return "Açık"
        case (.turkish, .dark): return "Koyu"
        case (.english, .system): return "System"
        case (.english, .light): return "Light"
        case (.english, .dark): return "Dark"
        }
    }

    public var menuQuit: String {
        switch language {
        case .turkish: return "Çıkış"
        case .english: return "Quit"
        }
    }

    public func formatPercent(_ value: Int) -> String {
        switch language {
        case .turkish: return "%\(value)"
        case .english: return "\(value)%"
        }
    }

    // MARK: - Notification Strings

    public func highUsageTitle(service: String, percent: Int) -> String {
        switch language {
        case .turkish: return "\(service) kotası %\(percent) seviyesine ulaştı"
        case .english: return "\(service) quota reached \(percent)%"
        }
    }

    public func highUsageBody(resetText: String) -> String {
        switch language {
        case .turkish: return "5 saatlik pencere dolmak üzere (\(resetText))."
        case .english: return "Current quota window is nearly full (\(resetText))."
        }
    }

    public func quotaResetTitle(service: String) -> String {
        switch language {
        case .turkish: return "\(service) kotası sıfırlandı"
        case .english: return "\(service) quota has reset"
        }
    }

    public func quotaResetBody(windowLabel: String) -> String {
        switch language {
        case .turkish: return "\(windowLabel) kota penceresi tekrar kullanıma hazır."
        case .english: return "Your \(windowLabel) quota window is ready again."
        }
    }
}
