import Foundation
import UserNotifications
import os.log

actor QuotaNotificationManager {
    private let logger = Logger(subsystem: AppGroup.bundleID, category: "Notifications")
    private var hasEvaluatedBaseline = false
    private var alertedHighUsageCycles: Set<String> = []
    private var previousPercents: [ServiceID: (percent: Double, resetKey: String, label: String)] = [:]
    private var didRequestAuth = false

    func evaluate(snapshot: QuotaSnapshot, settings: AppSettings) async {
        let now = Date()

        // Always update internal state, even on first baseline pass or when notifications are disabled,
        // so enabling notifications later never fires stale alerts.
        defer { hasEvaluatedBaseline = true }

        for service in snapshot.services {
            guard service.status == .ok, let primary = service.primary else { continue }
            let pct = primary.effectivePercent(at: now)
            let resetEpoch = Int(primary.resetsAt?.timeIntervalSince1970 ?? 0)
            let cycleKey = "\(service.id.rawValue):\(resetEpoch)"
            let previous = previousPercents[service.id]

            defer {
                previousPercents[service.id] = (percent: pct, resetKey: cycleKey, label: primary.label)
            }

            // Skip firing alerts on the initial app launch baseline
            guard hasEvaluatedBaseline,
                  settings.notificationsEnabled,
                  settings.isServiceEnabled(service.id) else {
                if pct >= 90 {
                    alertedHighUsageCycles.insert(cycleKey)
                }
                continue
            }

            let l10n = L10n(settings.language)

            // 1. High usage crossing (>= 90%) once per reset cycle
            if pct >= 90,
               !alertedHighUsageCycles.contains(cycleKey),
               (previous?.percent ?? 0) < 90 {
                alertedHighUsageCycles.insert(cycleKey)
                let resetCaption = QuotaTimeFormatter.resetCaption(
                    until: primary.resetsAt,
                    from: now,
                    language: settings.language
                )
                await postNotification(
                    identifier: "high-\(cycleKey)",
                    title: l10n.highUsageTitle(service: service.id.displayName, percent: Int(pct.rounded())),
                    body: l10n.highUsageBody(resetText: resetCaption)
                )
            }

            // 2. Quota reset notification (previously >= 80%, now < 15% on a new cycle or rolled over)
            if let prev = previous,
               prev.percent >= 80,
               pct < 15,
               (prev.resetKey != cycleKey || pct == 0) {
                let winLabel = l10n.windowLabel(primary.label)
                await postNotification(
                    identifier: "reset-\(service.id.rawValue)-\(Int(now.timeIntervalSince1970))",
                    title: l10n.quotaResetTitle(service: service.id.displayName),
                    body: l10n.quotaResetBody(windowLabel: winLabel)
                )
            }
        }
    }

    func requestAuthorizationIfNeeded() {
        guard !didRequestAuth else { return }
        didRequestAuth = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, error in
            if let error {
                self.logger.debug("Notification authorization skipped: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func postNotification(identifier: String, title: String, body: String) async {
        requestAuthorizationIfNeeded()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        do {
            try await UNUserNotificationCenter.current().add(request)
        } catch {
            logger.debug("Failed to post notification: \(error.localizedDescription, privacy: .public)")
        }
    }
}
