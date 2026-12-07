#if DEBUG
import Foundation
import Synchronization

/// TEMPORARY, for previews and tests only. It is never wired into the shipping app: the real store is
/// built by the backend's `StudioServices.live()` in the composition root (agreed with the Backend
/// Engineer). Lives outside `Core/` and `Backend/` by design (Docs/Contracts/04 section 6).
///
/// It enforces the same rules as the real store so the UI is exercised against realistic answers:
/// case-insensitive uniqueness among display names, a rename to the native name clears the alias,
/// reordering must name exactly the current profiles. Failures, latency and external changes can be
/// injected.
final class MockProfileStore: ProfileStore, Sendable {
    struct Calls: Equatable, Sendable {
        var profiles = 0
        var rename = 0
        var setOrder = 0
    }

    private struct State: Sendable {
        var profiles: [Profile]
        var warnings: [StoreWarning]
        var profilesError: StudioError?
        var renameError: StudioError?
        var setOrderError: StudioError?
        var latency: Duration = .zero
        var calls = Calls()
        var lastSubmittedOrder: [ProfileID]?
        var continuations: [AsyncStream<StoreChange>.Continuation] = []
    }

    private let state: Mutex<State>
    let renameBehavior: ProfileRenameBehavior = .studioAlias

    init(profiles: [Profile] = ProfileFixtures.profiles, warnings: [StoreWarning] = []) {
        state = Mutex(State(profiles: profiles, warnings: warnings))
    }

    // MARK: ProfileStore

    func profiles() async throws -> ProfileSnapshot {
        let (latency, error) = state.withLock { s -> (Duration, StudioError?) in
            s.calls.profiles += 1
            return (s.latency, s.profilesError)
        }
        if latency > .zero { try await Task.sleep(for: latency) }
        if let error { throw error }
        return state.withLock { ProfileSnapshot(profiles: $0.profiles, warnings: $0.warnings) }
    }

    func renameProfile(_ id: ProfileID, to newName: String?) async throws -> Profile {
        let (latency, error) = state.withLock { s -> (Duration, StudioError?) in
            s.calls.rename += 1
            return (s.latency, s.renameError)
        }
        if latency > .zero { try await Task.sleep(for: latency) }
        if let error { throw error }

        return try state.withLock { s in
            guard let index = s.profiles.firstIndex(where: { $0.id == id }) else { throw StudioError.notFound }
            var profile = s.profiles[index]
            if let raw = newName {
                let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if name.isEmpty { throw StudioError.invalidName(reason: .empty) }
                if name.count > StudioLimits.profileNameMax {
                    throw StudioError.invalidName(reason: .tooLong(max: StudioLimits.profileNameMax))
                }
                if name.caseInsensitiveCompare(profile.nativeName) == .orderedSame {
                    profile.displayName = profile.nativeName
                    profile.isAliased = false
                } else {
                    let taken = s.profiles.contains {
                        $0.id != id && $0.displayName.caseInsensitiveCompare(name) == .orderedSame
                    }
                    if taken { throw StudioError.nameConflict }
                    profile.displayName = name
                    profile.isAliased = true
                }
            } else {
                profile.displayName = profile.nativeName
                profile.isAliased = false
            }
            s.profiles[index] = profile
            return profile
        }
    }

    func setProfileOrder(_ ids: [ProfileID]) async throws {
        let (latency, error) = state.withLock { s -> (Duration, StudioError?) in
            s.calls.setOrder += 1
            return (s.latency, s.setOrderError)
        }
        if latency > .zero { try await Task.sleep(for: latency) }
        if let error { throw error }

        try state.withLock { s in
            guard ids.count == s.profiles.count, Set(ids) == Set(s.profiles.map(\.id)) else {
                throw StudioError.orderMismatch
            }
            let byID = Dictionary(uniqueKeysWithValues: s.profiles.map { ($0.id, $0) })
            s.profiles = ids.compactMap { byID[$0] }
            s.lastSubmittedOrder = ids
        }
    }

    func openProfile(_ id: ProfileID) async throws {
        state.withLock { s in
            guard let index = s.profiles.firstIndex(where: { $0.id == id }) else { return }
            s.profiles[index].details.isRunning = true
            s.profiles[index].details.resources = ProfileResourceUsage(cpuPercent: 12.4, memoryBytes: 420 * 1024 * 1024, processCount: 4)
        }
    }

