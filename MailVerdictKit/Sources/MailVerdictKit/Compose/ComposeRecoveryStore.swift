import Foundation

/// What an unsent mail kept on the phone holds: every authored field with its files, and what it needs
/// to be sent without the server being asked where it came from. iOS ends a backgrounded app without
/// warning, so whatever is not here would be gone for good.
public struct ComposeRecoveryContent: Equatable, Sendable {
    public var to: [String]
    public var cc: [String]
    public var bcc: [String]
    /// Typed into a recipient field and not yet a recipient.
    public var recipientText: [ComposeRecipientField: String]
    /// Display names of recipients, by lowercased address.
    public var names: [String: String]
    public var subject: String
    public var document: ComposeDocument
    public var quote: ComposeQuote?
    public var quotedText: String
    /// The original whose quote could not be read yet and is added when the mail is sent.
    public var owedQuote: ComposeOwedQuote?
    public var attachments: [ComposeAttachment]
    public var inlineImages: [ComposeInlineImage]
    /// Files the mail should carry and could not get.
    public var unrestoredAttachments: [String]
    public var origin: ComposeOrigin
    public var from: ComposeFromAddress?
    /// The one account a reply, forward or draft may be sent from; `nil` for a fresh message.
    public var accountId: UUID?
    public var inReplyTo: String?
    public var references: [String]?
    public var replacesMessageId: UUID?
    /// Kept across a relaunch: a send whose answer was lost must not become a second message.
    public var sendIdempotencyKey: UUID?
    /// Set on a mail taken back from the server after it gave up on it.
    public var unsentSource: ComposeUnsentSource?
    /// An earlier version went out: sending this one is a second message, and is asked about.
    public var earlierSent: Bool

    public init(
        to: [String], cc: [String] = [], bcc: [String] = [], recipientText: [ComposeRecipientField: String] = [:],
        names: [String: String] = [:], subject: String, document: ComposeDocument, quote: ComposeQuote? = nil,
        quotedText: String = "", owedQuote: ComposeOwedQuote? = nil, attachments: [ComposeAttachment] = [],
        inlineImages: [ComposeInlineImage] = [], unrestoredAttachments: [String] = [], origin: ComposeOrigin = .new,
        from: ComposeFromAddress? = nil, accountId: UUID? = nil, inReplyTo: String? = nil,
        references: [String]? = nil, replacesMessageId: UUID? = nil, sendIdempotencyKey: UUID? = nil,
        unsentSource: ComposeUnsentSource? = nil, earlierSent: Bool = false
    ) {
        self.to = to
        self.cc = cc
        self.bcc = bcc
        self.recipientText = recipientText
        self.names = names
        self.subject = subject
        self.document = document
        self.quote = quote
        self.quotedText = quotedText
        self.owedQuote = owedQuote
        self.attachments = attachments
        self.inlineImages = inlineImages
        self.unrestoredAttachments = unrestoredAttachments
        self.origin = origin
        self.from = from
        self.accountId = accountId
        self.inReplyTo = inReplyTo
        self.references = references
        self.replacesMessageId = replacesMessageId
        self.sendIdempotencyKey = sendIdempotencyKey
        self.unsentSource = unsentSource
        self.earlierSent = earlierSent
    }
}

/// The message on the server a mail on the phone was taken from, after the server gave up on it.
public struct ComposeUnsentSource: Hashable, Codable, Sendable {
    public var outboxId: UUID
    /// The recipients may have it: it is sent again only after a question.
    public var mayHaveArrived: Bool

    public init(outboxId: UUID, mayHaveArrived: Bool) {
        self.outboxId = outboxId
        self.mayHaveArrived = mayHaveArrived
    }
}

/// What an unsent mail was begun from. Two of one origin can exist side by side; the composer opened on
/// that origin again offers the newest.
public enum ComposeOrigin: Hashable, Codable, Sendable {
    case new
    case reply(messageId: UUID)
    case forward(messageId: UUID)
    case draft(messageId: UUID)
}

/// A quote to be fetched by `messageId` before the mail goes out.
public struct ComposeOwedQuote: Hashable, Codable, Sendable {
    public var messageId: UUID
    public var attribution: String

