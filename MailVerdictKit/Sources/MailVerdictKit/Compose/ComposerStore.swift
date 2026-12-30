import Foundation
import Observation

/// Everything the composer reaches outside itself, as closures — the app wires them to
/// `MVApiClient`, a test to canned answers.
public struct ComposerDependencies: Sendable {
    public var listAccounts: @Sendable () async throws -> [AccountResponse]
    public var listIdentities: @Sendable () async throws -> [IdentityResponse]
    public var getMessage: @Sendable (UUID) async throws -> MessageDetail
    public var getQuote: @Sendable (_ id: UUID, _ keepInlineImages: Bool) async throws -> MessageQuoteResponse
    public var getAttachment:
        @Sendable (_ messageId: UUID, _ attachmentId: UUID) async throws -> (
            data: Data, contentType: String?, suggestedFilename: String?
        )
    public var createOutbox:
        @Sendable (OutboxCreateRequest, [MVOutboxAttachmentUpload]) async throws -> MVOutboxCreateResult
    /// The sending addresses as last read, for writing without a connection, and where a fresh reading
    /// of them is kept.
    public var savedAddresses: @Sendable () async -> ComposeAddressBook?
    public var saveAddresses: @Sendable (ComposeAddressBook) async -> Void
    public var recovery: ComposeRecoveryStore?
    /// Puts away the server's entries about a message that was since sent or saved again.
    public var acknowledgeUnsent: @Sendable (_ outboxId: UUID) async -> Void

    public init(
        listAccounts: @escaping @Sendable () async throws -> [AccountResponse],
        listIdentities: @escaping @Sendable () async throws -> [IdentityResponse],
        getMessage: @escaping @Sendable (UUID) async throws -> MessageDetail,
        getQuote: @escaping @Sendable (UUID, Bool) async throws -> MessageQuoteResponse,
        getAttachment:
            @escaping @Sendable (UUID, UUID) async throws -> (
                data: Data, contentType: String?, suggestedFilename: String?
            ),
        createOutbox:
            @escaping @Sendable (OutboxCreateRequest, [MVOutboxAttachmentUpload]) async throws ->
            MVOutboxCreateResult,
        savedAddresses: @escaping @Sendable () async -> ComposeAddressBook? = { nil },
        saveAddresses: @escaping @Sendable (ComposeAddressBook) async -> Void = { _ in },
        acknowledgeUnsent: @escaping @Sendable (UUID) async -> Void = { _ in },
        recovery: ComposeRecoveryStore?
    ) {
        self.listAccounts = listAccounts
        self.listIdentities = listIdentities
        self.getMessage = getMessage
        self.getQuote = getQuote
        self.getAttachment = getAttachment
        self.createOutbox = createOutbox
        self.savedAddresses = savedAddresses
        self.saveAddresses = saveAddresses
        self.acknowledgeUnsent = acknowledgeUnsent
        self.recovery = recovery
    }

    /// `offlineCache` stands in while the server cannot be reached: the message being answered, and the
    /// addresses to send from.
    public static func live(
        client: MVApiClient, offlineCache: MVOfflineCache?, recovery: ComposeRecoveryStore?
    ) -> ComposerDependencies {
        ComposerDependencies(
            listAccounts: { try await client.listAccounts() },
            listIdentities: { try await client.listIdentities() },
            getMessage: { id in
                do { return try await client.getMessage(id: id) } catch {
                    if error.mvIsServerUnreachable, let saved = await offlineCache?.message(id: id) { return saved }
                    throw error
                }
            },
            getQuote: { try await client.getMessageQuote(id: $0, keepInlineImages: $1) },
            getAttachment: { try await client.getAttachment(messageId: $0, attachmentId: $1) },
            createOutbox: { try await client.createOutbox($0, attachments: $1) },
            savedAddresses: { await offlineCache?.addressBook() },
            saveAddresses: { await offlineCache?.saveAddressBook($0) },
            acknowledgeUnsent: { await client.acknowledgeUnsent(outboxId: $0) },
            recovery: recovery)
    }
}

/// One composer's state, from the intent that opened it to the submit that closes it: new
/// message, reply, reply all, forward, reopened draft, `mailto:` link, or a cancelled send given
/// back. The body itself lives in the editor; the editor reports every change here as a
/// `ComposeDocument`, which is what the dirty check, recovery and submission read.
@Observable
@MainActor
public final class ComposerStore {

    public enum Phase: Equatable, Sendable {
        case loading, editing, sending
        case loadFailed(String)
    }

