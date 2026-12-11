import Foundation
import Observation

/// Unsent composer text, per chat, on this device. Cleared only once the server has taken the
/// message. Never holds a secret: key fields write nowhere but their request.
@MainActor
public final class AssistantDraftStore {
    private let defaults: UserDefaults
    private static let prefix = "assistant.draft."

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func draft(for chatId: UUID) -> String {
        defaults.string(forKey: Self.prefix + chatId.uuidString) ?? ""
    }

    public func setDraft(_ text: String, for chatId: UUID) {
        if text.isEmpty {
            defaults.removeObject(forKey: Self.prefix + chatId.uuidString)
        } else {
            defaults.set(text, forKey: Self.prefix + chatId.uuidString)
        }
    }
}

/// A file picked for the next message. `attachmentId` is nil while it uploads.
public struct AssistantComposerAttachment: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let filename: String
    public let sizeBytes: Int
    public internal(set) var attachmentId: UUID?
}

/// One open chat: its transcript, the composer, and every button its items carry.
///
/// What the transcript shows comes from the server only: items arrive whole from a page or a live
/// event and are merged by version (`AssistantTranscript`); nothing here writes an item of its
/// own. A message the server refuses is not in the transcript and stays in the composer.
@Observable
@MainActor
public final class AssistantChatStore {
    public enum LoadState: Equatable {
        case loading
        case loaded
        case failed(String)
    }

    /// Lines a new, empty chat offers to tap; tapping one sends it.
    public static let starterLines = [
        "What needs my answer?", "Find a mail", "What is on this week?", "Add an event", "Tidy my inbox",
    ]
    public static let maxMessageLength = 20000
    /// Files one message may carry.
    public static let maxAttachments = 10

    public let chatId: UUID
    public private(set) var detail: ChatDetail?
    public private(set) var summary: ChatSummary?
    public private(set) var transcript = AssistantTranscript()
    public private(set) var secrets: [ChatSecret] = []
    public private(set) var loadState: LoadState = .loading
    public private(set) var isLoadingOlder = false
    public private(set) var isSending = false
    /// Why the last message, stop or compaction was refused; the composer keeps its text.
    public private(set) var composerError: String?
    /// Items with a request in flight, whose buttons are disabled meanwhile.
    public private(set) var busyItems: Set<UUID> = []
    /// Why the last button press on an item failed, shown on that item.
    public private(set) var itemErrors: [UUID: String] = [:]
    /// The chat was deleted, here or on another device.
    public private(set) var isDeleted = false
    /// Bumped whenever the person's own action should bring the newest item into view.
    public private(set) var jumpToEndRequests = 0

    /// Items the person unfolded: an activity line's steps, a summary, a rule's details; and
    /// folded receipt lines, by their first row's id.
    public private(set) var unfolded: Set<UUID> = []
    /// Files picked for the next message, in the order picked. Sent with it, kept if it is refused.
    public private(set) var attachments: [AssistantComposerAttachment] = []
    /// The person's "Show technical details" setting, which adds a details button to the items a
    /// model step produced.
    public var showsTechnicalDetails = false

    /// The rows of a selectable confirmation the person has unticked; all are ticked until then.
    private var untickedRows: [UUID: Set<UUID>] = [:]
    /// The sender picked on a send preview, where it differs from the one proposed.
    public private(set) var chosenSender: [UUID: SendIdentity] = [:]

    public var draft: String {
        didSet {
            guard draft != oldValue else { return }
            drafts.setDraft(draft.isEmpty ? (sendingText ?? "") : draft, for: chatId)
            if composerError != nil { composerError = nil }
        }
    }

    private let apiClient: MVApiClient
    private let drafts: AssistantDraftStore
    private let timeZone: @Sendable () -> String
    /// The id of the message being sent, reused for a retry of the same text so the server
    /// answers a repeat with the message it already took.
    @ObservationIgnored private var pendingClientId: (text: String, attachments: [UUID], id: String)?
    /// The composer's text while it is on its way: out of the field, still saved on the device.
    @ObservationIgnored private var sendingText: String?
    @ObservationIgnored private var catchUpTask: Task<Void, Never>?
    @ObservationIgnored private var liveSubscriptionToken: MVSubscriptionToken?