    public init(messageId: UUID, attribution: String) {
        self.messageId = messageId
        self.attribution = attribution
    }
}

/// One mail that was begun on this phone and neither sent nor thrown away.
public struct UnsentMail: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let origin: ComposeOrigin
    /// Whom it is to, by name where one is known.
    public let recipients: [String]
    public let subject: String
    /// The first words of the text.
    public let preview: String
    public let savedAt: Date
    /// The person chose to keep it, or was told about it already: not worth another message.
    public let isKnown: Bool
    public let unsentSource: ComposeUnsentSource?

    public init(
        id: UUID, origin: ComposeOrigin, recipients: [String], subject: String, preview: String, savedAt: Date,
        isKnown: Bool, unsentSource: ComposeUnsentSource? = nil
    ) {
        self.id = id
        self.origin = origin
        self.recipients = recipients
        self.subject = subject
        self.preview = preview
        self.savedAt = savedAt
        self.isKnown = isKnown
        self.unsentSource = unsentSource
    }

    /// "Reply to Jonas", "Message to Ann and 2 more".
    public var title: String {
        let whom: String?
        switch recipients.count {
        case 0: whom = nil
        case 1: whom = recipients[0]
        default: whom = "\(recipients[0]) and \(recipients.count - 1) more"
        }
        switch origin {
        case .new: return whom.map { "Message to \($0)" } ?? "New message"
        case .reply: return whom.map { "Reply to \($0)" } ?? "Reply"
        case .forward: return whom.map { "Forward to \($0)" } ?? "Forwarded message"
        case .draft: return whom.map { "Draft to \($0)" } ?? "Draft"
        }
    }

    /// What the question before removing it says is lost.
    public var removalWarning: String {
        switch unsentSource?.mayHaveArrived {
        case nil: return "“\(title)” was never sent and is only on this iPhone. This cannot be undone."
        case true?:
            return "“\(title)” may have been sent. Only the copy on this iPhone goes, with what you changed in it."
        case false?:
            return "“\(title)” was not sent. The copy on this iPhone goes, with what you changed in it."
        }
    }

    /// The subject, or the first words where there is none.
    public var detail: String {
        let subject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        return subject.isEmpty ? preview : subject
    }
}

/// Unsent mails on disk, one folder each: a JSON manifest plus one file per attachment and inline
/// image. A file is written once and kept until it drops out of the mail, so the once-a-second rewrite
/// while typing costs the manifest, not the attachments.
///
/// Every composer writes a folder of its own, so opening, closing or filling another never touches it.
public final class ComposeRecoveryStore: Sendable {

    public let directory: URL
    private static let manifestName = "snapshot.json"
    private let now: @Sendable () -> Date

    public init(directory: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.now = now
    }

    public func write(_ content: ComposeRecoveryContent, id: UUID, isKnown: Bool = false) throws {
        let fileManager = FileManager.default
        let folder = folder(for: id)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)

        var wanted: Set<String> = [Self.manifestName]
        func store(_ data: Data, as name: String) throws {
            wanted.insert(name)
            let url = folder.appendingPathComponent(name)
            if !fileManager.fileExists(atPath: url.path) { try data.write(to: url, options: .atomic) }
        }

        var attachmentEntries: [Manifest.File] = []
        for attachment in content.attachments {
            let name = "attachment-\(attachment.id.uuidString)"
            try store(attachment.data, as: name)
            attachmentEntries.append(
                Manifest.File(
                    id: attachment.id.uuidString, filename: attachment.filename, contentType: attachment.contentType,
                    file: name))
        }
        var imageEntries: [Manifest.File] = []
        for image in content.inlineImages {
            let name = "inline-" + Self.safeName(image.contentId)
            try store(image.data, as: name)
            imageEntries.append(
                Manifest.File(id: image.contentId, filename: image.filename, contentType: image.contentType, file: name)
            )
        }

        // The manifest after its files, so a mail read at any moment names only files that exist.
        let manifest = Manifest(
            content: content, attachments: attachmentEntries, inlineImages: imageEntries, savedAt: now(),
            isKnown: isKnown)
        try write(manifest, in: folder)

        for existing in (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
        where !wanted.contains(existing) {
            try? fileManager.removeItem(at: folder.appendingPathComponent(existing))
        }
    }