    public enum SubmitOutcome: Equatable, Sendable {
        case sent
        case draftSaved
        /// Held inside the undo window — the undo-send capsule reports it, not a toast.
        case pending(PendingSendResponse)
        case failed(String)
        /// An earlier version of this mail went out: ask, then `submit(_:sendAgain:)`.
        case confirmSecondMessage
        /// The recipients may have this mail already: ask, then `submit(_:sendAgain:)`.
        case confirmSendAgain
        /// Refused before anything was sent: no recipient, or an address that is not one.
        case blocked
        /// A second submit while one is in flight, or after one succeeded.
        case ignored
    }

    public let intent: ComposeIntent
    public private(set) var phase: Phase = .loading

    public private(set) var recipients: [ComposeRecipientField: [String]] = [:]
    /// Text typed into a recipient field and not yet a recipient.
    public private(set) var recipientText: [ComposeRecipientField: String] = [:]
    /// "Not a valid email address: …" for text a field could not turn into a recipient.
    public private(set) var recipientNotes: [ComposeRecipientField: String] = [:]
    public var subject = ""
    public var showsCcBcc = false
    public private(set) var fromOptions: [ComposeFromAddress] = []
    public var selectedFromKey: String?
    public private(set) var accounts: [AccountResponse] = []
    public private(set) var attachments: [ComposeAttachment] = []
    public private(set) var inlineImages: [String: ComposeInlineImage] = [:]
    public private(set) var quote: ComposeQuote?
    public private(set) var document: ComposeDocument = .empty
    /// Bumped whenever the store replaces the body wholesale (load, restore) — the editor reloads
    /// its text when this changes, and never otherwise.
    public private(set) var documentRevision = 0
    public private(set) var submitError: String?
    public private(set) var sendHint: String?
    /// Files a reopened composer should have carried and could not get back.
    public private(set) var unrestoredAttachments: [String] = []
    /// An unsent mail begun from the same original (another reply to this message), offered until it is
    /// taken up or waved away. Waving it away leaves it where it is.
    public private(set) var recoverable: UnsentMail?
    /// The original's quote could not be read without a connection; it is added when the mail is sent.
    public private(set) var owedQuote: ComposeOwedQuote?

    public private(set) var quotedText = ""
    public private(set) var inReplyTo: String?
    public private(set) var references: [String]?
    public private(set) var replacesMessageId: UUID?
    /// The server's message this one was taken from, where it gave up on it.
    public private(set) var unsentSource: ComposeUnsentSource?
    /// An earlier version of this mail went out without what is here now.
    public private(set) var earlierSent = false
    public static let earlierSentNote =
        "An earlier version of this message went out without your latest changes. Sending this one "
        + "sends a second message."
    /// The acknowledging after the last send, for a test to wait on.
    @ObservationIgnored private(set) var acknowledging: Task<Void, Never>?

    private var baseline = Snapshot()
    /// Set by a restore: restored content can match this composer's own starting fields exactly
    /// and still exist nowhere durable.
    private var holdsUnsavedRestore = false
    private var submitting = false
    private var completed = false
    /// Which of the mails kept on the phone this composer writes.
    private var keptId: UUID
    private var hasKept = false
    private var lastKept: Snapshot?
    private var origin: ComposeOrigin
    private var names: [String: String] = [:]
    private var fromRule = FromRule.any(preferring: [])
    /// The addresses to send from are the last known ones, or none: read again before anything is sent.
    private var owesAddresses = false
    // One for the mail's lifetime: the server answers a repeat with the message the first one created.
    private var sendIdempotencyKey = UUID()
    // One per content: a repeated save of the same text is one draft, and a save of a changed text never
    // comes back as the draft from before the change.
    private var draftIdempotencyKey = UUID()
    private var lastDraft: Snapshot?
    private let dependencies: ComposerDependencies
    private let undoRestoration: UndoSendRestoration?
    private let preferredAccountId: UUID?

    private struct Snapshot: Equatable {
        var recipients: [ComposeRecipientField: [String]] = [:]
        var subject = ""
        var document = ComposeDocument.empty
        var attachmentIds: [UUID] = []
        var quote: ComposeQuote?
        var recipientText: [ComposeRecipientField: String] = [:]
        var owedQuote: ComposeOwedQuote?
    }

    /// Which addresses a mail may be sent from, and which one of them unless the person picks.
    private enum FromRule {
        case any(preferring: [UUID?])
        case account(UUID, addressedTo: [String?])
    }

    /// `preferredAccountId` is the account a fresh message defaults to when its intent names
    /// none — the list the person was reading.
    public init(
        intent: ComposeIntent, dependencies: ComposerDependencies, undoRestoration: UndoSendRestoration? = nil,
        preferredAccountId: UUID? = nil
    ) {
        self.intent = intent
        self.dependencies = dependencies
        self.undoRestoration = undoRestoration
        self.preferredAccountId = preferredAccountId
        keptId = intent.id
        switch intent.kind {
        case .new, .mailto, .undoRestore, .unsent: origin = .new
        case .reply(let id), .replyAll(let id): origin = .reply(messageId: id)
        case .forward(let id): origin = .forward(messageId: id)
        case .draft(let id): origin = .draft(messageId: id)
        }
    }

