import Foundation
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#endif

/// Collects events from a stream so tests can wait for them without racing.
final class EventCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [StoreChange] = []
    private var task: Task<Void, Never>?

    init(_ stream: AsyncStream<StoreChange>) {
        task = Task { [self] in
            for await event in stream { lock.withLock { events.append(event) } }
        }
    }

    var all: [StoreChange] { lock.withLock { events } }

    func waitFor(_ change: StoreChange, timeout: TimeInterval = 3) async -> Bool {
        await wait(timeout: timeout) { $0.contains(change) }
    }

    func wait(timeout: TimeInterval = 3, until predicate: @Sendable ([StoreChange]) -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if predicate(all) { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return predicate(all)
    }

    func cancel() { task?.cancel() }
}

func waitUntil(timeout: TimeInterval = 3, _ condition: @Sendable () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

let fastMonitor = ChangeMonitorConfig(tick: .milliseconds(20), runningEveryTicks: 1, discoveryEveryTicks: 2)

private struct FailingDiscovery: ProfileDiscovering {
    func discover() throws -> DiscoveryResult { throw StudioError.storageUnavailable(underlying: "boom") }
}

@Suite("ChangeBroadcaster")
struct ChangeBroadcasterTests {
    @Test func everySubscriberGetsEveryEventInOrder() async throws {
        let broadcaster = ChangeBroadcaster()
        let first = EventCollector(broadcaster.stream())
        let second = EventCollector(broadcaster.stream())

        broadcaster.send(.profilesChanged)
        broadcaster.send(.trashChanged)

        #expect(await first.wait { $0.count == 2 })
        #expect(await second.wait { $0.count == 2 })
        #expect(first.all == [.profilesChanged, .trashChanged])
        #expect(second.all == [.profilesChanged, .trashChanged])
        first.cancel(); second.cancel()
    }

    @Test func lifecycleRunsOncePerBusyPeriod() async throws {
        let broadcaster = ChangeBroadcaster()
        let counts = Counts()
        broadcaster.setLifecycle(onActive: { counts.active() }, onIdle: { counts.idle() })

        let first = EventCollector(broadcaster.stream())
        let second = EventCollector(broadcaster.stream())
        #expect(counts.values == (1, 0))
        #expect(broadcaster.subscriberCount == 2)

        first.cancel()
        #expect(await waitUntil { broadcaster.subscriberCount == 1 })
        #expect(counts.values == (1, 0))

        second.cancel()
        #expect(await waitUntil { broadcaster.subscriberCount == 0 })
        #expect(await waitUntil { counts.values == (1, 1) })

        let third = EventCollector(broadcaster.stream())
        #expect(counts.values == (2, 1))
        third.cancel()
    }

    @Test func aSlowSubscriberKeepsOnlyTheNewestEvents() async throws {
        let broadcaster = ChangeBroadcaster()
        let stream = broadcaster.stream()
        for index in 0..<200 { broadcaster.send(.promptsChanged(index.isMultiple(of: 2) ? nil : .global)) }
        broadcaster.send(.trashChanged)

        var received: [StoreChange] = []
        for await event in stream {
            received.append(event)
            if event == .trashChanged { break }
        }

        #expect(received.count <= 33)
        #expect(received.last == .trashChanged)
    }

    final class Counts: @unchecked Sendable {
        private let lock = NSLock()
        private var a = 0, i = 0
        func active() { lock.withLock { a += 1 } }
        func idle() { lock.withLock { i += 1 } }
        var values: (Int, Int) { lock.withLock { (a, i) } }
    }
}

@Suite("ProfileChangeMonitor")
struct ProfileChangeMonitorTests {
    private func make(discovery: any ProfileDiscovering, detector: any RunningProfileDetecting = FakeDetector([]),
                      directories: [URL] = [], config: ChangeMonitorConfig = fastMonitor) -> (ProfileChangeMonitor, ChangeBroadcaster) {
        let broadcaster = ChangeBroadcaster()
        let monitor = ProfileChangeMonitor(discovery: discovery, detector: detector, directories: directories,
                                           config: config, emit: { [weak broadcaster] in broadcaster?.send($0) })
        return (monitor, broadcaster)
    }

    @Test func reportsAddedAndRemovedProfilesButNotTheBaseline() async throws {
        let discovery = FakeDiscovery(DiscoveryResult(profiles: [discovered("a", "A")], warnings: []))
        let (monitor, broadcaster) = make(discovery: discovery)
        let events = EventCollector(broadcaster.stream())
        monitor.start(); defer { monitor.stop(); events.cancel() }
        #expect(await waitUntil { monitor.isReady })
        try await Task.sleep(for: .milliseconds(150))
        #expect(events.all.isEmpty)

        discovery.set([discovered("a", "A"), discovered("b", "B")])
        #expect(await events.waitFor(.profilesChanged))
    }

    @Test func reportsRenamedLaunchersAndChangedFingerprints() async throws {
        let discovery = FakeDiscovery(DiscoveryResult(profiles: [discovered("a", "Old")], warnings: []))
        let (monitor, broadcaster) = make(discovery: discovery)
        let events = EventCollector(broadcaster.stream())
        monitor.start(); defer { monitor.stop(); events.cancel() }
        #expect(await waitUntil { monitor.isReady })

        discovery.set([discovered("a", "New")])
        #expect(await events.waitFor(.profilesChanged))
        let count = events.all.count
        discovery.set([discovered("a", "New", fingerprint: "other")])
        #expect(await events.wait { $0.count > count })
    }

    @Test func reportsRunningStateChangesOnly() async throws {
        let discovery = FakeDiscovery(DiscoveryResult(profiles: [discovered("a", "A")], warnings: []))
        let detector = FakeDetector([])
        let (monitor, broadcaster) = make(discovery: discovery, detector: detector)
        let events = EventCollector(broadcaster.stream())
        monitor.start(); defer { monitor.stop(); events.cancel() }
        #expect(await waitUntil { monitor.isReady })
        try await Task.sleep(for: .milliseconds(150))
        #expect(events.all.isEmpty)

        detector.set([ProfileID(rawValue: "a")])
        #expect(await events.waitFor(.runningStateChanged))
        #expect(!events.all.contains(.profilesChanged))
        let count = events.all.count
        detector.set(nil)
        #expect(await events.wait { $0.count > count })
        let settled = events.all.count
        try await Task.sleep(for: .milliseconds(150))
        #expect(events.all.count == settled)
    }

    @Test func aFailingDiscoveryNeitherCrashesNorAnnounces() async throws {
        let (monitor, broadcaster) = make(discovery: FailingDiscovery())
        let events = EventCollector(broadcaster.stream())
        monitor.start(); defer { monitor.stop(); events.cancel() }
        #expect(await waitUntil { monitor.isReady })

        try await Task.sleep(for: .milliseconds(200))

        #expect(events.all.isEmpty)
        #expect(monitor.isRunning)
    }

    @Test func aDirectoryEventTriggersAReCheckWithoutWaitingForThePoll() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let fixture = ClaudeProfilesFixture(dir)
        try fixture.addProfile(slug: "alpha", displayName: "Alpha")
        // The poll would fire only after ~20 s, so only the directory watcher can explain a fast event.
        let slowPoll = ChangeMonitorConfig(tick: .milliseconds(20), runningEveryTicks: 100_000, discoveryEveryTicks: 1_000)
        let (monitor, broadcaster) = make(
            discovery: fixture.discovery(), directories: [fixture.paths.launchersDirectory, fixture.paths.instancesDirectory], config: slowPoll)
        let events = EventCollector(broadcaster.stream())
        monitor.start(); defer { monitor.stop(); events.cancel() }
        #expect(await waitUntil { monitor.isReady })

        try fixture.addProfile(slug: "beta", displayName: "Beta")

        #expect(await events.waitFor(.profilesChanged, timeout: 3))
    }

    @Test func startAndStopAreIdempotentAndRestartable() async throws {
        let discovery = FakeDiscovery(DiscoveryResult(profiles: [discovered("a", "A")], warnings: []))
        let (monitor, broadcaster) = make(discovery: discovery)

        monitor.stop()
        #expect(!monitor.isRunning)
        monitor.start(); monitor.start()
        #expect(monitor.isRunning)
        monitor.stop(); monitor.stop()
        #expect(!monitor.isRunning)
        #expect(!monitor.isReady)

        let events = EventCollector(broadcaster.stream())
        monitor.start(); defer { monitor.stop(); events.cancel() }
        #expect(await waitUntil { monitor.isReady })
        discovery.set([discovered("a", "A"), discovered("c", "C")])
        #expect(await events.waitFor(.profilesChanged))
    }
}

