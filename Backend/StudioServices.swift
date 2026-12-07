import Foundation

/// The backend's single entry point. The app's composition root (`App/`) builds one of these and hands
/// `profiles` and `prompts` to the UI; nothing else sees the concrete stores (doc 04).
///
/// - `live()` uses the real Claude Profiles layout and Studio's own store.
/// - `make(paths:)` takes every location explicitly, so tests and integration checks can run on a
///   temporary directory and never touch real folders.
///
/// Errors: construction throws only `StudioError`. If another Claude Studio process holds the store lock,
/// construction still succeeds with read-only stores: every snapshot carries `.storeReadOnly` and every
/// write throws `.storageUnavailable`.
///
/// Lifetime: the store lock is held while this value (or either store) is alive and released when the last
/// reference goes away. There is no explicit shutdown call; dropping the references is enough.
struct StudioServices: Sendable {
    let profiles: any ProfileStore
    let prompts: any PromptStore
    let skills: any SkillStore
    /// `false` when another process holds the store lock.
    let isWritable: Bool
    /// Keeps the store lock alive for as long as the services are.
    private let storage: StudioStorage

    private init(profiles: any ProfileStore, prompts: any PromptStore, skills: any SkillStore, storage: StudioStorage) {
        self.profiles = profiles
        self.prompts = prompts
        self.skills = skills
        self.isWritable = storage.isWritable
        self.storage = storage
    }

    /// `home` exists so tests can point `live` at a temporary home; the app always uses the default.
    static func live(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> StudioServices {
        let paths = StudioPaths.standard(home: home)
        return try make(
            paths: paths,
            discovery: ProfileDiscoveryService(paths: paths, includeLegacyClaudeProfiles: false))
    }

    static func make(
        paths: StudioPaths,
        clock: any StudioClock = SystemClock(),
        discovery: (any ProfileDiscovering)? = nil,
        detector: (any RunningProfileDetecting)? = nil,
        monitorConfig: ChangeMonitorConfig = .standard
    ) throws -> StudioServices {
        do {
            let storage = try StudioStorage(paths: paths, clock: clock)
            let profileService = ProfileManagementService(
                storage: storage,
                discovery: discovery ?? ProfileDiscoveryService(paths: paths),
                detector: detector ?? RunningProfileDetector(),
                clock: clock,
                monitorConfig: monitorConfig)
            let promptService = PromptManagementService(storage: storage, profiles: profileService, clock: clock)
            let skillService = SkillManagementService(storage: storage, clock: clock)
            return StudioServices(profiles: profileService, prompts: promptService, skills: skillService, storage: storage)
        } catch {
            throw StudioError.from(error)
        }
    }
}
