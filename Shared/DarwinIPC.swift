import CoreFoundation
import Foundation

public enum DarwinIPC {
    public static let refreshRequestedName = "dev.quotamonitor.refreshRequested"
    public static let settingsChangedName = "dev.quotamonitor.settingsChanged"

    public static func post(_ name: String) {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(
            center,
            CFNotificationName(name as CFString),
            nil,
            nil,
            true
        )
    }

    public static func observe(_ name: String, callback: @escaping @Sendable () -> Void) -> DarwinObserverToken {
        let token = DarwinObserverToken(name: name, callback: callback)
        token.register()
        return token
    }
}

public final class DarwinObserverToken: @unchecked Sendable {
    private let name: String
    private let callback: @Sendable () -> Void
    private var isRegistered = false

    fileprivate init(name: String, callback: @escaping @Sendable () -> Void) {
        self.name = name
        self.callback = callback
    }

    fileprivate func register() {
        guard !isRegistered else { return }
        isRegistered = true
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(
            center,
            observer,
            { _, observer, _, _, _ in
                guard let observer else { return }
                let instance = Unmanaged<DarwinObserverToken>.fromOpaque(observer).takeUnretainedValue()
                instance.callback()
            },
            name as CFString,
            nil,
            .deliverImmediately
        )
    }

    public func invalidate() {
        guard isRegistered else { return }
        isRegistered = false
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterRemoveObserver(center, observer, CFNotificationName(name as CFString), nil)
    }

    deinit {
        invalidate()
    }
}
