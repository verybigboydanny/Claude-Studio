import Foundation

/// Fan-out of `StoreChange` events to any number of subscribers.
///
/// Each `stream()` call gets its own `AsyncStream`. `onActive` runs when the first subscriber
/// appears and `onIdle` when the last one goes away, so expensive monitoring (directory watchers,
/// polling) only runs while somebody is listening. Events are a "something changed, reload" hint:
/// a slow subscriber keeps only the newest events.
final class ChangeBroadcaster: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<StoreChange>.Continuation] = [:]
    private var onActive: (@Sendable () -> Void)?
    private var onIdle: (@Sendable () -> Void)?

    init() {}

    /// Set once, right after construction (breaks the cycle between a broadcaster and its monitor).
    func setLifecycle(onActive: @escaping @Sendable () -> Void, onIdle: @escaping @Sendable () -> Void) {
        lock.withLock {
            self.onActive = onActive
            self.onIdle = onIdle
        }
    }

    var subscriberCount: Int { lock.withLock { continuations.count } }

    func stream() -> AsyncStream<StoreChange> {
        AsyncStream(bufferingPolicy: .bufferingNewest(32)) { continuation in
            let id = UUID()
            let (becameActive, handler) = lock.withLock { () -> (Bool, (@Sendable () -> Void)?) in
                continuations[id] = continuation
                return (continuations.count == 1, onActive)
            }
            continuation.onTermination = { [weak self] _ in self?.remove(id) }
            if becameActive { handler?() }
        }
    }

    func send(_ change: StoreChange) {
        let targets = lock.withLock { Array(continuations.values) }
        for continuation in targets { continuation.yield(change) }
    }

    private func remove(_ id: UUID) {
        let (becameIdle, handler) = lock.withLock { () -> (Bool, (@Sendable () -> Void)?) in
            guard continuations.removeValue(forKey: id) != nil else { return (false, nil) }
            return (continuations.isEmpty, onIdle)
        }
        if becameIdle { handler?() }
    }
}