    func openProfiles(_ ids: [ProfileID]) async throws {
        let wanted = Set(ids)
        state.withLock { s in
            for index in s.profiles.indices where wanted.contains(s.profiles[index].id) {
                s.profiles[index].details.isRunning = true
                s.profiles[index].details.resources = ProfileResourceUsage(cpuPercent: 10.2, memoryBytes: 380 * 1024 * 1024, processCount: 4)
            }
        }
    }

    func openAllProfiles() async throws {
        state.withLock { s in
            for index in s.profiles.indices {
                s.profiles[index].details.isRunning = true
                s.profiles[index].details.resources = ProfileResourceUsage(cpuPercent: 8.5, memoryBytes: 350 * 1024 * 1024, processCount: 3)
            }
        }
    }

    func quitProfile(_ id: ProfileID) async throws {
        state.withLock { s in
            guard let index = s.profiles.firstIndex(where: { $0.id == id }) else { return }
            s.profiles[index].details.isRunning = false
            s.profiles[index].details.resources = nil
        }
    }

    func quitProfiles(_ ids: [ProfileID]) async throws {
        let wanted = Set(ids)
        state.withLock { s in
            for index in s.profiles.indices where wanted.contains(s.profiles[index].id) {
                s.profiles[index].details.isRunning = false
                s.profiles[index].details.resources = nil
            }
        }
    }

    func quitAllProfiles() async throws {
        state.withLock { s in
            for index in s.profiles.indices {
                s.profiles[index].details.isRunning = false
                s.profiles[index].details.resources = nil
            }
        }
    }

    func setProfileIcon(_ id: ProfileID, iconName: String?) async throws -> Profile {
        try state.withLock { s in
            guard let index = s.profiles.firstIndex(where: { $0.id == id }) else { throw StudioError.notFound }
            s.profiles[index].details.iconName = iconName
            return s.profiles[index]
        }
    }

    func createProfile(name: String, iconName: String?) async throws -> Profile {
        let slug = name.lowercased().filter { ("a"..."z").contains($0) || ("0"..."9").contains($0) }
        let id = ProfileID(rawValue: slug.isEmpty ? "newprofile" : slug)
        let profile = Profile(
            id: id,
            kind: .managed,
            displayName: name,
            nativeName: name,
            isAliased: false,
            details: ProfileDetails(isRunning: false, iconName: iconName))
        state.withLock { $0.profiles.append(profile) }
        return profile
    }

    func importableProfiles() async throws -> [ImportableProfile] {
        []
    }

    func importProfile(from sourceDirectory: URL, name: String?) async throws -> Profile {
        try await createProfile(name: name ?? sourceDirectory.lastPathComponent, iconName: "tray.and.arrow.down")
    }

    func changes() -> AsyncStream<StoreChange> {
        let (stream, continuation) = AsyncStream.makeStream(of: StoreChange.self)
        state.withLock { $0.continuations.append(continuation) }
        return stream
    }

    // MARK: Test and preview controls

    var calls: Calls { state.withLock { $0.calls } }
    var lastSubmittedOrder: [ProfileID]? { state.withLock { $0.lastSubmittedOrder } }
    var currentProfiles: [Profile] { state.withLock { $0.profiles } }

    func setLatency(_ latency: Duration) { state.withLock { $0.latency = latency } }
    func setWarnings(_ warnings: [StoreWarning]) { state.withLock { $0.warnings = warnings } }
    func replaceProfiles(_ profiles: [Profile]) { state.withLock { $0.profiles = profiles } }

    func failProfiles(with error: StudioError?) { state.withLock { $0.profilesError = error } }
    func failRename(with error: StudioError?) { state.withLock { $0.renameError = error } }
    func failSetOrder(with error: StudioError?) { state.withLock { $0.setOrderError = error } }

    /// Simulates a change made outside this process (a profile added in Claude Profiles, say).
    func emit(_ change: StoreChange) {
        let continuations = state.withLock { $0.continuations }
        for continuation in continuations { continuation.yield(change) }
    }
}
#endif
