import Foundation
import ServiceManagement
import os.log

@MainActor
final class LoginItemManager {
    private static let optOutKey = "QuotaMonitor.loginItemUserDisabled"
    private let logger = Logger(subsystem: AppGroup.bundleID, category: "LoginItem")

    var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    var statusDescription: String {
        switch SMAppService.mainApp.status {
        case .enabled:
            return "Etkin"
        case .requiresApproval:
            return "Sistem Ayarları onayı gerekli"
        case .notRegistered:
            return "Devre dışı"
        case .notFound:
            return "Bulunamadı"
        @unknown default:
            return "Bilinmiyor"
        }
    }

    /// Registers automatically on first launch unless the user explicitly disabled it.
    func ensureRegisteredIfNeeded() {
        let userDisabled = UserDefaults.standard.bool(forKey: Self.optOutKey)
        guard !userDisabled else { return }

        let status = SMAppService.mainApp.status
        guard status == .notRegistered else { return }

        do {
            try SMAppService.mainApp.register()
            logger.info("Registered SMAppService.mainApp for launch at login.")
        } catch {
            logger.warning("SMAppService.mainApp register deferred: \(error.localizedDescription, privacy: .public)")
        }
    }

    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(!enabled, forKey: Self.optOutKey)
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            logger.error("SMAppService toggle failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
