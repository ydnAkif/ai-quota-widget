import Foundation

public enum AppGroup {
    /// Host bundle identifier injected via Info.plist (`$(APP_BUNDLE_ID)`).
    public static let bundleID: String = {
        if let id = Bundle.main.object(forInfoDictionaryKey: "HostBundleIdentifier") as? String,
           !id.isEmpty, !id.hasPrefix("$(") {
            return id
        }
        return Bundle.main.bundleIdentifier ?? "dev.quotamonitor.QuotaMonitor"
    }()

    /// macOS App Group identifier (`<TEAM_ID>.<APP_BUNDLE_ID>.quota`) injected via Info.plist.
    /// Prefixing with the signing certificate Team ID works with local Apple Development signing
    /// without requiring a Developer Portal provisioning profile.
    public static let identifier: String = {
        if let id = Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String,
           !id.isEmpty, !id.hasPrefix("."), !id.hasPrefix("$(") {
            return id
        }
        return "\(bundleID).quota"
    }()

    public static let quotaFileName = "quota.json"

    public static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
    }

    public static var quotaFileURL: URL? {
        containerURL?.appendingPathComponent(quotaFileName, isDirectory: false)
    }

    public static func loadSnapshot() -> QuotaSnapshot? {
        guard let url = quotaFileURL,
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(QuotaSnapshot.self, from: data)
    }

    public static func saveSnapshot(_ snapshot: QuotaSnapshot) throws {
        guard let container = containerURL else {
            throw QuotaStorageError.missingAppGroupContainer(identifier)
        }
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        let url = container.appendingPathComponent(quotaFileName, isDirectory: false)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(snapshot)
        try data.write(to: url, options: [.atomic])
    }
}

public enum QuotaStorageError: Error, LocalizedError {
    case missingAppGroupContainer(String)

    public var errorDescription: String? {
        switch self {
        case .missingAppGroupContainer(let id):
            return "App Group container unavailable for \(id)"
        }
    }
}

public enum ServiceID: String, Codable, CaseIterable, Identifiable, Sendable {
    case codex
    case claude
    case kimi
    case gemini
    case copilot

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .codex: return "Codex"
        case .claude: return "Claude"
        case .kimi: return "Kimi"
        case .gemini: return "Gemini"
        case .copilot: return "Copilot"
        }
    }
}

public enum ServiceStatus: String, Codable, Sendable {
    case ok
    case unavailable
}

public struct QuotaWindow: Codable, Equatable, Sendable {
    public let label: String
    public let usedPercent: Double
    public let resetsAt: Date?

    public init(label: String, usedPercent: Double, resetsAt: Date?) {
        self.label = label
        self.usedPercent = min(max(usedPercent, 0), 100)
        self.resetsAt = resetsAt
    }

    public func effectivePercent(at referenceDate: Date) -> Double {
        if let resetsAt, resetsAt <= referenceDate {
            return 0
        }
        return min(max(usedPercent, 0), 100)
    }
}

public struct ServiceQuota: Codable, Equatable, Identifiable, Sendable {
    public let id: ServiceID
    public let status: ServiceStatus
    public let primary: QuotaWindow?
    public let secondary: QuotaWindow?
    public let detailBadge: String?
    public let updatedAt: Date
    public let note: String?

    public init(
        id: ServiceID,
        status: ServiceStatus,
        primary: QuotaWindow? = nil,
        secondary: QuotaWindow? = nil,
        detailBadge: String? = nil,
        updatedAt: Date = Date(),
        note: String? = nil
    ) {
        self.id = id
        self.status = status
        self.primary = primary
        self.secondary = secondary
        self.detailBadge = detailBadge
        self.updatedAt = updatedAt
        self.note = note
    }

    public static func unavailable(_ id: ServiceID, at date: Date = Date(), note: String = "veri yok") -> ServiceQuota {
        ServiceQuota(id: id, status: .unavailable, primary: nil, secondary: nil, detailBadge: nil, updatedAt: date, note: note)
    }
}

public struct QuotaSnapshot: Codable, Equatable, Sendable {
    public let generatedAt: Date
    public let services: [ServiceQuota]

    public init(generatedAt: Date = Date(), services: [ServiceQuota]) {
        self.generatedAt = generatedAt
        self.services = services
    }

    private enum CodingKeys: String, CodingKey {
        case generatedAt
        case services
    }

    private struct LossyServiceQuota: Decodable {
        let value: ServiceQuota?
        init(from decoder: Decoder) {
            self.value = try? ServiceQuota(from: decoder)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.generatedAt = try container.decode(Date.self, forKey: .generatedAt)
        let rawServices = try container.decodeIfPresent([LossyServiceQuota].self, forKey: .services) ?? []
        self.services = rawServices.compactMap(\.value)
    }

    public static let staleThreshold: TimeInterval = 15 * 60

    public func isStale(at referenceDate: Date = Date()) -> Bool {
        referenceDate.timeIntervalSince(generatedAt) > Self.staleThreshold
    }

    public func service(for id: ServiceID) -> ServiceQuota {
        services.first(where: { $0.id == id }) ?? .unavailable(id, at: generatedAt)
    }

    public static func placeholder(at date: Date = Date()) -> QuotaSnapshot {
        QuotaSnapshot(
            generatedAt: date,
            services: [
                ServiceQuota(
                    id: .codex,
                    status: .ok,
                    primary: QuotaWindow(label: "5s", usedPercent: 42, resetsAt: date.addingTimeInterval(6120)),
                    secondary: QuotaWindow(label: "7g", usedPercent: 21, resetsAt: date.addingTimeInterval(259200)),
                    updatedAt: date
                ),
                ServiceQuota(
                    id: .claude,
                    status: .ok,
                    primary: QuotaWindow(label: "5s", usedPercent: 74, resetsAt: date.addingTimeInterval(4320)),
                    secondary: QuotaWindow(label: "7g", usedPercent: 17, resetsAt: date.addingTimeInterval(432000)),
                    updatedAt: date
                ),
                ServiceQuota(
                    id: .kimi,
                    status: .ok,
                    primary: QuotaWindow(label: "5s", usedPercent: 12, resetsAt: date.addingTimeInterval(11400)),
                    secondary: QuotaWindow(label: "Ay", usedPercent: 11, resetsAt: date.addingTimeInterval(1209600)),
                    updatedAt: date
                ),
                ServiceQuota(
                    id: .gemini,
                    status: .ok,
                    primary: QuotaWindow(label: "5s", usedPercent: 10, resetsAt: date.addingTimeInterval(16200)),
                    secondary: QuotaWindow(label: "7g", usedPercent: 3, resetsAt: date.addingTimeInterval(518400)),
                    updatedAt: date
                ),
                ServiceQuota(
                    id: .copilot,
                    status: .ok,
                    primary: QuotaWindow(label: "Ay", usedPercent: 11, resetsAt: date.addingTimeInterval(2160000)),
                    detailBadge: "162/1500",
                    updatedAt: date
                )
            ]
        )
    }
}
