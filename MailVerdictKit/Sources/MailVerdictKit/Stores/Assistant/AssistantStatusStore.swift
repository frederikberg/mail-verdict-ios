import Foundation
import Observation

/// The person's own assistant settings, the user keys of the `assistant` settings category.
public struct AssistantUserSettings: Decodable, Sendable, Equatable {
    public enum CodingKeys: String, CodingKey, CaseIterable {
        case askBeforeChanges = "ask_before_changes", showTechnicalDetails = "show_technical_details"
    }

    /// Every change waits for a yes, not only the kinds that always do.
    public var askBeforeChanges: Bool
    public var showTechnicalDetails: Bool

    public init(askBeforeChanges: Bool = false, showTechnicalDetails: Bool = false) {
        self.askBeforeChanges = askBeforeChanges
        self.showTechnicalDetails = showTechnicalDetails
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        askBeforeChanges = try container.decodeIfPresent(Bool.self, forKey: .askBeforeChanges) ?? false
        showTechnicalDetails = try container.decodeIfPresent(Bool.self, forKey: .showTechnicalDetails) ?? false
    }
}

/// Whether the assistant can answer, how many chats wait for the person, and their own assistant
/// settings ("Ask before changes" among them). One instance for the app: the Assistant entry in
/// Mailboxes, the reader's entries and every chat read it, so the switch is the same value
/// everywhere and moves on every screen at once when another device changes it.
@Observable
@MainActor
public final class AssistantStatusStore {
    public private(set) var state: AssistantState?
    public private(set) var settings = AssistantUserSettings()
    /// Whether `settings` came from the server; until then the switch shows nothing.
    public private(set) var hasSettings = false
    public private(set) var settingsError: String?
    /// Why the person's own key was not stored or not removed; cleared by the next attempt.
    public private(set) var ownKeyError: String?
    public private(set) var isChangingOwnKey = false

    private let apiClient: MVApiClient
    private var liveSubscriptionToken: MVSubscriptionToken?
    private var settingsWrite = 0

    public init(apiClient: MVApiClient) {
        self.apiClient = apiClient
    }

    /// Unknown until the first answer, and false then only when the server says so: the entry is
    /// offered while it loads, and a chat that cannot be answered says why.
    public var isAvailable: Bool { state?.available ?? true }

    public var waitingChats: Int { state?.waitingChats ?? 0 }

    /// It answers nothing before the person's mail may go to its provider.
    public var waitsForAgreement: Bool { state?.available == true && state?.providerNoticePending == true }

    /// Whether adding or fixing an account goes through the assistant; the form otherwise.
    public var canSetUpAccounts: Bool { state?.available == true && !waitsForAgreement }

    /// Why accounts are added with the form, or `nil`.
    public var formOnlyText: String? {
        waitsForAgreement
            ? "The assistant is off until your mail may go to its AI provider, so you add the account by hand."
            : unavailableText
    }

    /// Why the assistant cannot answer, in words, or `nil` when it can.
    public var unavailableText: String? {
        guard let state, !state.available else { return nil }
        switch state.unavailableReason {
        case .disabledForUser?: return "The assistant is switched off for your account."
        case .noProviderKey?, .providerUnsupported?:
            return "The assistant is not set up on this server yet."
        default: return "The assistant cannot answer right now."
        }
    }

    public func load() async {
        async let state: Void = loadState()
        async let settings: Void = loadSettings()
        _ = await (state, settings)
    }

    /// Whether a new chat may open straight away, skipping the chat list, which is where the question
    /// about the AI provider is asked. Reads the state when it has not arrived yet (a shortcut on a
    /// cold launch).
    public func opensChatsDirectly() async -> Bool {
        if state == nil { await loadState() }
        return state != nil && !waitsForAgreement
    }

    public func loadState() async {
        if let value = try? await apiClient.getAssistantState() { state = value }
    }

    /// Stores the person's own key once the server has checked it with Anthropic. `true` when it
    /// is stored; otherwise `ownKeyError` says why, and nothing changed.
    public func saveOwnKey(_ key: String) async -> Bool {
        await changeOwnKey { try await self.apiClient.putAssistantKey(AssistantKeyUpdate(key: key)) }
    }

    /// Deletes the key from the server; chats go back to the server's key and the allowance.
    public func removeOwnKey() async -> Bool {
        await changeOwnKey { try await self.apiClient.deleteAssistantKey() }
    }

    public func clearOwnKeyError() { ownKeyError = nil }

    private func changeOwnKey(_ call: () async throws -> AssistantKeyStatus) async -> Bool {
        guard !isChangingOwnKey else { return false }
        isChangingOwnKey = true
        ownKeyError = nil
        defer { isChangingOwnKey = false }
        do {
            _ = try await call()
        } catch {
            ownKeyError = AssistantPresentation.ownKeyRefusal(error)
            return false
        }
        // The key moves the allowance and availability too, so the whole state is read again.
        await loadState()
        return true
    }

    public func loadSettings() async {
        guard let data = try? await apiClient.getSettings(category: .assistant),
            let value = try? JSONDecoder.mvDefault.decode(AssistantUserSettings.self, from: data)
        else { return }
        settings = value
        hasSettings = true
    }

    /// Flips "Ask before changes" for this person on every device. Shown at once; put back if the
    /// server refuses.
    public func setAskBeforeChanges(_ value: Bool) async {
        await write(\.askBeforeChanges, key: AssistantUserSettings.CodingKeys.askBeforeChanges.rawValue, value: value)
    }

    /// Shows the calls, the model and the tokens behind items, on every device.
    public func setShowTechnicalDetails(_ value: Bool) async {
        await write(
            \.showTechnicalDetails, key: AssistantUserSettings.CodingKeys.showTechnicalDetails.rawValue, value: value)
    }

    private func write(_ keyPath: WritableKeyPath<AssistantUserSettings, Bool>, key: String, value: Bool) async {
        let previous = settings[keyPath: keyPath]
        settings[keyPath: keyPath] = value
        settingsError = nil
        settingsWrite += 1
        let token = settingsWrite
        do {
            let body = try JSONSerialization.data(withJSONObject: ["data": [key: value]])
            _ = try await apiClient.updateSettings(category: .assistant, data: body)
        } catch {
            guard token == settingsWrite else { return }
            settings[keyPath: keyPath] = previous
            settingsError = error.mvUserMessage
        }
    }

    // MARK: - Live updates

    public func subscribeToLive(_ hub: LiveEventHub) {
        guard liveSubscriptionToken == nil else { return }
        liveSubscriptionToken = hub.subscribe(self)
    }
}

extension AssistantStatusStore: LiveEventSubscriber {
    /// A chat starting or stopping to wait changes the count; a settings change may be the switch
    /// flipped on another device.
    public func apply(_ invalidations: [MVLiveInvalidation]) {
        var state = false
        var settings = false
        for invalidation in invalidations {
            switch invalidation {
            case .resync:
                state = true
                settings = true
            case .assistantChat, .assistantChatDeleted, .assistantStale, .aiProvidersChanged:
                state = true
            case .settingsChanged(let category):
                // The admin may have chosen another provider.
                let assistant = category == nil || category == "assistant"
                settings = settings || assistant
                state = state || assistant
            default:
                break
            }
        }
        if state { Task { await self.loadState() } }
        if settings { Task { await self.loadSettings() } }
    }
}
