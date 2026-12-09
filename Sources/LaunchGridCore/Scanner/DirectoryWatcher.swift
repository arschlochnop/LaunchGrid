import CoreServices
import Foundation

/// Monitors application directories using macOS FSEvents and notifies on changes with debouncing.
public final class DirectoryWatcher: @unchecked Sendable {
    private let directories: [URL]
    private let debounceInterval: TimeInterval
    private let onChange: @Sendable () -> Void

    private let queue = DispatchQueue(label: "com.launchgrid.directory-watcher", qos: .utility)
    private var streamRef: FSEventStreamRef?
    private var debounceWorkItem: DispatchWorkItem?
    private var isStarted = false

    public init(
        directories: [URL] = AppScanner.defaultDirectories,
        debounceInterval: TimeInterval = 0.55,
        onChange: @escaping @Sendable () -> Void
    ) {
        self.directories = directories
        self.debounceInterval = debounceInterval
        self.onChange = onChange
    }

    deinit {
        stop()
    }

    public func start() {
        queue.sync {
            guard !isStarted else { return }

            let existingPaths = directories
                .map { $0.resolvingSymlinksInPath().standardizedFileURL.path }
                .filter { FileManager.default.fileExists(atPath: $0) }

            guard !existingPaths.isEmpty else { return }

            var context = FSEventStreamContext(
                version: 0,
                info: Unmanaged.passUnretained(self).toOpaque(),
                retain: nil,
                release: nil,
                copyDescription: nil
            )

            let flags = FSEventStreamCreateFlags(
                kFSEventStreamCreateFlagUseCFTypes |
                kFSEventStreamCreateFlagNoDefer
            )

            guard let stream = FSEventStreamCreate(
                kCFAllocatorDefault,
                DirectoryWatcher.eventCallback,
                &context,
                existingPaths as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                0.25,
                flags
            ) else {
                return
            }

            FSEventStreamSetDispatchQueue(stream, queue)
            if FSEventStreamStart(stream) {
                streamRef = stream
                isStarted = true
            } else {
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
            }
        }
    }

    public func stop() {
        queue.sync {
            debounceWorkItem?.cancel()
            debounceWorkItem = nil

            if let stream = streamRef {
                FSEventStreamStop(stream)
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
                streamRef = nil
            }
            isStarted = false
        }
    }

    private func scheduleCallback() {
        debounceWorkItem?.cancel()
        let callback = onChange
        let work = DispatchWorkItem {
            callback()
        }
        debounceWorkItem = work
        queue.asyncAfter(deadline: .now() + debounceInterval, execute: work)
    }

    private static let eventCallback: FSEventStreamCallback = { _, info, _, _, _, _ in
        guard let info else { return }
        let watcher = Unmanaged<DirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
        watcher.scheduleCallback()
    }
}
