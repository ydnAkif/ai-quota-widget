import Foundation
import WidgetKit
import os.log

actor QuotaCollectorCoordinator {
    private let logger = Logger(subsystem: AppGroup.bundleID, category: "Collector")
    private let codex = CodexCollector()
    private let claude = ClaudeCollector()
    private let kimi = KimiCollector()
    private let gemini = GeminiCollector()
    private let copilot = CopilotCollector()

    func collectAndSave() async -> QuotaSnapshot {
        async let codexResult = codex.collect()
        async let claudeResult = claude.collect()
        async let kimiResult = kimi.collect()
        async let geminiResult = gemini.collect()
        async let copilotResult = copilot.collect()

        let results = await [codexResult, claudeResult, kimiResult, geminiResult, copilotResult]
        let snapshot = QuotaSnapshot(generatedAt: Date(), services: results)

        do {
            try AppGroup.saveSnapshot(snapshot)
            WidgetCenter.shared.reloadAllTimelines()
            logger.info("Saved quota snapshot and reloaded widget timelines.")
        } catch {
            logger.error("Failed to save quota snapshot: \(error.localizedDescription, privacy: .public)")
        }

        return snapshot
    }
}
