import Foundation

/// What opening a message again reaches for, as closures.
public struct UnsentReopenDependencies: Sendable {
    public var getMessage: @Sendable (UUID) async throws -> UnsentMessageResponse
    public var getAttachment:
        @Sendable (_ outboxId: UUID, _ attachmentId: UUID) async throws -> (data: Data, contentType: String?)
    public var listAccounts: @Sendable () async throws -> [AccountResponse]
    public var listIdentities: @Sendable () async throws -> [IdentityResponse]
    public var acknowledge: @Sendable (_ outboxId: UUID) async -> Void

    public init(
        getMessage: @escaping @Sendable (UUID) async throws -> UnsentMessageResponse,
        getAttachment: @escaping @Sendable (UUID, UUID) async throws -> (data: Data, contentType: String?),
        listAccounts: @escaping @Sendable () async throws -> [AccountResponse],
        listIdentities: @escaping @Sendable () async throws -> [IdentityResponse],
        acknowledge: @escaping @Sendable (UUID) async -> Void
    ) {
        self.getMessage = getMessage
        self.getAttachment = getAttachment
        self.listAccounts = listAccounts
        self.listIdentities = listIdentities
        self.acknowledge = acknowledge
    }

    public static func live(client: MVApiClient) -> UnsentReopenDependencies {
        UnsentReopenDependencies(
            getMessage: { try await client.getUnsentMessage(outboxId: $0) },
            getAttachment: {
                let file = try await client.getUnsentAttachment(outboxId: $0, attachmentId: $1)
                return (file.data, file.contentType)
            },
            listAccounts: { try await client.listAccounts() },
            listIdentities: { try await client.listIdentities() },
            acknowledge: { await client.acknowledgeUnsent(outboxId: $0) })
    }
}

public enum UnsentReopenOutcome: Equatable, Sendable {
    case open(ComposeIntent)
    /// Why it did not open, to be said.
    case refused(String)
    /// The same message is being opened already.
    case ignored
}

/// Opens a message the server could not send, or may have sent. It becomes one of the unsent mails on
/// this phone, files included, before any composer shows it, and from then on that copy is the one that
/// counts: opening the notice again goes on with what was written since.
@MainActor
public final class UnsentReopener {
    private let store: UnsentMailStore
    private let dependencies: UnsentReopenDependencies
    private var opening: Set<UUID> = []

    public init(store: UnsentMailStore, dependencies: UnsentReopenDependencies) {
        self.store = store
        self.dependencies = dependencies
    }

    public func reopen(outboxId: UUID) async -> UnsentReopenOutcome {
        if let kept = kept(outboxId) { return .open(store.intent(for: kept)) }
        if store.recovery.wasSentAgain(outboxId: outboxId) {
            await dependencies.acknowledge(outboxId)
            return .refused("You sent or saved this message again from this iPhone.")
        }
        guard opening.insert(outboxId).inserted else { return .ignored }
        defer { opening.remove(outboxId) }
        do {
            let row = try await dependencies.getMessage(outboxId)
            let source = ComposeUnsentSource(outboxId: outboxId, mayHaveArrived: row.mayHaveBeenSent)
            if let id = tie(source, toTheSameMailAs: row) { return .open(ComposeIntent(id: id, kind: .unsent)) }
            let content = try await content(of: row, source: source)
            let id = UUID()
            do {
                try store.recovery.write(content, id: id, isKnown: true)
            } catch {
                return .refused("This iPhone could not keep the message. Free some space and try again.")
            }
            store.refresh()
            return .open(ComposeIntent(id: id, kind: .unsent))
        } catch {
            if error.mvIsNotFound { return .refused("This message is not on the server any more.") }
            let why = error.mvIsServerUnreachable ? "The server is not reachable" : error.mvUserMessage
            return .refused("Could not open the message: \(why)\(why.hasSuffix(".") ? "" : ".")")
        }
    }

    private func kept(_ outboxId: UUID) -> UnsentMail? {
        store.refresh()
        return store.mails.first { $0.unsentSource?.outboxId == outboxId }
    }