    public init(
        chatId: UUID, apiClient: MVApiClient, drafts: AssistantDraftStore,
        timeZone: @escaping @Sendable () -> String = { TimeZone.current.identifier }
    ) {
        self.chatId = chatId
        self.apiClient = apiClient
        self.drafts = drafts
        self.timeZone = timeZone
        self.draft = drafts.draft(for: chatId)
    }

    // MARK: - Derived

    public var items: [AssistantItem] { transcript.items }
    public var hasOlder: Bool { transcript.hasOlder }
    public var title: String { summary?.title ?? detail?.title ?? "Chat" }
    public var isRunning: Bool { summary?.status == .running }
    public var isSetupChat: Bool {
        [.setupMail, .setupDav, .fixAccount].contains(summary?.starterKind ?? detail?.starterKind ?? .blank)
    }

    /// The item waiting for an answer; a message sent now declines it.
    public var waitingItem: AssistantItem? { transcript.waitingItem }

    /// What the chat was opened on, shown above the composer until the first message carries it.
    public var originChip: AssistantChip? {
        items.isEmpty ? detail?.origin : nil
    }

    public var showsStarterLines: Bool {
        loadState == .loaded && items.isEmpty && !transcript.hasOlder && detail?.starterKind == .blank
    }

    public var canSend: Bool {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return !text.isEmpty && draft.count <= Self.maxMessageLength && !isSending && !isRunning && !isDeleted
            && !isUploading
    }

    /// A picked file is still on its way to the server; the message waits for it.
    public var isUploading: Bool { attachments.contains { $0.attachmentId == nil } }

    /// The line over the composer while something waits or the assistant works.
    public var composerNotice: String? {
        if waitingItem != nil { return "Sending this declines the waiting change." }
        return nil
    }

    public var contextLine: String? {
        guard let detail else { return nil }
        return AssistantPresentation.contextLine(tokens: detail.contextTokens, compactAt: detail.compactAtTokens)
    }

    // MARK: - Loading

    public func load() async {
        async let detail = apiClient.getChat(id: chatId)
        async let page = apiClient.listChatItems(chatId: chatId)
        do {
            let (detail, page) = try await (detail, page)
            apply(detail: detail)
            transcript.replace(with: page)
            loadState = .loaded
        } catch {
            if error.mvIsCancellation { return }
            if (error as? MVError)?.statusCode == 404 {
                isDeleted = true
                return
            }
            if loadState != .loaded { loadState = .failed(error.mvUserMessage) }
        }
    }

    /// The page before the oldest item held, when the reader nears the top.
    public func loadOlder() async {
        guard transcript.hasOlder, !isLoadingOlder, let oldest = transcript.oldestSeq else { return }
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        guard let page = try? await apiClient.listChatItems(chatId: chatId, beforeSeq: oldest) else { return }
        transcript.prepend(older: page)
    }

    /// Everything added or changed since the last page, after a gap in the live stream.
    public func catchUp() {
        guard loadState == .loaded, catchUpTask == nil else { return }
        catchUpTask = Task { [weak self] in
            await self?.runCatchUp()
            self?.catchUpTask = nil
        }
    }

    func runCatchUp() async {
        for _ in 0..<10 {
            guard let page = try? await apiClient.listChatItems(chatId: chatId, sinceVersion: transcript.syncedVersion)
            else { return }
            transcript.apply(catchUp: page)
            guard page.hasMore else { break }
        }
        if let detail = try? await apiClient.getChat(id: chatId) { apply(detail: detail) }
    }

    private func apply(detail: ChatDetail) {
        self.detail = detail
        apply(summary: detail.summary)
        secrets = detail.secrets
    }

    private func apply(summary: ChatSummary) {
        guard summary.id == chatId else { return }
        if let current = self.summary, current.updatedAt > summary.updatedAt { return }
        self.summary = summary
    }

    // MARK: - Talking

    /// Sends the composer's text. The field empties at once, while the text stays saved on the
    /// device until the server has taken it; a refused message goes back into the field.
    public func send() async {
        await send(text: draft, fromComposer: true)
    }

    /// One of the starter lines of an empty chat.
    public func send(starterLine: String) async {
        await send(text: starterLine, fromComposer: false)
    }

