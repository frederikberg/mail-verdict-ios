import Foundation

/// What the phone keeps of one server's address book: every contact, its groups and address books,
/// and, while a read of the whole book is under way, how far that read got.
public struct MVContactsCopy: Codable, Sendable, Equatable {
    public var contacts: [ContactResponse]
    public var groups: [ContactGroupOut]
    public var addressbooks: [AddressbookSummaryResponse]
    /// When the server last confirmed the whole book; `nil` until a first read finished.
    public var completedAt: Date?
    /// An unfinished read: where the next page starts and what it gathered so far.
    public var pass: Pass?
    /// What `GET /contacts/changes` is asked from: the book on the phone is current up to it.
    public var syncToken: String?

    public struct Pass: Codable, Sendable, Equatable {
        public var gathered: [ContactResponse]
        public var cursor: String?
        public var startedAt: Date
        /// The first page's token and total, kept so a resumed read still ends with them.
        public var syncToken: String?
        public var total: Int?

        public init(
            gathered: [ContactResponse] = [], cursor: String? = nil, startedAt: Date, syncToken: String? = nil,
            total: Int? = nil
        ) {
            self.gathered = gathered
            self.cursor = cursor
            self.startedAt = startedAt
            self.syncToken = syncToken
            self.total = total
        }
    }

    public init(
        contacts: [ContactResponse] = [], groups: [ContactGroupOut] = [],
        addressbooks: [AddressbookSummaryResponse] = [], completedAt: Date? = nil, pass: Pass? = nil,
        syncToken: String? = nil
    ) {
        self.contacts = contacts
        self.groups = groups
        self.addressbooks = addressbooks
        self.completedAt = completedAt
        self.pass = pass
        self.syncToken = syncToken
    }
}

/// Where the copy lives. A real one is a file under Application Support, which the system never
/// clears the way it clears Caches, kept out of backups since the server holds the original.
public protocol MVContactsCopyStorage: Sendable {
    func load() async -> MVContactsCopy?
    func save(_ copy: MVContactsCopy) async
    func discard() async
}

/// One server's address book in one file, `<base>/<server key>/address-book.json`, written whole
/// with an atomic replace. A file this build cannot read is removed: the server holds every
/// contact, so the next read of the book fills it again.
public actor MVContactsDiskCopy: MVContactsCopyStorage {
    static let formatVersion = 1

    private struct Envelope<Value: Codable>: Codable {
        let version: Int
        let value: Value
    }

    public nonisolated let fileURL: URL
    private var isDiscarded = false

    public init(directory: URL) {
        fileURL = directory.appendingPathComponent("address-book.json")
    }

    /// `base/<server key>`: one server's contacts never show for another.
    public static func directory(base: URL, serverURL: String) -> URL {
        base.appendingPathComponent(MVServerKey.fileKey(serverURL), isDirectory: true)
    }

    /// Removes every server's copy under `base`, for signing out.
    public static func removeAll(under base: URL) {
        try? FileManager.default.removeItem(at: base)
    }

    public func load() -> MVContactsCopy? {
        guard !isDiscarded, let data = try? Data(contentsOf: fileURL) else { return nil }
        guard let envelope = try? JSONDecoder.mvDefault.decode(Envelope<MVContactsCopy>.self, from: data),
            envelope.version <= Self.formatVersion
        else {
            try? FileManager.default.removeItem(at: fileURL)
            return nil
        }
        return envelope.value
    }

    public func save(_ copy: MVContactsCopy) {
        guard !isDiscarded else { return }
        let directory = fileURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder.mvDefault.encode(Envelope(version: Self.formatVersion, value: copy))
            // Readable only while the phone is unlocked or by a file already open: these are people's
            // numbers and addresses.
            try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUnlessOpen])
            var url = fileURL
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        } catch {
            // A copy that could not be written is read from the server again next time.
        }
    }

    /// Deletes the file and ignores every later save, so a save already on its way cannot write the
    /// book back after signing out.
    public func discard() {
        isDiscarded = true
        try? FileManager.default.removeItem(at: fileURL)
    }
}

/// A copy kept in memory only: a fixture run, and tests.
public actor MVMemoryContactsCopy: MVContactsCopyStorage {
    private var copy: MVContactsCopy?
    public private(set) var saveCount = 0

    public init(_ copy: MVContactsCopy? = nil) {
        self.copy = copy
    }

    public func load() -> MVContactsCopy? { copy }

    public func save(_ copy: MVContactsCopy) {
        self.copy = copy
        saveCount += 1
    }

    public func discard() { copy = nil }
}