    // MARK: - Derived

    public func recipients(_ field: ComposeRecipientField) -> [String] { recipients[field] ?? [] }

    public var selectedFrom: ComposeFromAddress? {
        fromOptions.first { $0.key == selectedFromKey } ?? fromOptions.first
    }

    public var accountId: UUID? { selectedFrom?.accountId }

    /// The From control only exists when there is a choice to make.
    public var showsFromPicker: Bool { fromOptions.count > 1 }

    public var title: String {
        if replacesMessageId != nil { return "Draft" }
        let trimmed = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "New Message" : trimmed
    }

    public var isDirty: Bool {
        guard !completed, phase == .editing || phase == .sending else { return false }
        return holdsUnsavedRestore || currentSnapshot() != baseline
    }

    public func accountName(for accountId: UUID) -> String? {
        accounts.first { $0.id == accountId }?.name
    }

    private func currentSnapshot() -> Snapshot {
        Snapshot(
            recipients: recipients.filter { !$0.value.isEmpty }, subject: subject, document: document,
            attachmentIds: attachments.map(\.id), quote: quote,
            recipientText: recipientText.compactMapValues {
                let typed = $0.trimmingCharacters(in: .whitespacesAndNewlines)
                return typed.isEmpty ? nil : typed
            }, owedQuote: owedQuote)
    }

    // MARK: - Loading

    public func load() async {
        phase = .loading
        // The composer's own text first: this is the mail being opened again, or the same sheet coming
        // back after another screen stood in front of it.
        if let kept = dependencies.recovery?.read(id: keptId) {
            adopt(kept)
            await loadAddresses()
            documentRevision += 1
            phase = .editing
            return
        }
        do {
            if case .unsent = intent.kind { throw ComposerError.notKept }
            // An undone send is held by nobody else any more: it is kept before anything is waited for,
            // so a composer closed while it still loads loses nothing.
            if case .undoRestore = intent.kind {
                try applyRestoration()
                keepRestored()
            }
            let read = try await readAddresses()
            accounts = read.accounts
            try await apply(intent.kind, identities: read.identities)
            resolveFrom(read)
            showsCcBcc = !recipients(.cc).isEmpty || !recipients(.bcc).isEmpty
            baseline = currentSnapshot()
            offerKept()
            documentRevision += 1
            phase = .editing
            saveRecoverySnapshot()
        } catch {
            phase = .loadFailed(error.mvUserMessage)
        }
    }

    /// The server's list, or the last known one while it cannot be reached. With neither the mail can
    /// still be written: what it is sent from is settled when it is sent.
    private func readAddresses() async throws -> ComposeAddressBook {
        do {
            let fresh = try await freshAddresses()
            owesAddresses = false
            return fresh
        } catch let error where error.mvIsServerUnreachable {
            owesAddresses = true
            let saved = await dependencies.savedAddresses()
            return saved ?? ComposeAddressBook(accounts: [], identities: [])
        }
    }

    private func freshAddresses() async throws -> ComposeAddressBook {
        async let accountsResult = dependencies.listAccounts()
        async let identitiesResult = dependencies.listIdentities()
        let (accounts, identities) = try await (accountsResult, identitiesResult)
        let book = ComposeAddressBook(accounts: accounts, identities: identities)
        await dependencies.saveAddresses(book)
        return book
    }

    /// For a mail that is open already: failing to read them never closes it.
    private func loadAddresses() async {
        guard let book = try? await readAddresses() else {
            owesAddresses = true
            return
        }
        if !book.accounts.isEmpty { resolveFrom(book) }
    }

    /// Fills the From menu by `fromRule`, keeping the address already chosen while it still exists.
    private func resolveFrom(_ book: ComposeAddressBook) {
        accounts = book.accounts
        let every = ComposeIdentityRules.pickableAddresses(accounts: book.accounts, identities: book.identities)
        let chosen = selectedFromKey
        switch fromRule {
        case .any(let preferred):
            fromOptions = every
            selectedFromKey =
                ComposeIdentityRules.resolve(in: every, preferring: preferred + [book.accounts.first?.id])?.key
        case .account(let accountId, let addressedTo):
            fromOptions = every.filter { $0.accountId == accountId }
            let identity = ComposeIdentityRules.matchIdentity(
                addressedTo, in: book.identities.filter { $0.accountId == accountId })
            selectedFromKey =
                identity.map(\.uuidString)
                ?? ComposeIdentityRules.defaultAddress(in: fromOptions, accountId: accountId)?.key
        }
        if let chosen, fromOptions.contains(where: { $0.key == chosen }) { selectedFromKey = chosen }
    }