    /// A send whose answer was lost leaves its mail on the phone while the server has the message too.
    /// Where the two read the same, the phone's one is tied to the server's instead of a second copy.
    private func tie(_ source: ComposeUnsentSource, toTheSameMailAs row: UnsentMessageResponse) -> UUID? {
        for mail in store.mails where mail.unsentSource == nil {
            guard var content = store.recovery.read(id: mail.id), Self.isSame(content, row) else { continue }
            content.unsentSource = source
            content.sendIdempotencyKey = UUID()
            guard (try? store.recovery.write(content, id: mail.id, isKnown: true)) != nil else { continue }
            store.refresh()
            return mail.id
        }
        return nil
    }

    static func isSame(_ content: ComposeRecoveryContent, _ row: UnsentMessageResponse) -> Bool {
        func addresses(_ list: [String]) -> [String] { list.map { $0.lowercased() }.sorted() }
        func text(_ value: String) -> String {
            value.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let body = (content.document.isEmpty ? "" : ComposeTextSerializer.text(content.document)) + content.quotedText
        let files = content.attachments.map(\.filename) + content.inlineImages.map(\.filename)
        return content.sendIdempotencyKey != nil && (content.accountId ?? content.from?.accountId) == row.accountId
            && addresses(content.to) == addresses(row.to) && addresses(content.cc) == addresses(row.cc ?? [])
            && addresses(content.bcc) == addresses(row.bcc ?? [])
            && text(content.subject) == text(row.subject ?? "") && text(body) == text(row.bodyText ?? "")
            && files.sorted() == row.attachments.map { $0.filename ?? "attachment" }.sorted()
    }

    /// The message with every file. A file the server no longer has is named; any other failure refuses
    /// the whole opening, since a copy without its files would be the one opened from then on.
    private func content(
        of row: UnsentMessageResponse, source: ComposeUnsentSource
    ) async throws -> ComposeRecoveryContent {
        var fetched: [Result<(data: Data, contentType: String?), any Error>] = []
        for attachment in row.attachments {
            do {
                fetched.append(.success(try await dependencies.getAttachment(row.id, attachment.id)))
            } catch let error where error.mvIsNotFound {
                fetched.append(.failure(error))
            }
        }
        let files = UndoSendRestoration.sorted(row.attachments, fetched: fetched)

        async let accounts = dependencies.listAccounts()
        async let identities = dependencies.listIdentities()
        let every = ComposeIdentityRules.pickableAddresses(
            accounts: try await accounts, identities: try await identities
        ).filter { $0.accountId == row.accountId }
        let written = extractEmail(row.fromAddr ?? "").lowercased()
        let from =
            every.first { $0.address.lowercased() == written }
            ?? ComposeIdentityRules.defaultAddress(in: every, accountId: row.accountId)

        let split = ComposeQuoteSplitter.split(row.bodyHtml ?? textToHTML(row.bodyText ?? ""))
        let parsed = ComposeHTMLParser.parse(split.body)
        var quotedText = ""
        if let quote = split.quote {
            quotedText = ComposeReply.draftQuotedText(bodyText: row.bodyText, attribution: quote.attribution)
            if quotedText.isEmpty { quotedText = ComposeReply.quotedPlainText(from: quote) }
        }
        // A picture the text no longer names would be dropped by the next send; it goes as a file instead.
        let named = Set(parsed.document.referencedContentIds)
        let images = (parsed.images + files.inlineImages).filter { named.contains($0.contentId) }
        let loose = files.inlineImages.filter { !named.contains($0.contentId) }.map {
            ComposeAttachment(filename: $0.filename, contentType: $0.contentType, data: $0.data)
        }
        return ComposeRecoveryContent(
            to: row.to, cc: row.cc ?? [], bcc: row.bcc ?? [], subject: row.subject ?? "", document: parsed.document,
            quote: split.quote, quotedText: quotedText, attachments: files.attachments + loose, inlineImages: images,
            unrestoredAttachments: files.missing,
            origin: row.replacesMessageId.map { .draft(messageId: $0) } ?? .new, from: from, accountId: row.accountId,
            inReplyTo: row.inReplyTo, references: row.references, replacesMessageId: row.replacesMessageId,
            // Never the key it was sent with: under that one the server answers with the message it gave up.
            sendIdempotencyKey: UUID(), unsentSource: source)
    }
}
