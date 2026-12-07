import Foundation
import Darwin

/// Timing for change monitoring. Injectable so tests run in milliseconds.
struct ChangeMonitorConfig: Sendable {
    /// Granularity of the monitor loop. A directory event is noticed within one tick (debounce).
    var tick: Duration
    /// Running state is checked every this many ticks.
    var runningEveryTicks: Int
    /// Profile discovery is re-checked at least every this many ticks, even without a directory event
    /// (covers edits inside a launcher, where no directory event fires).
    var discoveryEveryTicks: Int

    static let standard = ChangeMonitorConfig(tick: .seconds(1), runningEveryTicks: 3, discoveryEveryTicks: 15)
}

/// Watches directories with kernel file-system events and reports "something happened" through a handler.
/// Only the directories' own entries are observed (no file contents). A watcher on a directory that
/// disappears is dropped and re-opened by `refresh()` once the directory exists again.
final class DirectoryWatcher: @unchecked Sendable {
    private let directories: [URL]
    private let handler: @Sendable () -> Void
    private let queue = DispatchQueue(label: "com.claudestudio.directory-watcher")
    private let lock = NSLock()
    private var sources: [String: DispatchSourceFileSystemObject] = [:]

    init(directories: [URL], handler: @escaping @Sendable () -> Void) {
        self.directories = directories
        self.handler = handler
    }

    deinit { stop() }

    /// Opens watchers for directories that exist and are not watched yet.
    func refresh() {
        lock.withLock {
            for directory in directories where sources[directory.path] == nil {
                let fd = open(directory.path, O_EVTONLY)
                guard fd >= 0 else { continue }
                let path = directory.path
                let source = DispatchSource.makeFileSystemObjectSource(
                    fileDescriptor: fd,
                    eventMask: [.write, .extend, .attrib, .link, .rename, .delete],
                    queue: queue)
                source.setEventHandler { [weak self, weak source] in
                    self?.handler()
                    if let source, !source.data.isDisjoint(with: [.rename, .delete]) { self?.drop(path) }
                }
                source.setCancelHandler { close(fd) }
                sources[path] = source
                source.resume()
            }
        }
    }

    func stop() {
        let all = lock.withLock { () -> [DispatchSourceFileSystemObject] in
            let current = Array(sources.values)
            sources.removeAll()
            return current
        }
        for source in all { source.cancel() }
    }

    private func drop(_ path: String) {
        let source = lock.withLock { sources.removeValue(forKey: path) }
        source?.cancel()
    }
}

/// Detects external profile changes (launchers added, removed or renamed; running state) while
/// someone is subscribed, and reports them through `emit`. Idle (no tasks, no watchers) otherwise.
///
/// Reads only what discovery and running detection already read. It never writes anything.
final class ProfileChangeMonitor: @unchecked Sendable {
    private let discovery: any ProfileDiscovering
    private let detector: any RunningProfileDetecting
    private let directories: [URL]
    private let config: ChangeMonitorConfig
    private let emit: @Sendable (StoreChange) -> Void

    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var watcher: DirectoryWatcher?
    private var dirty = false
    private var ready = false

    init(discovery: any ProfileDiscovering,
         detector: any RunningProfileDetecting,
         directories: [URL],
         config: ChangeMonitorConfig = .standard,
         emit: @escaping @Sendable (StoreChange) -> Void) {
        self.discovery = discovery
        self.detector = detector
        self.directories = directories
        self.config = config
        self.emit = emit
    }

    var isRunning: Bool { lock.withLock { task != nil } }

    /// True once the monitor has taken its baseline snapshot (changes after this are reported).
    var isReady: Bool { lock.withLock { ready } }

    func start() {
        lock.withLock {
            guard task == nil else { return }
            let watcher = DirectoryWatcher(directories: directories) { [weak self] in self?.markDirty() }
            watcher.refresh()
            self.watcher = watcher
            self.task = Task.detached { [self] in await self.run(watcher: watcher) }
        }
    }

    func stop() {
        let (task, watcher) = lock.withLock { () -> (Task<Void, Never>?, DirectoryWatcher?) in
            let current = (self.task, self.watcher)
            self.task = nil
            self.watcher = nil
            self.ready = false
            return current
        }
        task?.cancel()
        watcher?.stop()
    }

    // MARK: Loop

    private func markDirty() { lock.withLock { dirty = true } }
    private func consumeDirty() -> Bool { lock.withLock { let value = dirty; dirty = false; return value } }

    private func run(watcher: DirectoryWatcher) async {
        var lastSignature: String?
        var lastProfiles: [DiscoveredProfile] = []
        var lastRunning: Set<ProfileID>??

        func checkDiscovery(announce: Bool) {
            guard let result = try? discovery.discover() else { return }
            let signature = Self.signature(of: result.profiles)
            if announce, let previous = lastSignature, previous != signature { emit(.profilesChanged) }
            lastSignature = signature
            lastProfiles = result.profiles
        }
        func checkRunning(announce: Bool) {
            let running = detector.runningProfileIDs(among: lastProfiles)
            if announce, let previous = lastRunning, previous != running { emit(.runningStateChanged) }
            lastRunning = .some(running)
        }

        checkDiscovery(announce: false)
        checkRunning(announce: false)
        lock.withLock { ready = true }

        var ticks = 0
        while !Task.isCancelled {
            try? await Task.sleep(for: config.tick)
            if Task.isCancelled { break }
            ticks += 1
            if ticks % max(config.discoveryEveryTicks, 1) == 0 { watcher.refresh() }
            if consumeDirty() || ticks % max(config.discoveryEveryTicks, 1) == 0 { checkDiscovery(announce: true) }
            if ticks % max(config.runningEveryTicks, 1) == 0 { checkRunning(announce: true) }
        }
    }

    /// Identity, names and fingerprints of the discovered profiles, order-independent.
    static func signature(of profiles: [DiscoveredProfile]) -> String {
        profiles.map { "\($0.id.rawValue)|\($0.nativeName)|\($0.fingerprint)" }.sorted().joined(separator: "\n")
    }
}