    private func apply(_ kind: ComposeIntent.Kind, identities: [IdentityResponse]) async throws {
        switch kind {
        case .new(let accountId):
            fromRule = .any(preferring: [accountId, preferredAccountId])
        case .mailto(let link):
            fromRule = .any(preferring: [link.fromAccountId, preferredAccountId])
            recipients = [.to: link.to, .cc: link.cc, .bcc: link.bcc]
            subject = link.subject ?? ""
            if let body = link.bodyHtml { loadBody(body) }
        case .reply(let messageId):
            try await loadReply(messageId, mode: .reply, identities: identities)
        case .replyAll(let messageId):
            try await loadReply(messageId, mode: .replyAll, identities: identities)
        case .forward(let messageId):
            try await loadForward(messageId)
        case .draft(let messageId):
            let draft = try await loadDraft(messageId)
            await loadDraftInlineImages(of: draft)
        case .undoRestore:
            // In place since before the addresses were asked for (`load`).
            break
        case .unsent:
            throw ComposerError.notKept
        }
    }

    private func loadReply(_ messageId: UUID, mode: ComposeReplyMode, identities: [IdentityResponse]) async throws {
        let message = try await dependencies.getMessage(messageId)
        let accountIdentities = identities.filter { $0.accountId == message.accountId }
        let ownAddresses =
            accounts.filter { $0.id == message.accountId }.map(\.imapUser) + accountIdentities.map(\.address)
        let draft = ComposeReply.reply(to: message, ownAddresses: ownAddresses, mode: mode)
        do {
            quote = ComposeQuote(
                html: try await dependencies.getQuote(messageId, false).html, attribution: draft.attribution)
        } catch let error where error.mvIsServerUnreachable {
            owedQuote = ComposeOwedQuote(messageId: messageId, attribution: draft.attribution)
        }
        noteNames([message.fromAddr, message.replyTo] + addressed(by: message))
        recipients = [.to: draft.to, .cc: draft.cc]
        subject = draft.subject
        quotedText = draft.quotedText
        inReplyTo = draft.inReplyTo
        references = draft.references
        fromRule = .account(message.accountId, addressedTo: addressed(by: message))
    }

    private func addressed(by message: MessageDetail) -> [String] {
        (message.toAddrs?.addresses ?? []) + (message.ccAddrs?.addresses ?? [])
    }

    /// Whom an address belongs to, wherever a header says so.
    private func noteNames(_ headers: [String?]) {
        for case let header? in headers where header.contains("<") {
            let address = extractEmail(header).lowercased()
            let name = extractSenderName(header)
            if !address.isEmpty, !name.isEmpty { names[address] = name }
        }
    }

    /// The original's attachments come along; one that cannot be downloaded is named rather than
    /// silently missing.
    private func loadForward(_ messageId: UUID) async throws {
        async let messageResult = dependencies.getMessage(messageId)
        async let quoteResult = dependencies.getQuote(messageId, false)
        let (message, quoteResponse) = try await (messageResult, quoteResult)
        let forward = ComposeReply.forward(message)
        subject = forward.subject
        quote = ComposeQuote(html: quoteResponse.html, attribution: forward.attribution)
        quotedText = forward.quotedText

        var carried: [ComposeAttachment] = []
        var missing: [String] = []
        for attachment in message.attachments {
            let name = attachment.filename ?? "attachment"
            do {
                let download = try await dependencies.getAttachment(message.id, attachment.id)
                carried.append(
                    ComposeAttachment(
                        filename: name, contentType: attachment.contentType ?? download.contentType, data: download.data
                    ))
            } catch {
                missing.append(name)
            }
        }
        attachments = carried
        unrestoredAttachments = missing

        fromRule = .account(message.accountId, addressedTo: addressed(by: message))
    }

    /// A draft's body is read from the quote endpoint, not `body_html`: that copy is shaped for
    /// display, with `cid:` images rewritten to local URLs that mean nothing in a message sent
    /// again. Asked to keep inline images, the quote leaves the draft's own `cid:` references in
    /// place; each is matched to the attachment carrying that content id and downloaded, so
    /// sending the draft again uploads it as an inline image once more. Its own quote is split
    /// back out into the quote card.
    private func loadDraft(_ messageId: UUID) async throws -> MessageDetail {
        // Awaited one after the other: with `async let` this function aborts under the Linux
        // toolchain ("freed pointer was not the last allocation").
        let message = try await dependencies.getMessage(messageId)
        let quoteResponse = try await dependencies.getQuote(messageId, true)
        let split = ComposeQuoteSplitter.split(quoteResponse.html)
        loadBody(split.body)
        quote = split.quote
        quotedText =
            split.quote.map { ComposeReply.draftQuotedText(bodyText: message.bodyText, attribution: $0.attribution) }
            ?? ""
        recipients = [
            .to: message.toAddrs?.addresses ?? [], .cc: message.ccAddrs?.addresses ?? [],
            .bcc: message.bccAddrs?.addresses ?? [],
        ]
        subject = message.subject ?? ""
        inReplyTo = message.inReplyTo
        references = message.references
        replacesMessageId = message.id
        noteNames(addressed(by: message))
        fromRule = .account(message.accountId, addressedTo: [message.fromAddr])
        return message
    }

