import Foundation

struct KimiCollector: Sendable {
    private static let clientID = "17e5f671-d194-4dfb-9706-5516cb48c098"
    private static let defaultBaseURL = "https://api.kimi.com/coding/v1"
    private static let defaultOAuthHost = "https://auth.kimi.com"
    private static let globalBaseURL = "https://api.kimi.ai/coding/v1"
    private static let globalOAuthHost = "https://auth.kimi.ai"

    private let kimiHome: URL

    init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.kimiHome = homeDirectory.appendingPathComponent(".kimi-code", isDirectory: true)
    }

    private struct KimiConfig {
        var baseURL: String
        var oauthHost: String
        var oauthKey: String?
    }

    private struct KimiTokenFile: Codable {
        var access_token: String
        var refresh_token: String?
        var expires_at: Double?
        var scope: String?
        var token_type: String?
        var expires_in: Int?
    }

    func collect() async -> ServiceQuota {
        let now = Date()
        let config = loadConfig()
        guard let credURL = resolveCredentialFileURL(oauthKey: config.oauthKey),
              var tokenFile = loadTokenFile(at: credURL) else {
            return .unavailable(.kimi, at: now)
        }

        let headers = buildDeviceHeaders()
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }

        // Refresh proactively if expired or expiring within 60 seconds
        let nowEpoch = now.timeIntervalSince1970
        if let expiresAt = tokenFile.expires_at, nowEpoch >= expiresAt - 60 {
            if let refreshed = await refreshToken(
                current: tokenFile,
                oauthHost: config.oauthHost,
                headers: headers,
                session: session
            ) {
                tokenFile = refreshed
                saveTokenFileAtomically(refreshed, to: credURL)
            }
        }

        guard let usageURL = URL(string: "\(config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/usages") else {
            return .unavailable(.kimi, at: now)
        }

        var (status, data) = await fetchUsages(
            url: usageURL,
            accessToken: tokenFile.access_token,
            headers: headers,
            session: session
        )

        // Retry once with refreshed token if server returned 401
        if status == 401,
           let refreshed = await refreshToken(
                current: tokenFile,
                oauthHost: config.oauthHost,
                headers: headers,
                session: session
           ) {
            tokenFile = refreshed
            saveTokenFileAtomically(refreshed, to: credURL)
            (status, data) = await fetchUsages(
                url: usageURL,
                accessToken: tokenFile.access_token,
                headers: headers,
                session: session
            )
        }

        guard status == 200,
              let data,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .unavailable(.kimi, at: now)
        }

        var primary: QuotaWindow?
        var secondary: QuotaWindow?

        if let usages = json["usages"] as? [String: Any] {
            primary = parseUsageEntry(usages["limit_5h"] as? [String: Any], label: "5s")
            if let weekly = parseUsageEntry(usages["limit_7d"] as? [String: Any], label: "7g") {
                secondary = weekly
            } else if let monthly = parseUsageEntry(usages["limit_month_total"] as? [String: Any], label: "Ay") {
                secondary = monthly
            }
        }

        // Fallback to `limits` array if `usages.limit_5h` wasn't present
        if primary == nil, let limits = json["limits"] as? [[String: Any]] {
            for item in limits {
                if let detail = item["detail"] as? [String: Any],
                   let limitVal = doubleValue(detail["limit"]), limitVal > 0,
                   let remaining = doubleValue(detail["remaining"]) {
                    let usedPct = max(0, min(100, (1.0 - remaining / limitVal) * 100.0))
                    let resetDate = QuotaTimeFormatter.parseISO8601(detail["resetTime"] as? String)
                    primary = QuotaWindow(label: "5s", usedPercent: usedPct, resetsAt: resetDate)
                    break
                }
            }
        }

        guard primary != nil || secondary != nil else {
            return .unavailable(.kimi, at: now)
        }

        return ServiceQuota(
            id: .kimi,
            status: .ok,
            primary: primary ?? secondary,
            secondary: primary != nil ? secondary : nil,
            updatedAt: now
        )
    }

    private func fetchUsages(
        url: URL,
        accessToken: String,
        headers: [String: String],
        session: URLSession
    ) async -> (Int?, Data?) {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 12
        for (k, v) in headers {
            request.setValue(v, forHTTPHeaderField: k)
        }
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse else {
            return (nil, nil)
        }
        return (http.statusCode, data)
    }

    private func refreshToken(
        current: KimiTokenFile,
        oauthHost: String,
        headers: [String: String],
        session: URLSession
    ) async -> KimiTokenFile? {
        guard let refreshToken = current.refresh_token, !refreshToken.isEmpty else {
            return nil
        }
        let host = oauthHost.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(host)/api/oauth/token") else {
            return nil
        }

        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "client_id", value: Self.clientID),
            URLQueryItem(name: "grant_type", value: "refresh_token"),
            URLQueryItem(name: "refresh_token", value: refreshToken)
        ]
        guard let body = components.percentEncodedQuery?.data(using: .utf8) else {
            return nil
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.httpBody = body
        for (k, v) in headers {
            request.setValue(v, forHTTPHeaderField: k)
        }
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let newAccess = json["access_token"] as? String, !newAccess.isEmpty else {
            return nil
        }

        let newRefresh = (json["refresh_token"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? refreshToken
        let expiresIn = intValue(json["expires_in"]) ?? 900
        let expiresAt = floor(Date().timeIntervalSince1970) + Double(expiresIn)
        let scope = (json["scope"] as? String) ?? current.scope ?? ""
        let tokenType = (json["token_type"] as? String) ?? current.token_type ?? "Bearer"

        return KimiTokenFile(
            access_token: newAccess,
            refresh_token: newRefresh,
            expires_at: expiresAt,
            scope: scope,
            token_type: tokenType,
            expires_in: expiresIn
        )
    }

    private func loadConfig() -> KimiConfig {
        var baseURL = Self.defaultBaseURL
        var oauthHost = Self.defaultOAuthHost
        var oauthKey: String?

        // Check ~/.kimi-code/region marker first
        let regionURL = kimiHome.appendingPathComponent("region")
        if let rawRegion = try? String(contentsOf: regionURL, encoding: .utf8) {
            if rawRegion.trimmingCharacters(in: .whitespacesAndNewlines) == "global" {
                baseURL = Self.globalBaseURL
                oauthHost = Self.globalOAuthHost
            }
        }

        // Override from ~/.kimi-code/config.toml if present
        let configURL = kimiHome.appendingPathComponent("config.toml")
        if let toml = try? String(contentsOf: configURL, encoding: .utf8) {
            var currentSection = ""
            for rawLine in toml.split(whereSeparator: \.isNewline) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.isEmpty || line.hasPrefix("#") { continue }
                if line.hasPrefix("[") && line.hasSuffix("]") {
                    currentSection = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                    continue
                }
                guard let eq = line.firstIndex(of: "=") else { continue }
                let k = line[..<eq].trimmingCharacters(in: .whitespaces)
                let v = unquote(String(line[line.index(after: eq)...]))

                if currentSection == #"providers."managed:kimi-code""# && k == "base_url" && !v.isEmpty {
                    baseURL = v
                } else if currentSection == #"providers."managed:kimi-code".oauth"# {
                    if k == "oauth_host" && !v.isEmpty {
                        oauthHost = v
                    } else if k == "key" && !v.isEmpty {
                        oauthKey = v
                    }
                }
            }
        }

        return KimiConfig(baseURL: baseURL, oauthHost: oauthHost, oauthKey: oauthKey)
    }

    private func resolveCredentialFileURL(oauthKey: String?) -> URL? {
        let credDir = kimiHome.appendingPathComponent("credentials", isDirectory: true)
        let fm = FileManager.default
        guard fm.fileExists(atPath: credDir.path) else { return nil }

        if let oauthKey {
            let trimmed = oauthKey.hasPrefix("oauth/") ? String(oauthKey.dropFirst(6)) : oauthKey
            if !trimmed.isEmpty && !trimmed.contains("/") && !trimmed.hasPrefix(".") {
                let candidate = credDir.appendingPathComponent("\(trimmed).json")
                if fm.fileExists(atPath: candidate.path) {
                    return candidate
                }
            }
        }

        let files = (try? fm.contentsOfDirectory(at: credDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let jsonFiles = files
            .filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasPrefix(".") }
            .sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return da > db
            }
        return jsonFiles.first
    }

    private func loadTokenFile(at url: URL) -> KimiTokenFile? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(KimiTokenFile.self, from: data)
    }

    private func saveTokenFileAtomically(_ token: KimiTokenFile, to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        guard let data = try? encoder.encode(token) else { return }

        let tmpURL = url.deletingLastPathComponent()
            .appendingPathComponent(".tmp.\(UUID().uuidString).json")
        do {
            try data.write(to: tmpURL, options: [])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmpURL.path)
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmpURL)
        } catch {
            try? FileManager.default.removeItem(at: tmpURL)
        }
    }

    private func buildDeviceHeaders() -> [String: String] {
        var headers: [String: String] = [
            "User-Agent": "KimiCode/2.9.0",
            "X-Msh-Platform": "kimi_code",
            "X-Msh-Version": "2.9.0",
            "X-Msh-Device-Name": Host.current().localizedName ?? ProcessInfo.processInfo.hostName,
            "X-Msh-Device-Model": "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "X-Msh-Os-Version": ProcessInfo.processInfo.operatingSystemVersionString
        ]

        let deviceIDURL = kimiHome.appendingPathComponent("device_id")
        if let rawID = try? String(contentsOf: deviceIDURL, encoding: .utf8) {
            let trimmed = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                headers["X-Msh-Device-Id"] = trimmed
            }
        }
        return headers
    }

    private func parseUsageEntry(_ dict: [String: Any]?, label: String) -> QuotaWindow? {
        guard let dict, let ratio = doubleValue(dict["used_ratio"]) else { return nil }
        let percent = ratio <= 1.0 ? ratio * 100.0 : ratio
        let resetAt = QuotaTimeFormatter.parseISO8601(dict["reset_time"] as? String)
        return QuotaWindow(label: label, usedPercent: percent, resetsAt: resetAt)
    }

    private func unquote(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if (trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"")) ||
           (trimmed.hasPrefix("'") && trimmed.hasSuffix("'")) {
            return String(trimmed.dropFirst().dropLast())
        }
        return trimmed
    }

    private func doubleValue(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s) }
        return nil
    }

    private func intValue(_ raw: Any?) -> Int? {
        if let i = raw as? Int { return i }
        if let d = raw as? Double { return Int(d) }
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String { return Int(s) }
        return nil
    }
}
