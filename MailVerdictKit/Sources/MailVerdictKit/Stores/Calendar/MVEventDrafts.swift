import Foundation

/// What the person typed into the event form and has not saved: one per form and event. A new
/// event's draft is the whole form (with the `uid` its create is sent under, so a create that
/// reached the server before the answer was lost is not made twice); an edit's holds only the
/// fields the person changed and the fingerprint of the event as it was when the draft began, so
/// reopening lays those fields over the event as it is now.
public struct MVEventDraft: Codable, Equatable, Sendable {
    public enum Kind: Codable, Equatable, Sendable {
        case new(MVEventForm, uid: String)
        case edit(key: MVEventKey, changes: MVEventForm.Changes, fingerprint: String)
    }

    public var kind: Kind
    public var savedAt: Date

    public init(kind: Kind, savedAt: Date) {
        self.kind = kind
        self.savedAt = savedAt
    }

    public var key: MVEventDraftKey {
        switch kind {
        case .new: .new
        case .edit(let key, _, _): .edit(key)
        }
    }
}

public enum MVEventDraftKey: Hashable, Sendable {
    case new
    case edit(MVEventKey)

    var fileName: String {
        switch self {
        case .new: return "new.json"
        case .edit(let key):
            // Object ids are UUIDs and recurrence ids are iCalendar times: both safe in a name.
            let occurrence = key.recurrenceId.map { "-\($0.filter { $0.isLetter || $0.isNumber })" } ?? ""
            return "edit-\(key.objectId.filter { $0.isHexDigit || $0 == "-" })\(occurrence).json"
        }
    }
}

/// The quick sheet's line as the person left it, with everything the line alone does not say.
public struct MVQuickEventDraft: Codable, Equatable, Sendable {
    public var line: String
    /// Texts the person took back with the preview's x.
    public var takenBack: [String]
    public var choices: MVQuickEventChoices
    /// The day selected when the sheet opened.
    public var contextDay: MVCalendarDay?
    /// When the line began: words like "tomorrow" are read on that day.
    public var readAt: Date
    public var savedAt: Date

    public init(
        line: String, takenBack: [String] = [], choices: MVQuickEventChoices = MVQuickEventChoices(),
        contextDay: MVCalendarDay?, readAt: Date, savedAt: Date
    ) {
        self.line = line
        self.takenBack = takenBack
        self.choices = choices
        self.contextDay = contextDay
        self.readAt = readAt
        self.savedAt = savedAt
    }
}

/// The quick sheet's drafts: the one in the line, and earlier ones a sheet opened with another
/// context set aside, newest first. Nothing typed is thrown away by opening the sheet.
public struct MVQuickEventDrafts: Codable, Equatable, Sendable {
    public var current: MVQuickEventDraft?
    public var earlier: [MVQuickEventDraft]

    public init(current: MVQuickEventDraft? = nil, earlier: [MVQuickEventDraft] = []) {
        self.current = current
        self.earlier = earlier
    }
}

/// Where event drafts are kept: written before anything else can lose them, read when a form or
/// the quick sheet opens.
public protocol MVEventDraftStorage: Sendable {
    func load(_ key: MVEventDraftKey) async -> MVEventDraft?
    func save(_ draft: MVEventDraft) async
    func remove(_ key: MVEventDraftKey) async
    func loadQuick() async -> MVQuickEventDrafts
    func saveQuick(_ drafts: MVQuickEventDrafts) async
    /// Drafts of new events set aside when the form opened with something else to show, newest
    /// first: offered again, never overwritten.
    func loadSetAside() async -> [MVEventDraft]
    func saveSetAside(_ drafts: [MVEventDraft]) async
    /// The calendar a new event went to last on this phone, which the next one goes to first.
    func lastCalendarId() async -> UUID?
    func setLastCalendarId(_ id: UUID) async
}

extension MVEventDraftStorage {
    /// The event an edit's draft belongs to no longer exists: the draft is offered once as a new
    /// event (the event as it was, with the person's changes over it, without guests nobody
    /// chose to invite), unless a new-event draft already waits, which is never overwritten.
    public func eventRemoved(_ key: MVEventKey, lastKnown: MVEventForm?, now: Date) async {
        guard let draft = await load(.edit(key)), case .edit(_, let changes, _) = draft.kind else { return }
        if await load(.new) == nil, let lastKnown {
            var form = lastKnown.applying(changes)
            form.guests = []
            await save(MVEventDraft(kind: .new(form, uid: UUID().uuidString.lowercased()), savedAt: now))
        }
        await remove(.edit(key))
    }
}

