import CoreServices
import Foundation

final class DirectoryWatcher: @unchecked Sendable {
    private let paths: [String]
    private let debounceInterval: TimeInterval
    private let minimumCooldown: TimeInterval
    private let onChange: @Sendable () -> Void

    private let queue = DispatchQueue(label: "dev.quotamonitor.fsevents", qos: .utility)
    private var stream: FSEventStreamRef?
    private var pendingWorkItem: DispatchWorkItem?
    private var lastTriggeredAt: Date = .distantPast

    init(
        paths: [String],
        debounceInterval: TimeInterval = 3.0,
        minimumCooldown: TimeInterval = 15.0,
        onChange: @escaping @Sendable () -> Void
    ) {
        self.paths = paths
        self.debounceInterval = debounceInterval
        self.minimumCooldown = minimumCooldown
        self.onChange = onChange
    }

    func start() {
        queue.async { [weak self] in
            self?.startStreamOnQueue()
        }
    }

    func stop() {
        queue.sync {
            pendingWorkItem?.cancel()
            pendingWorkItem = nil
            if let stream {
                FSEventStreamStop(stream)
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
                self.stream = nil
            }
        }
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }

    private func startStreamOnQueue() {
        guard stream == nil else { return }
        let existingPaths = paths.filter { FileManager.default.fileExists(atPath: $0) }
        guard !existingPaths.isEmpty else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let callback: FSEventStreamCallback = { _, clientCallBackInfo, numEvents, eventPaths, _, _ in
            guard let clientCallBackInfo, numEvents > 0 else { return }
            let watcher = Unmanaged<DirectoryWatcher>.fromOpaque(clientCallBackInfo).takeUnretainedValue()
            let cfArray = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue()
            guard let changedPaths = cfArray as? [String] else { return }

            let relevant = changedPaths.contains { path in
                path.hasSuffix(".jsonl") || path.hasSuffix(".json")
            }
            if relevant {
                watcher.scheduleDebouncedTriggerOnQueue()
            }
        }

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents |
            kFSEventStreamCreateFlagNoDefer |
            kFSEventStreamCreateFlagUseCFTypes
        )

        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            existingPaths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            1.0,
            flags
        ) else {
            return
        }

        FSEventStreamSetDispatchQueue(created, queue)
        FSEventStreamStart(created)
        self.stream = created
    }

    private func scheduleDebouncedTriggerOnQueue() {
        pendingWorkItem?.cancel()

        let now = Date()
        let elapsed = now.timeIntervalSince(lastTriggeredAt)
        let delay = max(debounceInterval, minimumCooldown - elapsed)

        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lastTriggeredAt = Date()
            self.onChange()
        }
        pendingWorkItem = item
        queue.asyncAfter(deadline: .now() + delay, execute: item)
    }
}
