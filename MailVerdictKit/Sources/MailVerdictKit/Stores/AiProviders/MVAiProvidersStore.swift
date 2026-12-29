import Foundation
import Observation

/// Whether the person's mail may go to the AI providers this server uses. One instance per connection:
/// the question above the mail, the assistant, the search and the switches in Security all read it.
@Observable
@MainActor
public final class MVAiProvidersStore {
    /// `nil` until the server has said.
    public private(set) var providers: [AiProvider]?
    public private(set) var isAnswering = false
    /// Why the last answer was not taken.
    public private(set) var problem: String?

    private let api: MVApiClient
    private let onAnswered: @MainActor () async -> Void
    @ObservationIgnored private var subscription: MVSubscriptionToken?

    /// `onAnswered` runs after every answer, for what depends on it.
    public init(api: MVApiClient, onAnswered: @escaping @MainActor () async -> Void = {}) {
        self.api = api
        self.onAnswered = onAnswered
    }

    public func subscribeToLive(_ hub: LiveEventHub) {
        guard subscription == nil else { return }
        subscription = hub.subscribe(self)
    }

    public func load() async {
        if let answer = try? await api.listAiProviders() { providers = answer }
    }

    /// The addresses the person has not answered for yet: all of them are one question.
    public var open: [AiProvider] { providers?.filter { $0.agreed == nil } ?? [] }

    /// The addresses behind one feature that were refused.
    public func refused(for purpose: String) -> [AiProvider] {
        providers?.filter { $0.agreed == false && $0.purposes.contains(purpose) } ?? []
    }

    /// Whether a feature waits for the person's yes, or was refused it.
    public func isOff(_ purpose: String) -> Bool {
        providers?.contains { $0.purposes.contains(purpose) && $0.agreed != true } ?? false
    }

    public func answer(_ asked: [AiProvider], agreed: Bool) async {
        guard !isAnswering, !asked.isEmpty else { return }
        isAnswering = true
        problem = nil
        defer { isAnswering = false }
        do {
            providers = try await api.answerAiProviders(
                Dictionary(asked.map { ($0.address, agreed) }, uniquingKeysWith: { first, _ in first }))
        } catch {
            problem = "Your answer could not be saved. Please try again."
            // The provider may have changed under the question: then the new one is asked.
            await load()
        }
        await onAnswered()
    }

    #if DEBUG
        /// A fixture run's list, without a server.
        public func show(_ providers: [AiProvider]) { self.providers = providers }
    #endif
}

extension MVAiProvidersStore: LiveEventSubscriber {
    public func apply(_ invalidations: [MVLiveInvalidation]) {
        let concerns = invalidations.contains {
            switch $0 {
            // Whoever runs the server chose another provider, or the person answered elsewhere.
            case .aiProvidersChanged, .settingsChanged, .resync: return true
            default: return false
            }
        }
        if concerns { Task { await self.load() } }
    }
}