    private func send(text: String, fromComposer: Bool) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= Self.maxMessageLength, !isSending, !isDeleted else { return }
        guard !isUploading else { return }
        isSending = true
        composerError = nil
        defer { isSending = false }
        let attachmentIds = attachments.compactMap(\.attachmentId)
        let clientId =
            pendingClientId.flatMap { $0.text == trimmed && $0.attachments == attachmentIds ? $0.id : nil }
            ?? UUID().uuidString
        pendingClientId = (trimmed, attachmentIds, clientId)
        if fromComposer {
            sendingText = text
            draft = ""
        }
        do {
            let accepted = try await apiClient.postChatMessage(
                chatId: chatId,
                MessageCreateRequest(
                    text: trimmed, attachmentIds: attachmentIds, timezone: timeZone(), clientId: clientId))
            pendingClientId = nil
            transcript.apply(accepted.item)
            apply(summary: accepted.chat)
            attachments.removeAll { $0.attachmentId.map(attachmentIds.contains) ?? false }
            if fromComposer {
                sendingText = nil
                drafts.setDraft(draft, for: chatId)
            }
            jumpToEndRequests += 1
        } catch {
            if fromComposer { putBack(text) }
            if error.mvIsCancellation { return }
            composerError = AssistantErrorText.message(for: error)
            if (error as? MVError)?.statusCode == 409 { catchUp() }
        }
    }

    /// A message that did not go returns to the field, ahead of anything typed since.
    private func putBack(_ text: String) {
        sendingText = nil
        draft = draft.isEmpty ? text : text + "\n" + draft
    }

    // MARK: - Attachments

    /// Uploads a picked file for the next message. A file the server would refuse (`limits`, from
    /// `AssistantState`) is refused here with the same reason, and nothing is sent.
    public func attach(filename: String, contentType: String, data: Data, limits: AssistantState?) async {
        guard !isDeleted else { return }
        let name = filename.isEmpty ? "file" : filename
        if attachments.count >= Self.maxAttachments {
            composerError = "At most \(Self.maxAttachments) files can go with one message."
            return
        }
        if let limits {
            if !limits.attachmentContentTypes.isEmpty, !limits.attachmentContentTypes.contains(contentType) {
                composerError = "\(name) cannot be attached: only images and PDFs can."
                return
            }
            if data.count > limits.maxAttachmentBytes {
                let megabytes = max(1, Int((Double(limits.maxAttachmentBytes) / 1_000_000).rounded()))
                composerError = "\(name) is too large to attach (at most \(megabytes) MB)."
                return
            }
        }
        let local = AssistantComposerAttachment(id: UUID(), filename: name, sizeBytes: data.count, attachmentId: nil)
        attachments.append(local)
        do {
            let info = try await apiClient.uploadChatAttachment(
                chatId: chatId, data: data, filename: name, contentType: contentType)
            guard let index = attachments.firstIndex(where: { $0.id == local.id }) else { return }
            guard let attachmentId = info.id else {
                attachments.remove(at: index)
                composerError = "\(name) could not be attached."
                return
            }
            attachments[index].attachmentId = attachmentId
        } catch {
            attachments.removeAll { $0.id == local.id }
            if !error.mvIsCancellation { composerError = "\(name) could not be attached: \(error.mvUserMessage)" }
        }
    }

    /// A picked file could not be read on the device.
    public func pickFailed(_ error: Error) {
        composerError = "The file could not be read: \(error.mvUserMessage)"
    }

    /// Takes a picked file off the next message.
    public func removeAttachment(_ id: UUID) {
        attachments.removeAll { $0.id == id }
    }

    public func stop() async {
        do {
            apply(summary: try await apiClient.stopChat(id: chatId))
        } catch {
            composerError = AssistantErrorText.message(for: error)
        }
    }

    /// "Summarise earlier messages": the transcript keeps everything and gains a divider.
    public func compact() async {
        do {
            apply(summary: try await apiClient.compactChat(id: chatId))
        } catch {
            composerError = AssistantErrorText.message(for: error)
        }
    }

    public func rename(to title: String) async {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            apply(summary: try await apiClient.renameChat(id: chatId, title: String(trimmed.prefix(200))))
        } catch {
            composerError = error.mvUserMessage
        }
    }

    public func delete() async -> Bool {
        do {
            try await apiClient.deleteChat(id: chatId)
            drafts.setDraft("", for: chatId)
            isDeleted = true
            return true
        } catch {
            composerError = error.mvUserMessage
            return false
        }
    }

    public func toggleUnfolded(_ itemId: UUID) {
        if unfolded.contains(itemId) { unfolded.remove(itemId) } else { unfolded.insert(itemId) }
    }

    /// What of an item's own state on this device changes how it is drawn; a row is measured again
    /// when this changes.
    public func renderKey(of item: AssistantItem) -> Int {
        var hasher = Hasher()
        hasher.combine(item.version)
        hasher.combine(unfolded.contains(item.id))
        hasher.combine(busyItems.contains(item.id))
        hasher.combine(itemErrors[item.id])
        hasher.combine(untickedRows[item.id])
        hasher.combine(chosenSender[item.id])
        hasher.combine(showsTechnicalDetails && AssistantPresentation.offersTechnicalDetails(item))
        if case .receipt(let receipt) = item.content {
            hasher.combine(receipt.rows.filter { unfolded.contains($0.id) }.map(\.id))
        }
        return hasher.finalize()
    }

    // MARK: - Answering items

    public func isTicked(_ rowId: UUID, in itemId: UUID) -> Bool {
        !(untickedRows[itemId]?.contains(rowId) ?? false)
    }

    public func toggleTick(_ rowId: UUID, in itemId: UUID) {
        var unticked = untickedRows[itemId] ?? []
        if unticked.contains(rowId) { unticked.remove(rowId) } else { unticked.insert(rowId) }
        untickedRows[itemId] = unticked
    }

    /// The rows of a confirmation that are ticked.
    public func tickedRows(of item: AssistantItem) -> Set<UUID> {
        guard case .confirmation(let confirmation) = item.content else { return [] }
        return Set(confirmation.rows.map(\.id)).subtracting(untickedRows[item.id] ?? [])
    }

    public func chooseSender(_ identity: SendIdentity, for itemId: UUID) {
        chosenSender[itemId] = identity
    }

    public func sender(of item: AssistantItem) -> SendIdentity? {
        guard case .sendPreview(let preview) = item.content else { return nil }
        return chosenSender[item.id] ?? preview.fromIdentity
    }

    public func isEnabled(_ action: AssistantItemAction, on item: AssistantItem) -> Bool {
        guard !busyItems.contains(item.id) else { return false }
        return AssistantPresentation.isEnabled(action, ticked: tickedRows(of: item))
    }

    /// Presses a button of a waiting item. Returns the item as the server now has it, or `nil`
    /// when the press did not go through. A press another device beat is not an error: the item
    /// is read again and shows that answer.
    @discardableResult
    public func answer(_ item: AssistantItem, with action: AssistantItemAction) async -> AssistantItem? {
        guard !busyItems.contains(item.id) else { return nil }
        busyItems.insert(item.id)
        itemErrors[item.id] = nil
        defer { busyItems.remove(item.id) }
        var rowIds: [UUID]?
        if action.id == "approve_selected", case .confirmation(let confirmation) = item.content {
            let ticked = tickedRows(of: item)
            rowIds = confirmation.rows.map(\.id).filter(ticked.contains)
        }
        var sender: UUID?
        if action.id == "send", let chosen = chosenSender[item.id] { sender = chosen.identityId }
        do {
            let updated = try await apiClient.answerChatItem(
                chatId: chatId, itemId: item.id,
                ItemAnswerRequest(decision: action.id, rowIds: rowIds, fromIdentityId: sender))
            transcript.apply(updated)
            return updated
        } catch {
            if error.mvIsCancellation { return nil }
            if (error as? MVError)?.statusCode == 409 {
                catchUp()
            } else {
                itemErrors[item.id] = error.mvUserMessage
            }
            return nil
        }
    }

    /// The calls, model and tokens behind an item, for its technical details.
    public func details(of item: AssistantItem) async throws -> ItemDetails {
        try await apiClient.getChatItemDetails(chatId: chatId, itemId: item.id)
    }

    /// The bytes of a file attached to a message of this chat.
    public func attachmentData(_ attachment: AssistantAttachmentInfo) async throws -> Data {
        guard let id = attachment.id else { throw MVError.http(statusCode: 404, reason: "Not Found") }
        return try await apiClient.getChatAttachment(chatId: chatId, attachmentId: id).data
    }

    /// Takes back receipt rows; every row that can be when `rowIds` is nil. The server answers a
    /// row it could not take back by leaving it as it was; for a send whose window closed
    /// meanwhile, that means the mail has gone, and the item says so.
    public func undo(_ item: AssistantItem, rowIds: [UUID]?) async {
        guard !busyItems.contains(item.id) else { return }
        busyItems.insert(item.id)
        itemErrors[item.id] = nil
        defer { busyItems.remove(item.id) }
        do {
            let updated = try await apiClient.undoChatReceipt(chatId: chatId, itemId: item.id, rowIds: rowIds)
            transcript.apply(updated)
            guard case .receipt(let before) = item.content, case .receipt(let after) = updated.content else { return }
            let windowed = Set(
                before.rows.filter { $0.undoUntil != nil && (rowIds?.contains($0.id) ?? $0.canUndo) }.map(\.id))
            if after.rows.contains(where: { windowed.contains($0.id) && $0.status != .undone }) {
                itemErrors[item.id] = "Already sent. It can no longer be taken back."
            }
        } catch {
            if !error.mvIsCancellation { itemErrors[item.id] = error.mvUserMessage }
        }
    }

    // MARK: - Secrets

    /// Stores a value typed into a key field. The value goes into the request and nowhere else;
    /// the caller clears its field once this returns.
    public func saveSecret(name: String, value: String, for itemId: UUID? = nil) async -> Bool {
        guard AssistantSetupForm.isValidSecretName(name), !value.isEmpty,
            value.count <= AssistantSetupForm.maxSecretValueLength
        else { return false }
        if let itemId {
            busyItems.insert(itemId)
            itemErrors[itemId] = nil
        }
        defer { if let itemId { busyItems.remove(itemId) } }
        do {
            let secret = try await apiClient.setChatSecret(chatId: chatId, name: name, value: value)
            secrets.removeAll { $0.name == secret.name }
            secrets.append(secret)
            return true
        } catch {
            let message = AssistantErrorText.secretMessage(for: error)
            if let itemId { itemErrors[itemId] = message } else { composerError = message }
            return false
        }
    }

    public func removeSecret(name: String) async {
        do {
            try await apiClient.removeChatSecret(chatId: chatId, name: name)
            secrets.removeAll { $0.name == name }
        } catch {
            composerError = error.mvUserMessage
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

extension AssistantChatStore: LiveEventSubscriber {
    public func apply(_ invalidations: [MVLiveInvalidation]) {
        var behind = false
        for invalidation in invalidations {
            switch invalidation {
            case .assistantItem(let chatId, let item) where chatId == self.chatId:
                transcript.apply(item)
            case .assistantChat(let chat) where chat.id == chatId:
                apply(summary: chat)
                behind = behind || transcript.isBehind(chatVersion: chat.version)
            case .assistantSecrets(let chatId, let secrets) where chatId == self.chatId:
                self.secrets = secrets
            case .assistantChatDeleted(let chatId) where chatId == self.chatId:
                isDeleted = true
            case .assistantStale(let chatId) where chatId == nil || chatId == self.chatId:
                behind = true
            case .resync:
                behind = true
            default:
                break
            }
        }
        if behind { catchUp() }
    }

    /// A reconnect may not have replayed everything; what changed meanwhile is read.
    public func setConnected(_ connected: Bool) {
        if connected { catchUp() }
    }
}

/// What a refused request means to the person. The composer keeps its text in every case.
public enum AssistantErrorText {
    public static func message(for error: Error) -> String {
        guard let error = error as? MVError else { return error.mvUserMessage }
        if case .detail(let detail, let status) = error {
            switch (status, detail) {
            case (409, "run_active"): return "The assistant is still working. Stop it first, or wait."
            case (429, _): return "This month's allowance is used up. Your message is kept."
            case (503, "no_encryption_key"):
                return "This server cannot add accounts through the assistant. Set the account up by hand."
            case (503, _): return "The assistant cannot answer right now. Your message is kept."
            case (403, "assistant_disabled"): return "The assistant is switched off for your account."
            default: break
            }
        }
        if error.statusCode == 503 { return "The assistant cannot answer right now. Your message is kept." }
        return error.mvUserMessage
    }

    /// A refused secret. Never repeats what the server said about the value: only that it was
    /// not stored, and why in general terms.
    public static func secretMessage(for error: Error) -> String {
        switch (error as? MVError)?.statusCode {
        case 503?: return "The server cannot store secrets: it has no encryption key."
        case 422?: return "The server refused this secret. Check its name and length."
        case 404?: return "This chat no longer exists."
        default:
            if let error = error as? MVError, case .transport = error {
                return "Not saved: the server cannot be reached."
            }
            return "Not saved."
        }
    }
}