@Suite("Change events from the services")
struct ServiceChangeEventTests {
    private let alpha = PromptScope.profile(ProfileID(rawValue: "alpha"))

    // MARK: Profiles

    @Test func ownRenameAndReorderAreAnnounced() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let discovery = FakeDiscovery(DiscoveryResult(profiles: [discovered("a", "A"), discovered("b", "B")], warnings: []))
        let storage = try StudioStorage(paths: dir.studioPaths)
        let service = ProfileManagementService(storage: storage, discovery: discovery, detector: FakeDetector([]), monitorConfig: fastMonitor)
        let events = EventCollector(service.changes()); defer { events.cancel() }

        _ = try await service.renameProfile(ProfileID(rawValue: "a"), to: "Mine")
        #expect(await events.waitFor(.profilesChanged))
        let count = events.all.count
        try await service.setProfileOrder([ProfileID(rawValue: "b"), ProfileID(rawValue: "a")])
        #expect(await events.wait { $0.count > count })
    }

    @Test func aRejectedRenameAnnouncesNothing() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let discovery = FakeDiscovery(DiscoveryResult(profiles: [discovered("a", "A"), discovered("b", "B")], warnings: []))
        let storage = try StudioStorage(paths: dir.studioPaths)
        let service = ProfileManagementService(storage: storage, discovery: discovery, detector: FakeDetector([]), monitorConfig: fastMonitor)
        let events = EventCollector(service.changes()); defer { events.cancel() }
        #expect(await waitUntil { service.monitor.isReady })

        _ = await capturedError { _ = try await service.renameProfile(ProfileID(rawValue: "a"), to: "B") }
        try await Task.sleep(for: .milliseconds(150))

        #expect(events.all.isEmpty)
    }

    @Test func externalProfileChangesAreAnnouncedAndMonitoringIsIdleWithoutSubscribers() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let discovery = FakeDiscovery(DiscoveryResult(profiles: [discovered("a", "A")], warnings: []))
        let storage = try StudioStorage(paths: dir.studioPaths)
        let service = ProfileManagementService(storage: storage, discovery: discovery, detector: FakeDetector([]), monitorConfig: fastMonitor)
        #expect(!service.monitor.isRunning)

        let events = EventCollector(service.changes())
        #expect(service.monitor.isRunning)
        #expect(await waitUntil { service.monitor.isReady })
        discovery.set([])
        #expect(await events.waitFor(.profilesChanged))

        events.cancel()
        #expect(await waitUntil { !service.monitor.isRunning })
    }

    // MARK: Prompts

    private func promptService(_ dir: TempDir) throws -> (PromptManagementService, FakeProfileDirectory) {
        let directory = FakeProfileDirectory(existing: ["alpha"], names: ["alpha": "Work"])
        return (PromptManagementService(storage: try StudioStorage(paths: dir.studioPaths), profiles: directory), directory)
    }

    @Test func promptWritesAreAnnouncedWithTheirScope() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (service, _) = try promptService(dir)
        let events = EventCollector(service.changes()); defer { events.cancel() }

        let prompt = try await service.createPrompt(PromptDraft(title: "P", category: "C", body: "b"), in: alpha)
        #expect(await events.waitFor(.promptsChanged(alpha)))

        let updated = try await service.updatePrompt(prompt.id, with: PromptDraft(title: "P2", category: "C", body: "b"), expecting: prompt.revision)
        #expect(await events.wait { $0.filter { $0 == .promptsChanged(self.alpha) }.count == 2 })

        try await service.setPromptOrder([updated.id], in: alpha)
        #expect(await events.wait { $0.filter { $0 == .promptsChanged(self.alpha) }.count == 3 })

        _ = try await service.renameCategory("C", to: "D", in: alpha)
        #expect(await events.wait { $0.filter { $0 == .promptsChanged(self.alpha) }.count == 4 })
        #expect(await events.waitFor(.trashChanged))
    }

    @Test func movesDeletesRestoresAndPurgesAreAnnounced() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (service, _) = try promptService(dir)
        let prompt = try await service.createPrompt(PromptDraft(title: "P", body: "b"), in: .global)
        let events = EventCollector(service.changes()); defer { events.cancel() }

        let moved = try await service.movePrompt(prompt.id, to: alpha, expecting: prompt.revision)
        #expect(await events.waitFor(.promptsChanged(nil)))

        let trashed = try await service.deletePrompt(moved.id)
        #expect(await events.wait { $0.contains(.promptsChanged(self.alpha)) && $0.contains(.trashChanged) })

        let before = events.all.count
        try await service.purgePrompts([trashed.id])
        #expect(await events.wait { $0.count > before && $0.last == .trashChanged })

        let again = try await service.createPrompt(PromptDraft(title: "Q", body: "b"), in: .global)
        let gone = try await service.deletePrompt(again.id)
        let beforeRestore = events.all.count
        _ = try await service.restorePrompt(gone.id, to: nil)
        #expect(await events.wait { $0.count >= beforeRestore + 2 })
    }

    @Test func importsAreAnnounced() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (service, _) = try promptService(dir)
        let file = dir.path("in.json")
        try Data(#"{"format":"claude-studio.prompts","version":1,"prompts":[{"title":"A","body":"b"}]}"#.utf8).write(to: file)
        let events = EventCollector(service.changes()); defer { events.cancel() }

        _ = try await service.importPrompts(from: file, into: .global)

        #expect(await events.waitFor(.promptsChanged(.global)))
    }

    @Test func aFailedWriteAnnouncesNothing() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (service, _) = try promptService(dir)
        let events = EventCollector(service.changes()); defer { events.cancel() }

        _ = await capturedError { _ = try await service.createPrompt(PromptDraft(title: " ", body: "b"), in: .global) }
        _ = await capturedError { _ = try await service.deletePrompt(PromptID(rawValue: "nope")) }
        try await Task.sleep(for: .milliseconds(100))

        #expect(events.all.isEmpty)
    }

    @Test func profileChangesReachPromptSubscribersOnlyWhileTheyListen() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (service, directory) = try promptService(dir)
        #expect(directory.subscriberCount == 0)

        let events = EventCollector(service.changes())
        #expect(await waitUntil { directory.subscriberCount == 1 })
        directory.remove("alpha", missingSince: Date())
        #expect(await events.wait { $0.contains(.promptsChanged(nil)) && $0.contains(.trashChanged) })

        events.cancel()
        #expect(await waitUntil { directory.subscriberCount == 0 })
    }
}
