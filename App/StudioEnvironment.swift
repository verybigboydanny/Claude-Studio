import Foundation
import Observation

/// Composition root for Claude Studio. Builds `StudioServices.live()` and hands its `ProfileStore`
/// and `PromptStore` to `ProfilesModel` and `PromptsModel`.
///
/// This is the only folder allowed to name `Backend/` types (`StudioServices`).
/// Source: Docs/Contracts/04-ui-backend-communication.md and Docs/Contracts/10-integration-plan.md.
@MainActor
@Observable
final class StudioEnvironment {
    enum State {
        case idle
        case ready(profiles: ProfilesModel, prompts: PromptsModel, skills: SkillsModel)
        case failed(StudioError)
    }

    private(set) var state: State = .idle
    @ObservationIgnored private var services: StudioServices?

    func startIfNeeded() {
        guard case .idle = state else { return }
        load()
    }

    func retry() {
        load()
    }

    private func load() {
        do {
            let live = try StudioServices.live()
            self.services = live
            self.state = .ready(
                profiles: ProfilesModel(store: live.profiles),
                prompts: PromptsModel(store: live.prompts),
                skills: SkillsModel(store: live.skills))
        } catch {
            self.services = nil
            self.state = .failed(StudioError(wrapping: error))
        }
    }
}
