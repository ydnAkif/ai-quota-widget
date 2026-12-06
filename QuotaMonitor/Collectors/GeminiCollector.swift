import Foundation

struct GeminiCollector: Sendable {
    private static let loadCodeAssistURL = URL(string: "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist")!
    private static let retrieveQuotaURL = URL(string: "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota")!

    private let homeDirectory: URL
    private let credsURL: URL

    init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.homeDirectory = homeDirectory
        self.credsURL = homeDirectory
            .appendingPathComponent(".gemini", isDirectory: true)
            .appendingPathComponent("oauth_creds.json", isDirectory: false)
    }

    func collect() async -> ServiceQuota {
        let now = Date()

        // 1. Primary path: official `agy usage --json` CLI (Antigravity manages its own auth/refresh)
        if let agyQuota = await collectViaAgyCLI(at: now) {
            return agyQuota
        }

        // 2. Fallback path: ~/.gemini/oauth_creds.json -> Google Code Assist retrieveUserQuota
        if let codeAssistQuota = await collectViaCodeAssistAPI(at: now) {
            return codeAssistQuota
        }

        return .unavailable(.gemini, at: now)
    }

    // MARK: - Antigravity CLI (`agy usage --json`)

    private func collectViaAgyCLI(at now: Date) async -> ServiceQuota? {
        guard let agyURL = resolveAgyBinaryURL() else {
            return nil
        }

        // Retry once on transient CLI/network hiccup
        var rawData: Data?
        for attempt in 0..<2 {
            if let data = await runProcess(executableURL: agyURL, arguments: ["usage", "--json"], timeout: 25),
               !data.isEmpty {
                rawData = data
                break
            }
            if attempt == 0 {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }

        guard let data = rawData,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let command = json["command"] as? [String: Any],
              let cmdData = command["data"] as? [String: Any],
              let groups = cmdData["groups"] as? [[String: Any]] else {
            return nil
        }

        // Prefer the "Gemini Models" group; fall back to the first group with buckets
        let targetGroup = groups.first { group in
            let name = (group["name"] as? String)?.lowercased() ?? ""
            return name.contains("gemini")
        } ?? groups.first

        guard let buckets = targetGroup?["buckets"] as? [[String: Any]], !buckets.isEmpty else {
            return nil
        }

        var fiveHour: QuotaWindow?
        var weekly: QuotaWindow?

        for bucket in buckets {
            guard let remaining = doubleValue(bucket["remaining_fraction"]) else { continue }
            let usedPercent = min(max((1.0 - remaining) * 100.0, 0), 100)
            let parsedReset = QuotaTimeFormatter.parseISO8601(bucket["reset_time"] as? String)
            // Treat epoch-zero placeholder ("1970-01-01T00:00:00Z") as nil (window not yet started)
            let resetDate = parsedReset.flatMap { $0.timeIntervalSince1970 > 86_400 ? $0 : nil }

            let window = (bucket["window"] as? String)?.lowercased() ?? ""
            let id = (bucket["id"] as? String)?.lowercased() ?? ""

            if window == "5h" || id.contains("5h") {
                fiveHour = QuotaWindow(label: "5s", usedPercent: usedPercent, resetsAt: resetDate)
            } else if window == "weekly" || id.contains("weekly") {
                weekly = QuotaWindow(label: "7g", usedPercent: usedPercent, resetsAt: resetDate)
            }
        }

        guard fiveHour != nil || weekly != nil else {
            return nil
        }

        return ServiceQuota(
            id: .gemini,
            status: .ok,
            primary: fiveHour ?? weekly,
            secondary: fiveHour != nil ? weekly : nil,
            updatedAt: now
        )
    }

    private func resolveAgyBinaryURL() -> URL? {
        let fm = FileManager.default
        let candidates = [
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
            homeDirectory.appendingPathComponent(".gemini/antigravity/bin/agy").path,
            homeDirectory.appendingPathComponent(".local/bin/agy").path
        ]
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    private func runProcess(executableURL: URL, arguments: [String], timeout: TimeInterval) async -> Data? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = executableURL
                process.arguments = arguments

                // Ensure HOME and Homebrew paths are available under LaunchServices
                var env = ProcessInfo.processInfo.environment
                if env["HOME"] == nil || env["HOME"]?.isEmpty == true {
                    env["HOME"] = FileManager.default.homeDirectoryForCurrentUser.path
                }
                let basePath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
                if !basePath.contains("/opt/homebrew/bin") {
                    env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(basePath)"
                }
                process.environment = env

                let stdoutPipe = Pipe()
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = stdoutPipe
                process.standardError = FileHandle.nullDevice

                let finishLock = NSLock()
                var didResume = false
                let resumeOnce: (Data?) -> Void = { result in
                    finishLock.lock()
                    defer { finishLock.unlock() }
                    guard !didResume else { return }
                    didResume = true
                    continuation.resume(returning: result)
                }

                let timeoutWork = DispatchWorkItem {
                    if process.isRunning {
                        process.terminate()
                    }
                    resumeOnce(nil)
                }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: timeoutWork)

                do {
                    try process.run()
                    let outputData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    timeoutWork.cancel()

                    guard process.terminationStatus == 0, !outputData.isEmpty else {
                        resumeOnce(nil)
                        return
                    }
                    resumeOnce(outputData)
                } catch {
                    timeoutWork.cancel()
                    resumeOnce(nil)
                }
            }
        }
    }

    // MARK: - Fallback: Google Code Assist API via ~/.gemini/oauth_creds.json

    private func collectViaCodeAssistAPI(at now: Date) async -> ServiceQuota? {
        guard let data = try? Data(contentsOf: credsURL),
              let creds = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = creds["access_token"] as? String,
              !accessToken.isEmpty else {
            return nil
        }

        if let expiryMs = doubleValue(creds["expiry_date"]),
           Date(timeIntervalSince1970: expiryMs / 1000.0) <= now {
            return nil
        }

        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }

        let projectID = await fetchCodeAssistProjectID(accessToken: accessToken, session: session)

        var quotaBody: [String: Any] = [:]
        if let projectID, !projectID.isEmpty {
            quotaBody["project"] = projectID
        }

        guard let bodyData = try? JSONSerialization.data(withJSONObject: quotaBody) else {
            return nil
        }

        var request = URLRequest(url: Self.retrieveQuotaURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 12
        request.httpBody = bodyData
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (respData, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: respData) as? [String: Any],
              let buckets = json["buckets"] as? [[String: Any]],
              !buckets.isEmpty else {
            return nil
        }

        struct ParsedBucket {
            let model: String
            let usedPercent: Double
            let resetsAt: Date?
        }

        let parsed: [ParsedBucket] = buckets.compactMap { bucket in
            guard let remaining = doubleValue(bucket["remainingFraction"]) else { return nil }
            let used = min(max((1.0 - remaining) * 100.0, 0), 100)
            let reset = QuotaTimeFormatter.parseISO8601(bucket["resetTime"] as? String)
            let model = (bucket["modelId"] as? String) ?? "gemini"
            return ParsedBucket(model: model, usedPercent: used, resetsAt: reset)
        }

        guard !parsed.isEmpty else {
            return nil
        }

        let sorted = parsed.sorted { $0.usedPercent > $1.usedPercent }
        let top = sorted[0]
        let primary = QuotaWindow(label: shortModelLabel(top.model), usedPercent: top.usedPercent, resetsAt: top.resetsAt)

        var secondary: QuotaWindow?
        if let other = sorted.dropFirst().first(where: { shortModelLabel($0.model) != shortModelLabel(top.model) }) {
            secondary = QuotaWindow(label: shortModelLabel(other.model), usedPercent: other.usedPercent, resetsAt: other.resetsAt)
        }

        return ServiceQuota(
            id: .gemini,
            status: .ok,
            primary: primary,
            secondary: secondary,
            updatedAt: now
        )
    }

    private func fetchCodeAssistProjectID(accessToken: String, session: URLSession) async -> String? {
        let payload: [String: Any] = [
            "metadata": [
                "ideType": "IDE_UNSPECIFIED",
                "platform": "PLATFORM_UNSPECIFIED",
                "pluginType": "GEMINI"
            ]
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return nil }

        var request = URLRequest(url: Self.loadCodeAssistURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.httpBody = body
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        if let str = json["cloudaicompanionProject"] as? String, !str.isEmpty {
            return str
        }
        if let dict = json["cloudaicompanionProject"] as? [String: Any],
           let id = dict["id"] as? String, !id.isEmpty {
            return id
        }
        return nil
    }

    private func shortModelLabel(_ modelId: String) -> String {
        let lower = modelId.lowercased()
        if lower.contains("pro") { return "Pro" }
        if lower.contains("flash") { return "Flash" }
        return "Kota"
    }

    private func doubleValue(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s) }
        return nil
    }
}
