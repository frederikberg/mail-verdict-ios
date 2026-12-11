import Foundation
import Observation

/// The notes the assistant keeps about the person, in two plain texts they read and change: what
/// they wrote themselves (`body`) and what the assistant wrote down on its own (`assistantBody`).
///
/// What is typed in either stays on this device until it is saved or discarded, across leaving the
/// screen and relaunching. If that part changes on the server meanwhile, the typing is kept and
/// `changedMeanwhile` says so; saving then keeps the person's version. Saving sends each part
/// only when it was edited, so a line the assistant adds meanwhile survives an edit of the
/// person's own part, and an edit made on another device survives an edit of the assistant's.
@Observable
@MainActor
public final class AssistantNotesStore {
    public enum LoadState: Equatable {
        case loading
        case loaded
        case failed(String)
    }

    /// One of the two texts.
    public enum Part: CaseIterable, Sendable {
        case person
        case assistant
    }

    public private(set) var notes: AssistantNotes?
    public private(set) var loadState: LoadState = .loading
    public private(set) var isSaving = false
    public private(set) var saveError: String?
    /// Unsaved typing per part; absent where the field shows the part as stored.
    public private(set) var drafts: [Part: String] = [:]

    private let apiClient: MVApiClient
    private let defaults: UserDefaults
    private let owner: String
    /// Each part as stored when its typing started; absent while not known.
    private var bases: [Part: String] = [:]
    @ObservationIgnored private var liveSubscriptionToken: MVSubscriptionToken?

    /// `owner` keeps one person's unsaved typing apart from another's on a shared device.
    public init(apiClient: MVApiClient, owner: String, defaults: UserDefaults = .standard) {
        self.apiClient = apiClient
        self.defaults = defaults
        self.owner = owner
        for part in Part.allCases {
            if let saved = defaults.string(forKey: Self.draftKey(part, owner: owner)) { drafts[part] = saved }
        }
    }

    private static func draftKey(_ part: Part, owner: String) -> String {
        switch part {
        case .person: return "assistant.notesDraft." + owner
        case .assistant: return "assistant.notesAssistantDraft." + owner
        }
    }

    private func stored(_ part: Part) -> String? {
        guard let notes else { return nil }
        return part == .person ? notes.body : notes.assistantBody
    }

    /// What a part's field shows.
    public func text(_ part: Part) -> String { drafts[part] ?? stored(part) ?? "" }

    public func isDirty(_ part: Part) -> Bool {
        guard let draft = drafts[part] else { return false }
        return draft != (stored(part) ?? "")
    }

    public var isDirty: Bool { Part.allCases.contains(where: isDirty) }

    public func isTooLong(_ part: Part) -> Bool { text(part).count > AssistantNotesUpdate.maxLength }

    public var canSave: Bool {
        isDirty && !Part.allCases.contains(where: isTooLong) && !isSaving && notes != nil
    }

    /// The part changed on the server after its typing started.
    public func changedMeanwhile(_ part: Part) -> Bool {
        guard drafts[part] != nil, let current = stored(part), let base = bases[part] else { return false }
        return current != base
    }

    public func load() async {
        do {
            let value = try await apiClient.getAssistantNotes()
            notes = value
            for part in Part.allCases where drafts[part] == nil || bases[part] == nil {
                bases[part] = stored(part)
            }
            loadState = .loaded
        } catch {
            if error.mvIsCancellation { return }
            if notes == nil { loadState = .failed(error.mvUserMessage) }
        }
    }

    /// A part's field changed.
    public func setText(_ value: String, for part: Part) {
        guard value != text(part) else { return }
        if drafts[part] == nil { bases[part] = stored(part) }
        drafts[part] = value
        saveError = nil
        defaults.set(value, forKey: Self.draftKey(part, owner: owner))
    }

    /// Both parts go back to the notes as stored, the assistant's newest version included.
    public func discard() {
        for part in Part.allCases { forget(part) }
        saveError = nil
    }

    private func forget(_ part: Part) {
        drafts[part] = nil
        bases[part] = stored(part)
        defaults.removeObject(forKey: Self.draftKey(part, owner: owner))
    }

    public func save() async {
        guard canSave else { return }
        let sent = drafts
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        do {
            self.notes = try await apiClient.putAssistantNotes(
                AssistantNotesUpdate(body: sent[.person], assistantBody: sent[.assistant]))
            // Typing that went on while the request was out stays a draft.
            for part in Part.allCases where sent[part] != nil && drafts[part] == sent[part] { forget(part) }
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
