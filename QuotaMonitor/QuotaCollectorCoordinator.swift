import Foundation
import WidgetKit
import os.log

actor QuotaCollectorCoordinator {
    /// Grace window during which a previous `.ok` reading is retained on transient network failure.
    private static let transientFallbackMaxAge: TimeInterval = 20 * 60

    private let logger = Logger(subsystem: AppGroup.bundleID, category: "Collector")
    private let codex = CodexCollector()
    private let claude = ClaudeCollector()
    private let kimi = KimiCollector()
    private let gemini = GeminiCollector()
    private let copilot = CopilotCollector()
    private let notificationManager = QuotaNotificationManager()

    func prepareNotificationsIfEnabled() async {
        let settings = AppGroup.loadSettings()
        if settings.notificationsEnabled {
            await notificationManager.requestAuthorizationIfNeeded()
        }
    }

    func collectAndSave() async -> QuotaSnapshot {
        let now = Date()
        let previousSnapshot = AppGroup.loadSnapshot()

        async let codexResult = codex.collect()
        async let claudeResult = claude.collect()
        async let kimiResult = kimi.collect()
        async let geminiResult = gemini.collect()
        async let copilotResult = copilot.collect()

        let rawResults = await [codexResult, claudeResult, kimiResult, geminiResult, copilotResult]

        // Retain recent valid readings if a network source experiences a momentary hiccup
        let mergedResults: [ServiceQuota] = rawResults.map { fresh in
            guard fresh.status == .unavailable,
                  let prev = previousSnapshot?.services.first(where: { $0.id == fresh.id }),
                  prev.status == .ok,
                  now.timeIntervalSince(prev.updatedAt) <= Self.transientFallbackMaxAge else {
                return fresh
            }
            return prev
        }

        let snapshot = QuotaSnapshot(generatedAt: now, services: mergedResults)

        do {
            try AppGroup.saveSnapshot(snapshot)
            WidgetCenter.shared.reloadAllTimelines()
            logger.info("Saved quota snapshot and reloaded widget timelines.")
        } catch {
            logger.error("Failed to save quota snapshot: \(error.localizedDescription, privacy: .public)")
        }

        let settings = AppGroup.loadSettings()
        await notificationManager.evaluate(snapshot: snapshot, settings: settings)

        return snapshot
    }
}