    /// The bytes behind every `cid:` image the draft's body still references. One that cannot be
    /// downloaded is named in `unrestoredAttachments`; the submission leaves out an image whose
    /// bytes are missing rather than sending a broken reference.
    private func loadDraftInlineImages(of message: MessageDetail) async {
        for contentId in document.referencedContentIds where inlineImages[contentId] == nil {
            guard let attachment = message.attachments.first(where: { $0.contentId == contentId }) else { continue }
            let name = attachment.filename ?? "image"
            do {
                let download = try await dependencies.getAttachment(message.id, attachment.id)
                inlineImages[contentId] = ComposeInlineImage(
                    contentId: contentId, filename: name, contentType: attachment.contentType ?? download.contentType,
                    data: download.data)
            } catch {
                unrestoredAttachments.append(name)
            }
        }
    }

    /// Everything the cancelled send staged comes back — pasted images into the body, other files
    /// as chips, threading headers and the draft it replaces. It counts as unsaved from the
    /// start: the staged row is gone, so this composer is the only copy left.
    private func applyRestoration() throws {
        guard let restoration = undoRestoration else { throw ComposerError.nothingToRestore }
        let row = restoration.row
        recipients = [.to: row.to, .cc: row.cc ?? [], .bcc: row.bcc ?? []]
        subject = row.subject ?? ""
        for image in restoration.inlineImages { inlineImages[image.contentId] = image }
        let split = ComposeQuoteSplitter.split(row.bodyHtml ?? "")
        loadBody(split.body)
        quote = split.quote
        quotedText = split.quote.map(ComposeReply.quotedPlainText(from:)) ?? ""
        attachments = restoration.attachments
        unrestoredAttachments = restoration.missing
        inReplyTo = row.inReplyTo
        references = row.references
        replacesMessageId = row.replacesMessageId
        if case .undoRestore(let pendingSendId) = intent.kind {
            unsentSource = dependencies.recovery?.source(ofPendingSend: pendingSendId)
            earlierSent = dependencies.recovery?.isSecondMessage(pendingId: pendingSendId) == true
        }
        if let replacing = row.replacesMessageId { origin = .draft(messageId: replacing) }
        fromRule = .account(row.accountId, addressedTo: [row.fromAddr])
        holdsUnsavedRestore = true
    }

    private func keepRestored() {
        guard (try? dependencies.recovery?.write(recoveryContent, id: keptId)) != nil else { return }
        hasKept = true
        lastKept = currentSnapshot()
    }

    private func loadBody(_ html: String) {
        let parsed = ComposeHTMLParser.parse(html)
        document = parsed.document
        for image in parsed.images { inlineImages[image.contentId] = image }
    }

    // MARK: - Editing

    public func editorDidChange(_ document: ComposeDocument) {
        self.document = document
    }

    /// A comma or semicolon — typed or pasted — commits what came before it.
    public func updateRecipientText(_ text: String, for field: ComposeRecipientField) {
        recipientText[field] = text
        if text.contains(",") || text.contains(";") { commitRecipientText(field) }
    }