    /// `nil` where there is none, and for an unreadable one alike. A file that has gone missing is named
    /// rather than failing the whole read.
    public func read(id: UUID) -> ComposeRecoveryContent? {
        let folder = folder(for: id)
        guard let manifest = manifest(in: folder) else { return nil }
        var content = manifest.content
        for entry in manifest.attachments {
            if let bytes = try? Data(contentsOf: folder.appendingPathComponent(entry.file)) {
                content.attachments.append(
                    ComposeAttachment(
                        id: UUID(uuidString: entry.id) ?? UUID(), filename: entry.filename,
                        contentType: entry.contentType, data: bytes))
            } else {
                content.unrestoredAttachments.append(entry.filename)
            }
        }
        for entry in manifest.inlineImages {
            if let bytes = try? Data(contentsOf: folder.appendingPathComponent(entry.file)) {
                content.inlineImages.append(
                    ComposeInlineImage(
                        contentId: entry.id, filename: entry.filename, contentType: entry.contentType, data: bytes))
            } else {
                content.unrestoredAttachments.append(entry.filename)
            }
        }
        return content
    }

    /// Every unsent mail, the newest first.
    public func all() -> [UnsentMail] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.compactMap { name -> UnsentMail? in
            guard let id = UUID(uuidString: name), let manifest = manifest(in: folder(for: id)) else { return nil }
            return manifest.summary(id: id)
        }
        .sorted { $0.savedAt > $1.savedAt }
    }

    /// The person was told about it: it stays, and is not brought up by itself again.
    public func markKnown(id: UUID) {
        let folder = folder(for: id)
        guard var manifest = manifest(in: folder), !manifest.isKnown else { return }
        manifest.isKnown = true
        try? write(manifest, in: folder)
    }

    public func clear(id: UUID) {
        try? FileManager.default.removeItem(at: folder(for: id))
    }

    // MARK: - Taken back and gone out again

    private struct TakenBack: Codable {
        let source: ComposeUnsentSource
        /// The send still held back, while it can be undone.
        let pendingId: UUID?
    }

    private static let takenBackName = "taken-back.json"

    private func takenBack() -> [TakenBack] {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(Self.takenBackName)) else { return [] }
        return (try? JSONDecoder().decode([TakenBack].self, from: data)) ?? []
    }

    private func writeTakenBack(_ entries: [TakenBack]) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(Array(entries.suffix(200))).write(
            to: directory.appendingPathComponent(Self.takenBackName), options: .atomic)
    }

    /// A message the server had given up on was sent or saved again from here. Remembered so that its
    /// notice does not come back and it is not opened a second time, whether or not the server heard of it.
    func noteSentAgain(_ source: ComposeUnsentSource, pendingId: UUID?) {
        writeTakenBack(
            takenBack().filter { $0.source.outboxId != source.outboxId }
                + [TakenBack(source: source, pendingId: pendingId)])
    }

    /// What a send taken back with Undo had been taken from.
    func source(ofPendingSend id: UUID) -> ComposeUnsentSource? {
        takenBack().first { $0.pendingId == id }?.source
    }

    public func wasSentAgain(outboxId: UUID) -> Bool {
        takenBack().contains { $0.source.outboxId == outboxId }
    }

    public func sentAgainOutboxIds() -> Set<UUID> { Set(takenBack().map(\.source.outboxId)) }

    // MARK: - Second messages held back

    private static let secondMessagesName = "second-messages.json"

    private func secondMessages() -> [UUID] {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(Self.secondMessagesName)) else {
            return []
        }
        return (try? JSONDecoder().decode([UUID].self, from: data)) ?? []
    }

    private func writeSecondMessages(_ ids: [UUID]) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(Array(ids.suffix(200))).write(
            to: directory.appendingPathComponent(Self.secondMessagesName), options: .atomic)
    }

    /// A second message still inside its undo window: taken back, it has to ask again.
    func noteSecondMessage(pendingId: UUID) { writeSecondMessages(secondMessages() + [pendingId]) }

    func isSecondMessage(pendingId: UUID) -> Bool { secondMessages().contains(pendingId) }

    /// Takes over another store's mails, the folders as they are.
    func adoptAll(of other: ComposeRecoveryStore) {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        for mail in other.all() {
            try? fileManager.moveItem(at: other.folder(for: mail.id), to: folder(for: mail.id))
        }
        let held = other.secondMessages()
        if !held.isEmpty { writeSecondMessages(secondMessages() + held) }
        let others = other.takenBack()
        if !others.isEmpty { writeTakenBack(takenBack() + others) }
    }

    private func folder(for id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString.lowercased(), isDirectory: true)
    }

    private func manifest(in folder: URL) -> Manifest? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(Self.manifestName)) else { return nil }
        return try? JSONDecoder().decode(Manifest.self, from: data)
    }

    private func write(_ manifest: Manifest, in folder: URL) throws {
        try JSONEncoder().encode(manifest).write(
            to: folder.appendingPathComponent(Self.manifestName), options: .atomic)
    }

    /// A content id is no file name.
    private static func safeName(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "image"
    }

    private struct Manifest: Codable {
        struct File: Codable {
            let id: String
            let filename: String
            let contentType: String?
            let file: String
        }
        let to: [String]
        let cc: [String]
        let bcc: [String]
        let recipientText: [String: String]
        let names: [String: String]
        let subject: String
        let document: ComposeDocument
        let quote: ComposeQuote?
        let quotedText: String
        let owedQuote: ComposeOwedQuote?
        let unrestoredAttachments: [String]
        let origin: ComposeOrigin
        let from: ComposeFromAddress?
        let accountId: UUID?
        let inReplyTo: String?
        let references: [String]?
        let replacesMessageId: UUID?
        let sendIdempotencyKey: UUID?
        let unsentSource: ComposeUnsentSource?
        let earlierSent: Bool?
        let attachments: [File]
        let inlineImages: [File]
        let savedAt: Date
        var isKnown: Bool

        init(
            content: ComposeRecoveryContent, attachments: [File], inlineImages: [File], savedAt: Date, isKnown: Bool
        ) {
            to = content.to
            cc = content.cc
            bcc = content.bcc
            recipientText = Dictionary(
                uniqueKeysWithValues: content.recipientText.map { ($0.key.rawValue, $0.value) })
            names = content.names
            subject = content.subject
            document = content.document
            quote = content.quote
            quotedText = content.quotedText
            owedQuote = content.owedQuote
            unrestoredAttachments = content.unrestoredAttachments
            origin = content.origin
            from = content.from
            accountId = content.accountId
            inReplyTo = content.inReplyTo
            references = content.references
            replacesMessageId = content.replacesMessageId
            sendIdempotencyKey = content.sendIdempotencyKey
            unsentSource = content.unsentSource
            earlierSent = content.earlierSent
            self.attachments = attachments
            self.inlineImages = inlineImages
            self.savedAt = savedAt
            self.isKnown = isKnown
        }

        /// Everything but the files' bytes.
        var content: ComposeRecoveryContent {
            var text: [ComposeRecipientField: String] = [:]
            for (key, value) in recipientText {
                if let field = ComposeRecipientField(rawValue: key) { text[field] = value }
            }
            return ComposeRecoveryContent(
                to: to, cc: cc, bcc: bcc, recipientText: text, names: names, subject: subject, document: document,
                quote: quote, quotedText: quotedText, owedQuote: owedQuote,
                unrestoredAttachments: unrestoredAttachments, origin: origin, from: from, accountId: accountId,
                inReplyTo: inReplyTo, references: references, replacesMessageId: replacesMessageId,
                sendIdempotencyKey: sendIdempotencyKey, unsentSource: unsentSource,
                earlierSent: earlierSent == true)
        }

        func summary(id: UUID) -> UnsentMail {
            let typed = (recipientText[ComposeRecipientField.to.rawValue] ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let whom = to.map { names[$0.lowercased()] ?? $0 } + (typed.isEmpty ? [] : [typed])
            let text = document.blocks.map(\.plainText).joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return UnsentMail(
                id: id, origin: origin, recipients: whom, subject: subject, preview: String(text.prefix(120)),
                savedAt: savedAt, isKnown: isKnown, unsentSource: unsentSource)
        }
    }
}
