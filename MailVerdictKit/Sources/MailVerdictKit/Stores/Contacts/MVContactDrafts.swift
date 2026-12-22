import Foundation

/// What the person typed into a contact form and has not saved: one per form and contact. A new
/// contact's draft is the whole form; an edit's holds only the fields the person changed and the
/// fingerprint of the contact as it was when the draft began, so reopening lays those fields over
/// the contact as it is now, never last week's state over this week's.
///
/// A new contact begun from someone (Add on a person from the mail, a copy of a contact) keeps its
/// own draft apart from the one of the empty form, so adding one person never opens, or replaces,
/// another person's unfinished contact.
public struct MVContactDraft: Codable, Equatable, Sendable {
    public enum Kind: Codable, Equatable, Sendable {
        case new(MVContactForm)
        case edit(contactId: UUID, changes: MVContactForm.Changes, fingerprint: String)
    }

    public var kind: Kind
    public var savedAt: Date
    /// Whom a new contact was begun from (`MVContactForm.prefillSlot`); `nil` for the empty form.
    public var slot: String?

    public init(kind: Kind, savedAt: Date, slot: String? = nil) {
        self.kind = kind
        self.savedAt = savedAt
        self.slot = slot
    }

    /// Which form the draft belongs to.
    public var key: MVContactDraftKey {
        switch kind {
        case .new: slot.map(MVContactDraftKey.prefilled) ?? .new
        case .edit(let id, _, _): .edit(id)
        }
    }
}

public enum MVContactDraftKey: Hashable, Sendable {
    /// The empty new-contact form.
    case new
    /// A new contact begun from someone, by `MVContactForm.prefillSlot`.
    case prefilled(String)
    case edit(UUID)

    var fileName: String {
        switch self {
        case .new: "new.json"
        case .prefilled(let slot): "new-\(MVContactDraftKey.digest(slot)).json"
        case .edit(let id): "edit-\(id.uuidString.lowercased()).json"
        }
    }

    /// A file name for any slot text (a mail address may hold characters a file name cannot).
    static func digest(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}

/// Where drafts are kept: written before anything else can lose them, read when a form opens.
public protocol MVContactDraftStorage: Sendable {
    func load(_ key: MVContactDraftKey) async -> MVContactDraft?
    func save(_ draft: MVContactDraft) async
    func remove(_ key: MVContactDraftKey) async
    /// The address book a new contact went to last, which the next one goes to first.
    func lastAddressbookId() async -> UUID?
    func setLastAddressbookId(_ id: UUID) async
}

extension MVContactDraftStorage {
    /// A contact was removed elsewhere while a draft of an edit to it waited: the draft is offered
    /// once as a new contact (the contact as it was, with the person's changes over it), unless a
    /// new-contact draft is already waiting, which is never overwritten.
    public func contactRemoved(_ contact: ContactResponse, now: Date) async {
        guard let draft = await load(.edit(contact.id)), case .edit(_, let changes, _) = draft.kind else { return }
        if await load(.new) == nil {
            var form = MVContactForm.copy(of: contact, into: nil).applying(changes)
            if case .set = form.photo {} else { form.photo = .unchanged }
            await save(MVContactDraft(kind: .new(form), savedAt: now))
        }
        await remove(.edit(contact.id))
    }
}

/// One server's drafts as files under Application Support, `<base>/<server key>/<form>.json`, each
/// written whole with an atomic replace. They are the person's own unsaved text, not a cache: a
/// file this build cannot read is set aside (renamed `.unreadable`), never deleted or overwritten.
public actor MVContactDiskDrafts: MVContactDraftStorage {
    static let formatVersion = 1

    private struct Envelope<Value: Codable>: Codable {
        let version: Int
        let value: Value
    }

    public nonisolated let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public static func directory(base: URL, serverURL: String) -> URL {
        base.appendingPathComponent(MVServerKey.fileKey(serverURL), isDirectory: true)
    }

    /// Signing out: no draft of one server shows for the next.
    public static func removeAll(under base: URL) {
        try? FileManager.default.removeItem(at: base)
    }

    private func url(_ key: MVContactDraftKey) -> URL { directory.appendingPathComponent(key.fileName) }

    public func load(_ key: MVContactDraftKey) -> MVContactDraft? {
        let file = url(key)
        guard let data = try? Data(contentsOf: file) else { return nil }
        guard let envelope = try? JSONDecoder.mvDefault.decode(Envelope<MVContactDraft>.self, from: data),
            envelope.version <= Self.formatVersion
        else {
            let aside = file.appendingPathExtension("unreadable")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: file, to: aside)
            return nil
        }
        return envelope.value
    }

    public func save(_ draft: MVContactDraft) {
        write(Envelope(version: Self.formatVersion, value: draft), to: url(draft.key))
    }

    public func remove(_ key: MVContactDraftKey) {
        try? FileManager.default.removeItem(at: url(key))
    }

    public func lastAddressbookId() -> UUID? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("last-addressbook.json")) else {
            return nil
        }
        return try? JSONDecoder.mvDefault.decode(Envelope<UUID>.self, from: data).value
    }

    public func setLastAddressbookId(_ id: UUID) {
        write(
            Envelope(version: Self.formatVersion, value: id),
            to: directory.appendingPathComponent("last-addressbook.json"))
    }

    private func write<Value: Codable>(_ envelope: Envelope<Value>, to file: URL) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder.mvDefault.encode(envelope)
            // People's names, numbers and addresses: readable only while the phone is unlocked.
            try data.write(to: file, options: [.atomic, .completeFileProtectionUnlessOpen])
        } catch {
            // Nothing else holds this text; the form keeps it on screen and the next write tries again.
        }
    }
}

/// Drafts kept in memory only: tests and fixture runs.
public actor MVMemoryContactDrafts: MVContactDraftStorage {
    private var drafts: [MVContactDraftKey: MVContactDraft]
    private var lastBook: UUID?
    public private(set) var saveCount = 0

    public init(_ drafts: [MVContactDraft] = [], lastAddressbookId: UUID? = nil) {
        self.drafts = Dictionary(drafts.map { ($0.key, $0) }, uniquingKeysWith: { _, last in last })
        lastBook = lastAddressbookId
    }

    public func load(_ key: MVContactDraftKey) -> MVContactDraft? { drafts[key] }

    public func save(_ draft: MVContactDraft) {
        drafts[draft.key] = draft
        saveCount += 1
    }

    public func remove(_ key: MVContactDraftKey) { drafts[key] = nil }
    public func lastAddressbookId() -> UUID? { lastBook }
    public func setLastAddressbookId(_ id: UUID) { lastBook = id }
}