/// One server's event drafts as files under Application Support,
/// `calendar/<server key>/drafts/<form>.json`, each written whole with an atomic replace. They are
/// the person's own unsaved text, not a cache: a file this build cannot read is set aside
/// (renamed `.unreadable`), never deleted or overwritten. Signing out removes the calendar's
/// directory, these with it.
public actor MVEventDiskDrafts: MVEventDraftStorage {
    static let formatVersion = 1

    private struct Envelope<Value: Codable>: Codable {
        let version: Int
        let value: Value
    }

    public nonisolated let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// `<calendar directory of the server>/drafts`.
    public static func directory(calendarDirectory: URL) -> URL {
        calendarDirectory.appendingPathComponent("drafts", isDirectory: true)
    }

    private func url(_ name: String) -> URL { directory.appendingPathComponent(name) }

    public func load(_ key: MVEventDraftKey) -> MVEventDraft? {
        read(MVEventDraft.self, from: url(key.fileName))
    }

    public func save(_ draft: MVEventDraft) {
        write(draft, to: url(draft.key.fileName))
    }

    public func remove(_ key: MVEventDraftKey) {
        try? FileManager.default.removeItem(at: url(key.fileName))
    }

    public func loadQuick() -> MVQuickEventDrafts {
        read(MVQuickEventDrafts.self, from: url("quick.json")) ?? MVQuickEventDrafts()
    }

    public func saveQuick(_ drafts: MVQuickEventDrafts) {
        if drafts.current == nil, drafts.earlier.isEmpty {
            try? FileManager.default.removeItem(at: url("quick.json"))
        } else {
            write(drafts, to: url("quick.json"))
        }
    }

    public func loadSetAside() -> [MVEventDraft] {
        read([MVEventDraft].self, from: url("new-set-aside.json")) ?? []
    }

    public func saveSetAside(_ drafts: [MVEventDraft]) {
        if drafts.isEmpty {
            try? FileManager.default.removeItem(at: url("new-set-aside.json"))
        } else {
            write(drafts, to: url("new-set-aside.json"))
        }
    }

    public func lastCalendarId() -> UUID? {
        read(UUID.self, from: url("last-calendar.json"))
    }

    public func setLastCalendarId(_ id: UUID) {
        write(id, to: url("last-calendar.json"))
    }

    private func read<Value: Codable>(_ type: Value.Type, from file: URL) -> Value? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        guard let envelope = try? JSONDecoder.mvDefault.decode(Envelope<Value>.self, from: data),
            envelope.version <= Self.formatVersion
        else {
            let aside = file.appendingPathExtension("unreadable")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: file, to: aside)
            return nil
        }
        return envelope.value
    }

    private func write<Value: Codable>(_ value: Value, to file: URL) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder.mvDefault.encode(Envelope(version: Self.formatVersion, value: value))
            // What someone typed about their days: readable only while the phone is unlocked.
            try data.write(to: file, options: [.atomic, .completeFileProtectionUnlessOpen])
        } catch {
            // Nothing else holds this text; the form keeps it on screen and the next write tries again.
        }
    }
}

/// Drafts kept in memory only: tests and fixture runs.
public actor MVMemoryEventDrafts: MVEventDraftStorage {
    private var drafts: [MVEventDraftKey: MVEventDraft]
    private var quick: MVQuickEventDrafts
    private var lastCalendar: UUID?
    private var setAside: [MVEventDraft] = []
    public private(set) var quickSaves = 0

    public init(
        _ drafts: [MVEventDraft] = [], quick: MVQuickEventDrafts = MVQuickEventDrafts(), lastCalendarId: UUID? = nil
    ) {
        self.drafts = Dictionary(drafts.map { ($0.key, $0) }, uniquingKeysWith: { _, last in last })
        self.quick = quick
        lastCalendar = lastCalendarId
    }

    public func load(_ key: MVEventDraftKey) -> MVEventDraft? { drafts[key] }
    public func save(_ draft: MVEventDraft) { drafts[draft.key] = draft }
    public func remove(_ key: MVEventDraftKey) { drafts[key] = nil }
    public func loadQuick() -> MVQuickEventDrafts { quick }

    public func saveQuick(_ drafts: MVQuickEventDrafts) {
        quick = drafts
        quickSaves += 1
    }

    public func loadSetAside() -> [MVEventDraft] { setAside }
    public func saveSetAside(_ drafts: [MVEventDraft]) { setAside = drafts }
    public func lastCalendarId() -> UUID? { lastCalendar }
    public func setLastCalendarId(_ id: UUID) { lastCalendar = id }
}