    /// Turns the field's text into recipients; whatever is not an address stays in the field with
    /// a note saying so.
    public func commitRecipientText(_ field: ComposeRecipientField) {
        let text = recipientText[field] ?? ""
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            recipientText[field] = ""
            recipientNotes[field] = nil
            return
        }
        let result = ComposeRecipients.commit(text, into: recipients(field))
        recipients[field] = result.recipients
        recipientText[field] = result.invalid.joined(separator: ", ")
        recipientNotes[field] = ComposeRecipients.invalidNote(result.invalid)
        if field == .to, !result.recipients.isEmpty { sendHint = nil }
    }

    /// An autocomplete pick replaces whatever was typed to find it.
    public func addRecipient(_ address: String, name: String? = nil, to field: ComposeRecipientField) {
        if let name, !name.isEmpty { names[address.lowercased()] = name }
        let existing = recipients(field)
        if !existing.contains(where: { $0.caseInsensitiveCompare(address) == .orderedSame }) {
            recipients[field] = existing + [address]
        }
        recipientText[field] = ""
        recipientNotes[field] = nil
        if field == .to { sendHint = nil }
    }

    public func removeRecipient(_ address: String, from field: ComposeRecipientField) {
        recipients[field] = recipients(field).filter { $0 != address }
    }

    /// Moves a chip to another field, revealing Cc/Bcc when it lands there; an address already in
    /// the target field is just removed from the source.
    public func moveRecipient(_ address: String, from source: ComposeRecipientField, to target: ComposeRecipientField) {
        guard source != target, recipients(source).contains(address) else { return }
        removeRecipient(address, from: source)
        let existing = recipients(target)
        if !existing.contains(where: { $0.caseInsensitiveCompare(address) == .orderedSame }) {
            recipients[target] = existing + [address]
        }
        if target == .to { sendHint = nil } else { showsCcBcc = true }
    }

    /// Turns a chip back into text in its own field so it can be corrected; whatever was being
    /// typed there is committed first so it is not lost.
    public func editRecipient(_ address: String, in field: ComposeRecipientField) {
        guard recipients(field).contains(address) else { return }
        commitRecipientText(field)
        removeRecipient(address, from: field)
        recipientText[field] = address
        recipientNotes[field] = nil
    }

    public func addAttachments(_ new: [ComposeAttachment]) {
        attachments.append(contentsOf: new)
    }

    public func removeAttachment(id: UUID) {
        attachments.removeAll { $0.id == id }
    }

    /// Registers a pasted image; the editor inserts the returned reference.
    public func addInlineImage(data: Data, filename: String, contentType: String?) -> ComposeImageRef {
        let contentId = ComposeContentId.make()
        inlineImages[contentId] = ComposeInlineImage(
            contentId: contentId, filename: filename, contentType: contentType, data: data)
        return ComposeImageRef(contentId: contentId)
    }

    /// Images a pasted HTML fragment carried as `data:` URIs, already given content ids.
    public func registerInlineImages(_ images: [ComposeInlineImage]) {
        for image in images { inlineImages[image.contentId] = image }
    }

    public struct RemovedQuote: Sendable {
        fileprivate let quote: ComposeQuote?
        fileprivate let text: String
        fileprivate let owed: ComposeOwedQuote?
    }

    /// Hands back what `putBack` needs for Undo.
    @discardableResult
    public func removeQuote() -> RemovedQuote {
        let removed = RemovedQuote(quote: quote, text: quotedText, owed: owedQuote)
        quote = nil
        quotedText = ""
        owedQuote = nil
        return removed
    }

    public func putBack(_ removed: RemovedQuote) {
        quote = removed.quote
        quotedText = removed.text
        owedQuote = removed.owed
    }

    // MARK: - Submitting

    /// Send or Save Draft. The guard is synchronous — checked and set before the first suspension
    /// point — so a second tap reaching this before the first request returns does nothing.
    @discardableResult
    public func submit(_ kind: OutboxCreateRequest.Kind, sendAgain: Bool = false) async -> SubmitOutcome {
        guard !submitting, !completed, phase == .editing else { return .ignored }
        for field in ComposeRecipientField.allCases { commitRecipientText(field) }
        if kind == .send {
            guard recipientNotes.isEmpty else { return .blocked }
            guard !recipients(.to).isEmpty else {
                sendHint = "Add at least one recipient"
                return .blocked
            }
            if earlierSent, !sendAgain { return .confirmSecondMessage }
            if unsentSource?.mayHaveArrived == true, !sendAgain { return .confirmSendAgain }
        }
        submitting = true
        submitError = nil
        if kind == .send { phase = .sending }
        do {
            try await settleWhatIsOwed()
            guard let from = selectedFrom else {
                submitting = false
                phase = .editing
                submitError = "Add an account before composing a message."
                return .blocked
            }
            let content = currentSnapshot()
            if kind == .draft, let lastDraft, lastDraft != content { draftIdempotencyKey = UUID() }
            if kind == .draft { lastDraft = content }
            // On the phone before it leaves, its key with it: the answer may never come.
            saveRecoverySnapshot()
            let built = ComposeSubmission.build(
                ComposeSubmissionInput(
                    accountId: from.accountId, kind: kind, to: recipients(.to), cc: recipients(.cc),
                    bcc: recipients(.bcc), subject: subject, document: document, quote: quote, quotedText: quotedText,
                    inReplyTo: inReplyTo, references: references, identityId: from.identityId,
                    replacesMessageId: replacesMessageId, attachments: attachments, inlineImages: inlineImages,
                    idempotencyKey: kind == .send ? sendIdempotencyKey : draftIdempotencyKey))
            let result = try await post(built.request, uploads: built.uploads)
            switch result.refusal {
            case .givenUp(let row): return givenUp(row, kind: kind)
            case .takenBack: return takenBack(kind)
            case .changed(let wentOut): return changedSince(wentOut: wentOut, kind: kind)
            case nil: break
            }
            completed = true
            forgetKept()
            if earlierSent, case .pending(let row) = result {
                dependencies.recovery?.noteSecondMessage(pendingId: row.id)
            }
            if let unsentSource { noteSentAgain(unsentSource, result: result) }
            switch result {
            case .pending(let row): return .pending(row)
            case .sent: return kind == .send ? .sent : .draftSaved
            }
        } catch {
            if error.mvIsTakenBack { return takenBack(kind) }
            submitting = false
            phase = .editing
            var message = "\(kind == .send ? "Not sent" : "Not saved"): \(error.mvUserMessage)"
            if hasKept {
                if !message.hasSuffix(".") { message += "." }
                message += " Your text is kept."
            }
            submitError = message
            return .failed(message)
        }
    }

    private func noteSentAgain(_ source: ComposeUnsentSource, result: MVOutboxCreateResult) {
        var pendingId: UUID?
        if case .pending(let row) = result { pendingId = row.id }
        dependencies.recovery?.noteSentAgain(source, pendingId: pendingId)
        let acknowledge = dependencies.acknowledgeUnsent
        acknowledging = Task { await acknowledge(source.outboxId) }
    }

    /// The server answers a draft that was sent since with a 404; the message then goes out without
    /// replacing it.
    private func post(_ request: OutboxCreateRequest, uploads: [MVOutboxAttachmentUpload]) async throws
        -> MVOutboxCreateResult
    {
        do {
            return try await dependencies.createOutbox(request, uploads)
        } catch let error as MVError where error.statusCode == 404 && request.replacesMessageId != nil {
            return try await dependencies.createOutbox(request.replacingNothing, uploads)
        }
    }

    /// The server answered a repeated request with the message it had already given up on: nothing went
    /// out now. The mail stays, tied to that message.
    private func givenUp(_ row: OutboxResponse, kind: OutboxCreateRequest.Kind) -> SubmitOutcome {
        let unsure = row.errorClass == "unconfirmed"
        unsentSource = ComposeUnsentSource(outboxId: row.id, mayHaveArrived: unsure)
        let why = mvMailServerProblem(errorClass: row.errorClass, text: row.error) ?? "the server gave it up"
        return keepRefused(
            unsure
                ? "This mail may have been sent. Check with the recipient before sending it again."
                : "\(kind == .send ? "Not sent" : "Not saved"): \(why). Your text is kept.",
            kind: kind)
    }

    private func takenBack(_ kind: OutboxCreateRequest.Kind) -> SubmitOutcome {
        keepRefused("Not sent: this message was taken back before it went out. Your text is kept.", kind: kind)
    }

    private func changedSince(wentOut: Bool, kind: OutboxCreateRequest.Kind) -> SubmitOutcome {
        if kind == .draft {
            return keepRefused(
                "An earlier version was saved as a draft, without your latest changes. Your text is kept. "
                    + "Save it once more.", kind: kind)
        }
        earlierSent = true
        let became = wentOut ? "was sent" : "is on its way"
        return keepRefused(
            "An earlier version of this message \(became), without your latest changes. Your text is kept.",
            kind: kind)
    }

    /// The mail stays here, and the next request of the same kind is one of its own. The other kind
    /// keeps its key: a send still unanswered must not become a second message because a save was
    /// refused.
    private func keepRefused(_ message: String, kind: OutboxCreateRequest.Kind) -> SubmitOutcome {
        submitting = false
        phase = .editing
        if kind == .send {
            sendIdempotencyKey = UUID()
        } else {
            draftIdempotencyKey = UUID()
            lastDraft = nil
        }
        holdsUnsavedRestore = true
        lastKept = nil
        saveRecoverySnapshot()
        submitError = message
        return .failed(message)
    }

    /// What could not be read without a connection and has to be right before the mail goes out.
    private func settleWhatIsOwed() async throws {
        if owesAddresses {
            resolveFrom(try await freshAddresses())
            owesAddresses = false
        }
        if let owed = owedQuote {
            let html = try await dependencies.getQuote(owed.messageId, false).html
            quote = ComposeQuote(html: html, attribution: owed.attribution)
            owedQuote = nil
        }
    }

    // MARK: - Leaving

    /// The person said to throw this mail away: the one way out that sends nothing and keeps nothing.
    public func discard() {
        completed = true
        forgetKept()
    }

    /// Closes with the text kept on this phone. `false` where it could not be written: the composer
    /// then stays open, since it holds the only copy.
    public func keepOnPhone() -> Bool {
        guard let recovery = dependencies.recovery else { return false }
        do {
            try recovery.write(recoveryContent, id: keptId, isKnown: true)
            completed = true
            return true
        } catch {
            submitError = "This iPhone could not keep the message. Free some space and try again."
            return false
        }
    }

    // MARK: - The copy on the phone

    /// Called every second while editing, when the app goes to the background and when the sheet goes
    /// away for whatever reason. Writes what changed; a mail the person emptied again leaves nothing.
    public func saveRecoverySnapshot() {
        guard !completed, phase == .editing || phase == .sending, let recovery = dependencies.recovery else { return }
        guard isDirty else {
            forgetKept()
            return
        }
        let current = currentSnapshot()
        guard current != lastKept else { return }
        do {
            try recovery.write(recoveryContent, id: keptId)
            hasKept = true
            lastKept = current
        } catch {
            // Tried again a second later.
        }
    }

    private func forgetKept() {
        guard hasKept else { return }
        dependencies.recovery?.clear(id: keptId)
        hasKept = false
        lastKept = nil
    }

    public var recoveryContent: ComposeRecoveryContent {
        let scope: UUID? = if case .account(let id, _) = fromRule { id } else { nil }
        return ComposeRecoveryContent(
            to: recipients(.to), cc: recipients(.cc), bcc: recipients(.bcc),
            recipientText: currentSnapshot().recipientText, names: names, subject: subject, document: document,
            quote: quote, quotedText: quotedText, owedQuote: owedQuote, attachments: attachments,
            inlineImages: document.referencedContentIds.compactMap { inlineImages[$0] },
            unrestoredAttachments: unrestoredAttachments, origin: origin, from: selectedFrom, accountId: scope,
            inReplyTo: inReplyTo, references: references, replacesMessageId: replacesMessageId,
            sendIdempotencyKey: sendIdempotencyKey, unsentSource: unsentSource,
            earlierSent: earlierSent)
    }

    /// Another mail begun from the same original. A fresh message has no original: those are listed on
    /// Mailboxes only.
    private func offerKept() {
        guard origin != .new else { return }
        recoverable = dependencies.recovery?.all().first { $0.origin == origin && $0.id != keptId }
    }

    /// Goes on with the mail on offer. Whatever was typed here meanwhile stays on the phone as a mail of
    /// its own.
    public func restoreRecovered() {
        guard let offered = recoverable else { return }
        guard let content = dependencies.recovery?.read(id: offered.id) else {
            recoverable = nil
            return
        }
        if isDirty { try? dependencies.recovery?.write(recoveryContent, id: keptId, isKnown: true) }
        keptId = offered.id
        adopt(content)
        documentRevision += 1
    }

    public func dismissRecovered() {
        recoverable = nil
    }

    private func adopt(_ content: ComposeRecoveryContent) {
        recipients = [.to: content.to, .cc: content.cc, .bcc: content.bcc]
        recipientText = content.recipientText
        recipientNotes = [:]
        names.merge(content.names) { _, kept in kept }
        subject = content.subject
        document = content.document
        quote = content.quote
        quotedText = content.quotedText
        owedQuote = content.owedQuote
        attachments = content.attachments
        for image in content.inlineImages { inlineImages[image.contentId] = image }
        unrestoredAttachments = content.unrestoredAttachments
        origin = content.origin
        inReplyTo = content.inReplyTo
        references = content.references
        replacesMessageId = content.replacesMessageId
        if let key = content.sendIdempotencyKey { sendIdempotencyKey = key }
        unsentSource = content.unsentSource
        earlierSent = content.earlierSent
        if let from = content.from, !fromOptions.contains(where: { $0.key == from.key }) { fromOptions = [from] }
        selectedFromKey = content.from?.key ?? selectedFromKey
        fromRule =
            content.accountId.map { .account($0, addressedTo: [content.from?.address]) }
            ?? .any(preferring: [content.from?.accountId, preferredAccountId])
        showsCcBcc = showsCcBcc || !content.cc.isEmpty || !content.bcc.isEmpty
        holdsUnsavedRestore = true
        recoverable = nil
        hasKept = true
        lastKept = currentSnapshot()
    }

    // MARK: - Debug

    public struct DebugState: Encodable, Sendable {
        public let phase: String
        public let dirty: Bool
        public let title: String
        public let to: [String]
        public let cc: [String]
        public let bcc: [String]
        public let subject: String
        public let from: String?
        public let attachmentCount: Int
        public let inlineImageCount: Int
        public let hasQuote: Bool
        public let documentBlockCount: Int
    }

    public var debugState: DebugState {
        DebugState(
            phase: "\(phase)", dirty: isDirty, title: title, to: recipients(.to), cc: recipients(.cc),
            bcc: recipients(.bcc), subject: subject, from: selectedFrom?.label, attachmentCount: attachments.count,
            inlineImageCount: document.referencedContentIds.count, hasQuote: quote != nil,
            documentBlockCount: document.blocks.count)
    }
}

enum ComposerError: LocalizedError {
    case nothingToRestore
    case notKept

    var errorDescription: String? {
        switch self {
        case .nothingToRestore: return "The cancelled message could not be found."
        case .notKept: return "This message is no longer kept on this iPhone."
        }
    }
}
