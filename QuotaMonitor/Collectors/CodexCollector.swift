import Foundation

struct CodexCollector: Sendable {
    private let sessionsDirectory: URL

    init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.sessionsDirectory = homeDirectory
            .appendingPathComponent(".codex", isDirectory: true)
            .appendingPathComponent("sessions", isDirectory: true)
    }

    func collect() async -> ServiceQuota {
        let now = Date()
        let fm = FileManager.default
        guard fm.fileExists(atPath: sessionsDirectory.path) else {
            return .unavailable(.codex, at: now)
        }

        let jsonlFiles = findSortedSessionFiles(in: sessionsDirectory)
        guard !jsonlFiles.isEmpty else {
            return .unavailable(.codex, at: now)
        }

        for fileURL in jsonlFiles.prefix(10) {
            if let rateLimits = extractLastRateLimits(from: fileURL) {
                let primary = parseWindow(rateLimits["primary"] as? [String: Any], label: "5s")
                let secondary = parseWindow(rateLimits["secondary"] as? [String: Any], label: "7g")
                if primary != nil || secondary != nil {
                    return ServiceQuota(
                        id: .codex,
                        status: .ok,
                        primary: primary ?? secondary,
                        secondary: primary != nil ? secondary : nil,
                        updatedAt: now
                    )
                }
            }
        }

        return .unavailable(.codex, at: now)
    }

    private func findSortedSessionFiles(in root: URL) -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var items: [(URL, Date)] = []
        for case let url as URL in enumerator {
            guard url.pathExtension == "jsonl" else { continue }
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true else { continue }
            items.append((url, values.contentModificationDate ?? .distantPast))
        }

        items.sort { $0.1 > $1.1 }
        return items.map(\.0)
    }

    private func extractLastRateLimits(from fileURL: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: fileURL),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }

        var lastRateLimits: [String: Any]?
        for line in text.split(whereSeparator: \.isNewline) {
            guard line.contains("rate_limits") else { continue }
            guard let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }
            if let rl = findRateLimitsDictionary(in: obj) {
                lastRateLimits = rl
            }
        }
        return lastRateLimits
    }

    private func findRateLimitsDictionary(in dict: [String: Any]) -> [String: Any]? {
        if let rl = dict["rate_limits"] as? [String: Any] {
            return rl
        }
        for value in dict.values {
            if let sub = value as? [String: Any],
               let rl = findRateLimitsDictionary(in: sub) {
                return rl
            }
        }
        return nil
    }

    private func parseWindow(_ dict: [String: Any]?, label: String) -> QuotaWindow? {
        guard let dict else { return nil }
        guard let usedPercent = doubleValue(dict["used_percent"]) else { return nil }
        let resetsAt: Date?
        if let unix = doubleValue(dict["resets_at"]) {
            resetsAt = Date(timeIntervalSince1970: unix)
        } else {
            resetsAt = nil
        }
        return QuotaWindow(label: label, usedPercent: usedPercent, resetsAt: resetsAt)
    }

    private func doubleValue(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s) }
        return nil
    }
}
