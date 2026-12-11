import Foundation
import Observation

/// The notes the assistant keeps about the person, as one plain text they read and change.
///
/// What is typed stays on this device until it is saved or discarded, across leaving the screen
/// and relaunching. If the assistant writes to the notes meanwhile, the typing is kept and
/// `changedMeanwhile` says so; saving then keeps the person's version.
@Observable
@MainActor
public final class AssistantNotesStore {
    public enum LoadState: Equatable {
        case loading
        case loaded
        case failed(String)
    }

    public private(set) var notes: AssistantNotes?
    public private(set) var loadState: LoadState = .loading
    public private(set) var isSaving = false
    public private(set) var saveError: String?
    /// Unsaved typing; nil when the field shows the notes as stored.
    public private(set) var draft: String?

    private let apiClient: MVApiClient
    private let defaults: UserDefaults
    private let draftKey: String
    /// The notes' `updatedAt` the typing started from: `nil` while not known, `.some(nil)` for
    /// notes never written.
    private var base: Date??
    @ObservationIgnored private var liveSubscriptionToken: MVSubscriptionToken?

    /// `owner` keeps one person's unsaved typing apart from another's on a shared device.
    public init(apiClient: MVApiClient, owner: String, defaults: UserDefaults = .standard) {
        self.apiClient = apiClient
        self.defaults = defaults
        self.draftKey = "assistant.notesDraft." + owner
        self.draft = defaults.string(forKey: draftKey)
    }

    /// What the field shows.
    public var text: String { draft ?? notes?.body ?? "" }

    public var isDirty: Bool { draft != nil && draft != (notes?.body ?? "") }

    public var isTooLong: Bool { text.count > AssistantNotesUpdate.maxLength }

    public var canSave: Bool { isDirty && !isTooLong && !isSaving && notes != nil }

    /// The assistant wrote to the notes after the typing started.
    public var changedMeanwhile: Bool {
        guard draft != nil, let notes, let base else { return false }
        return notes.updatedAt != base
    }

    public func load() async {
        do {
            let value = try await apiClient.getAssistantNotes()
            notes = value
            if draft == nil || base == nil { base = .some(value.updatedAt) }
            loadState = .loaded
        } catch {
            if error.mvIsCancellation { return }
            if notes == nil { loadState = .failed(error.mvUserMessage) }
        }
    }

    /// The field changed.
    public func setText(_ value: String) {
        guard value != text else { return }
        if draft == nil { base = .some(notes?.updatedAt) }
        draft = value
        saveError = nil
        defaults.set(value, forKey: draftKey)
    }

    /// Goes back to the notes as stored, the assistant's newest version included.
    public func discard() {
        draft = nil
        base = .some(notes?.updatedAt)
        saveError = nil
        defaults.removeObject(forKey: draftKey)
    }

    public func save() async {
        guard canSave, let value = draft else { return }
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        do {
            notes = try await apiClient.putAssistantNotes(value)
            // Typing that went on while the request was out stays a draft.
            if draft == value {
                draft = nil
                defaults.removeObject(forKey: draftKey)
            }
            base = .some(notes?.updatedAt)
        } catch {
            if !error.mvIsCancellation { saveError = error.mvUserMessage }
        }
    }

    // MARK: - Live updates

    public func subscribeToLive(_ hub: LiveEventHub) {
        guard liveSubscriptionToken == nil else { return }
        liveSubscriptionToken = hub.subscribe(self)
    }

    public func unsubscribeFromLive(_ hub: LiveEventHub) {
        guard let token = liveSubscriptionToken else { return }
        hub.unsubscribe(token)
        liveSubscriptionToken = nil
    }
}

extension AssistantNotesStore: LiveEventSubscriber {
    public func apply(_ invalidations: [MVLiveInvalidation]) {
        guard invalidations.contains(where: { $0 == .assistantNotes || $0 == .resync }) else { return }
        Task { await self.load() }
    }

    public func setConnected(_ connected: Bool) {
        if connected { Task { await self.load() } }
    }
}
