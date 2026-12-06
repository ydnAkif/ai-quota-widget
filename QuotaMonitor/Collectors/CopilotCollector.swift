import Foundation
import Security

struct CopilotCollector: Sendable {
    private static let copilotUserURL = URL(string: "https://api.github.com/copilot_internal/user")!
    private static let ghKeychainService = "gh:github.com"

    private let homeDirectory: URL

    init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.homeDirectory = homeDirectory
    }

    func collect() async -> ServiceQuota {
        let now = Date()
        guard let token = await resolveGitHubToken(), !token.isEmpty else {
            return .unavailable(.copilot, at: now)
        }

        var request = URLRequest(url: Self.copilotUserURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 12
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("QuotaMonitor/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("vscode/1.100.0", forHTTPHeaderField: "Editor-Version")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")

        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .unavailable(.copilot, at: now)
        }

        let resetDate = parseResetDate(from: json)

        // Paid / Individual / Pro / Faculty plan: quota_snapshots.premium_interactions
        if let snapshots = json["quota_snapshots"] as? [String: Any] {
            if let premium = snapshots["premium_interactions"] as? [String: Any],
               let window = parseSnapshotWindow(premium, label: "Ay", resetDate: resetDate) {
                let badge = buildUsageBadge(from: premium)
                return ServiceQuota(
                    id: .copilot,
                    status: .ok,
                    primary: window,
                    secondary: nil,
                    detailBadge: badge,
                    updatedAt: now
                )
            }

            // Fallback to chat or completions if premium_interactions is absent
            for key in ["chat", "completions"] {
                if let entry = snapshots[key] as? [String: Any],
                   (entry["unlimited"] as? Bool) != true,
                   let window = parseSnapshotWindow(entry, label: "Ay", resetDate: resetDate) {
                    let badge = buildUsageBadge(from: entry)
                    return ServiceQuota(
                        id: .copilot,
                        status: .ok,
                        primary: window,
                        secondary: nil,
                        detailBadge: badge,
                        updatedAt: now
                    )
                }
            }
        }

        // Free tier fallback: limited_user_quotas + monthly_quotas
        if let limited = json["limited_user_quotas"] as? [String: Any],
           let monthly = json["monthly_quotas"] as? [String: Any] {
            let limitedReset = parseDateField(json["limited_user_reset_date"] as? String) ?? resetDate
            if let chatRem = doubleValue(limited["chat"]),
               let chatTotal = doubleValue(monthly["chat"]), chatTotal > 0 {
                let usedPct = min(max((1.0 - chatRem / chatTotal) * 100.0, 0), 100)
                let usedCount = max(0, Int((chatTotal - chatRem).rounded()))
                return ServiceQuota(
                    id: .copilot,
                    status: .ok,
                    primary: QuotaWindow(label: "Ay", usedPercent: usedPct, resetsAt: limitedReset),
                    detailBadge: "\(usedCount)/\(Int(chatTotal))",
                    updatedAt: now
                )
            }
        }

        return .unavailable(.copilot, at: now)
    }

    // MARK: - Token Resolution (never logs tokens)

    private func resolveGitHubToken() async -> String? {
        if let kcToken = readTokenFromKeychain(service: Self.ghKeychainService) {
            return kcToken
        }
        if let fileToken = readTokenFromCopilotConfigFiles() {
            return fileToken
        }
        if let ghToken = await readTokenFromGHCLI() {
            return ghToken
        }
        return nil
    }

    private func readTokenFromKeychain(service: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              var raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }

        // `gh` CLI stores tokens in macOS Keychain with a "go-keyring-base64:" prefix
        let prefix = "go-keyring-base64:"
        if raw.hasPrefix(prefix) {
            let b64 = String(raw.dropFirst(prefix.count))
            if let decoded = Data(base64Encoded: b64),
               let str = String(data: decoded, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !str.isEmpty {
                raw = str
            }
        }
        return raw
    }

    private func readTokenFromCopilotConfigFiles() -> String? {
        let configDir = homeDirectory
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("github-copilot", isDirectory: true)

        for filename in ["apps.json", "hosts.json"] {
            let url = configDir.appendingPathComponent(filename)
            guard let data = try? Data(contentsOf: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            for value in json.values {
                if let entry = value as? [String: Any],
                   let token = entry["oauth_token"] as? String,
                   !token.isEmpty {
                    return token
                }
            }
        }
        return nil
    }

    private func readTokenFromGHCLI() async -> String? {
        let fm = FileManager.default
        let candidates = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"]
        guard let ghPath = candidates.first(where: { fm.isExecutableFile(atPath: $0) }) else {
            return nil
        }

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: ghPath)
                process.arguments = ["auth", "token"]
                let stdout = Pipe()
                let stderr = Pipe()
                process.standardOutput = stdout
                process.standardError = stderr

                do {
                    try process.run()
                    let data = stdout.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    guard process.terminationStatus == 0,
                          let token = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !token.isEmpty else {
                        continuation.resume(returning: nil)
                        return
                    }
                    continuation.resume(returning: token)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    // MARK: - Parsing Helpers

    private func parseSnapshotWindow(_ dict: [String: Any], label: String, resetDate: Date?) -> QuotaWindow? {
        if (dict["unlimited"] as? Bool) == true {
            return QuotaWindow(label: label, usedPercent: 0, resetsAt: resetDate)
        }
        if let pctRemaining = doubleValue(dict["percent_remaining"]) {
            let used = min(max(100.0 - pctRemaining, 0), 100)
            return QuotaWindow(label: label, usedPercent: used, resetsAt: resetDate)
        }
        if let entitlement = doubleValue(dict["entitlement"]), entitlement > 0,
           let remaining = doubleValue(dict["quota_remaining"]) ?? doubleValue(dict["remaining"]) {
            let used = min(max((1.0 - remaining / entitlement) * 100.0, 0), 100)
            return QuotaWindow(label: label, usedPercent: used, resetsAt: resetDate)
        }
        return nil
    }

    private func buildUsageBadge(from dict: [String: Any]) -> String? {
        guard let entitlement = doubleValue(dict["entitlement"]), entitlement > 0 else {
            return nil
        }
        if let remaining = doubleValue(dict["quota_remaining"]) ?? doubleValue(dict["remaining"]) {
            let used = max(0, Int((entitlement - remaining).rounded()))
            return "\(used)/\(Int(entitlement.rounded()))"
        }
        if let creditsUsed = doubleValue(dict["credits_used"]) {
            return "\(Int(creditsUsed.rounded()))/\(Int(entitlement.rounded()))"
        }
        return nil
    }

    private func parseResetDate(from json: [String: Any]) -> Date? {
        if let utc = json["quota_reset_date_utc"] as? String,
           let date = QuotaTimeFormatter.parseISO8601(utc) {
            return date
        }
        if let dateStr = json["quota_reset_date"] as? String {
            return parseDateField(dateStr)
        }
        return nil
    }

    private func parseDateField(_ str: String?) -> Date? {
        guard let str, !str.isEmpty else { return nil }
        if let iso = QuotaTimeFormatter.parseISO8601(str) {
            return iso
        }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "yyyy-MM-dd"
        return df.date(from: str)
    }

    private func doubleValue(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s) }
        return nil
    }
}
