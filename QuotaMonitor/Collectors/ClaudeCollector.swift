import Foundation
import Security

struct ClaudeCollector: Sendable {
    private static let keychainService = "Claude Code-credentials"
    private static let usageEndpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!

    func collect() async -> ServiceQuota {
        let now = Date()
        guard let accessToken = readAccessTokenFromKeychain(), !accessToken.isEmpty else {
            return .unavailable(.claude, at: now)
        }

        var request = URLRequest(url: Self.usageEndpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 12
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              http.statusCode == 200 else {
            return .unavailable(.claude, at: now)
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .unavailable(.claude, at: now)
        }

        let primary = parseWindow(json["five_hour"] as? [String: Any], label: "5s")
        let secondary = parseWindow(json["seven_day"] as? [String: Any], label: "7g")

        guard primary != nil || secondary != nil else {
            return .unavailable(.claude, at: now)
        }

        return ServiceQuota(
            id: .claude,
            status: .ok,
            primary: primary ?? secondary,
            secondary: primary != nil ? secondary : nil,
            updatedAt: now
        )
    }

    private func readAccessTokenFromKeychain() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = json["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String else {
            return nil
        }
        return token
    }

    private func parseWindow(_ dict: [String: Any]?, label: String) -> QuotaWindow? {
        guard let dict else { return nil }
        guard let utilization = doubleValue(dict["utilization"]) ?? doubleValue(dict["utilization_precise"]) else {
            return nil
        }
        let resetsAt = QuotaTimeFormatter.parseISO8601(dict["resets_at"] as? String)
        return QuotaWindow(label: label, usedPercent: utilization, resetsAt: resetsAt)
    }

    private func doubleValue(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s) }
        return nil
    }
}
