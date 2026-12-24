import Foundation

/// What the phone keeps of one server's calendar for reading offline: the calendars and their
/// address links, and every month visited with the instances touching it and when the server last
/// confirmed it.
public struct MVCalendarCopy: Codable, Sendable, Equatable {
    public var calendars: [MVCalendar]
    public var links: CalendarLinksOut?
    /// Keyed `YYYY-MM`.
    public var months: [String: MVCalendarMonthRecord]
    public var events: [EventInstance]
    public var invitationCount: Int?
    /// The person's defaults for new events as last read, so a sheet opened offline still knows
    /// them.
    public var settings: MVCalendarSettings?
    /// The calendar a new event went to last on this phone.
    public var lastCalendar: MVLastCalendar?

    public init(
        calendars: [MVCalendar] = [], links: CalendarLinksOut? = nil, months: [String: MVCalendarMonthRecord] = [:],
        events: [EventInstance] = [], invitationCount: Int? = nil, settings: MVCalendarSettings? = nil,
        lastCalendar: MVLastCalendar? = nil
    ) {
        self.calendars = calendars
        self.links = links
        self.months = months
        self.events = events
        self.invitationCount = invitationCount
        self.settings = settings
        self.lastCalendar = lastCalendar
    }

    public init(
        cache: MVCalendarCache, calendars: [MVCalendar], links: CalendarLinksOut?, invitationCount: Int?,
        settings: MVCalendarSettings? = nil, lastCalendar: MVLastCalendar? = nil
    ) {
        self.init(
            calendars: calendars, links: links,
            months: Dictionary(uniqueKeysWithValues: cache.months.map { ($0.key.description, $0.value) }),
            events: Array(cache.events.values), invitationCount: invitationCount, settings: settings,
            lastCalendar: lastCalendar)
    }

    public var cache: MVCalendarCache {
        var parsed: [MVCalendarMonth: MVCalendarMonthRecord] = [:]
        for (key, record) in months {
            let parts = key.split(separator: "-")
            guard parts.count == 2, let year = Int(parts[0]), let month = Int(parts[1]), (1...12).contains(month)
            else { continue }
            parsed[MVCalendarMonth(year: year, month: month)] = record
        }
        return MVCalendarCache(events: events, months: parsed)
    }
}

/// An event made on the phone that the server has not accepted yet. Its own type, never the
/// request it becomes: what was entered must survive a change of the wire model. `uid` is made on
/// the phone, so sending the same entry twice creates one event.
public struct MVQueuedEvent: Codable, Sendable, Equatable, Identifiable {
    public enum Status: Codable, Sendable, Equatable {
        case waiting
        /// The server refused it; the person decides to change or discard it.
        case refused(reason: String)
    }

    public var id: String { uid }
    public let uid: String
    public var calendarId: UUID
    public var summary: String
    /// Wire text as `CalendarTimeRules` writes it, with `tz` for a timed event.
    public var dtstart: String
    public var dtend: String
    public var tz: String?
    public var allDay: Bool
    /// The instants it covers, for drawing it before the server knows it.
    public var start: Date
    public var end: Date
    public var location: String?
    public var notes: String?
    public var rrule: String?
    public var reminderOffsets: [Int]
    public var free: Bool
    public var createdAt: Date
    public var state: Status

    public init(
        uid: String, calendarId: UUID, summary: String, times: CalendarTimeRules.WireTimes, allDay: Bool,
        start: Date, end: Date, location: String? = nil, notes: String? = nil, rrule: String? = nil,
        reminderOffsets: [Int] = [], free: Bool = false, createdAt: Date, state: Status = .waiting
    ) {
        self.uid = uid
        self.calendarId = calendarId
        self.summary = summary
        dtstart = times.dtstart
        dtend = times.dtend
        tz = times.tz
        self.allDay = allDay
        self.start = start
        self.end = end
        self.location = location
        self.notes = notes
        self.rrule = rrule
        self.reminderOffsets = reminderOffsets
        self.free = free
        self.createdAt = createdAt
        self.state = state
    }

    /// The request that creates it: guests are never queued (an invitation mailed hours later,
    /// unseen, is not something to do for the person).
    public var request: EventCreateRequest {
        EventCreateRequest(
            calendarId: calendarId, summary: summary, dtstart: dtstart, dtend: dtend, tz: tz, allDay: allDay,
            location: location, description: notes, rrule: rrule,
            reminders: reminderOffsets.isEmpty ? nil : reminderOffsets.map { EventReminder(offsetMinutes: $0) },
            transparency: free ? .transparent : nil, uid: uid)
    }

    /// The key a queued row is drawn and found under; never a server object's key.
    public var key: MVEventKey { MVEventKey(objectId: "queued:\(uid)", recurrenceId: nil) }

    public var occurrence: MVCalendarOccurrence {
        MVCalendarOccurrence(key: key, start: start, end: end, allDay: allDay)
    }
}

/// An event the person deleted while its Undo is offered, kept on the phone until the server took
/// the delete: the app may be closed before that, and the delete is sent on its next start.
public struct MVHeldDelete: Codable, Sendable, Equatable {
    public let key: MVEventKey
    public let objectId: UUID
    /// The title as the List shows it, for what is said about the delete.
    public let title: String

    public init(key: MVEventKey, objectId: UUID, title: String) {
        self.key = key
        self.objectId = objectId
        self.title = title
    }
}

/// Where the calendar's copy, its queue and its held deletes live. The copy is re-derivable; the
/// queue and the held deletes are not, so a real implementation keeps them apart.
public protocol MVCalendarStorage: Sendable {
    func loadCopy() async -> MVCalendarCopy?
    func saveCopy(_ copy: MVCalendarCopy) async
    func loadQueue() async -> [MVQueuedEvent]
    func saveQueue(_ queue: [MVQueuedEvent]) async
    func loadHeldDeletes() async -> [MVHeldDelete]
    func saveHeldDeletes(_ deletes: [MVHeldDelete]) async
    func discard() async
}

/// One server's calendar under Application Support, which the system does not clear the way it
/// clears Caches: `calendar/<server key>/events.json`, kept out of backups since the server holds
/// the original, and `calendar/<server key>/queue/queue.json` and `queue/held-deletes.json`, kept
/// in backups because nothing else holds them. All are written whole with an atomic replace and
/// readable only while the phone is unlocked or by a file already open.
public actor MVCalendarDiskStorage: MVCalendarStorage {
    static let formatVersion = 1

    private struct Envelope<Value: Codable>: Codable {
        let version: Int
        let value: Value
    }

    public nonisolated let directory: URL
    private var isDiscarded = false

    public init(directory: URL) {
        self.directory = directory
    }

    public nonisolated var copyURL: URL { directory.appendingPathComponent("events.json") }
    public nonisolated var queueURL: URL {
        directory.appendingPathComponent("queue", isDirectory: true).appendingPathComponent("queue.json")
    }

    /// `base/<server key>`: one server's calendar never shows for another.
    public static func directory(base: URL, serverURL: String) -> URL {
        base.appendingPathComponent(MVServerKey.fileKey(serverURL), isDirectory: true)
    }

    /// Removes every server's calendar under `base`, the queue with it, for signing out.
    public static func removeAll(under base: URL) {
        try? FileManager.default.removeItem(at: base)
    }

    public func loadCopy() -> MVCalendarCopy? {
        guard !isDiscarded, let data = try? Data(contentsOf: copyURL) else { return nil }
        guard let envelope = try? JSONDecoder.mvDefault.decode(Envelope<MVCalendarCopy>.self, from: data),
            envelope.version <= Self.formatVersion
        else {
            // The server holds every event: a copy this build cannot read is read again from it.
            try? FileManager.default.removeItem(at: copyURL)
            return nil
        }
        return envelope.value
    }

    public func saveCopy(_ copy: MVCalendarCopy) {
        guard !isDiscarded else { return }
        write(Envelope(version: Self.formatVersion, value: copy), to: copyURL, excludedFromBackup: true)
    }

    public func loadQueue() -> [MVQueuedEvent] {
        guard !isDiscarded, let data = try? Data(contentsOf: queueURL) else { return [] }
        if let envelope = try? JSONDecoder.mvDefault.decode(Envelope<[MVQueuedEvent]>.self, from: data),
            envelope.version <= Self.formatVersion
        {
            return envelope.value
        }
        // Events nobody else holds: a file this build cannot read is set aside with its text intact,
        // never overwritten by the next save.
        let aside = queueURL.deletingLastPathComponent().appendingPathComponent(
            "queue-unreadable-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: queueURL, to: aside)
        return []
    }

    public func saveQueue(_ queue: [MVQueuedEvent]) {
        guard !isDiscarded else { return }
        write(Envelope(version: Self.formatVersion, value: queue), to: queueURL, excludedFromBackup: false)
    }

    public nonisolated var heldDeletesURL: URL {
        directory.appendingPathComponent("queue", isDirectory: true).appendingPathComponent("held-deletes.json")
    }

    /// Whether a delete was held when the app last ended, without reading anything else.
    public nonisolated var holdsDeletes: Bool {
        FileManager.default.fileExists(atPath: heldDeletesURL.path)
    }

    public func loadHeldDeletes() -> [MVHeldDelete] {
        guard !isDiscarded, let data = try? Data(contentsOf: heldDeletesURL),
            let envelope = try? JSONDecoder.mvDefault.decode(Envelope<[MVHeldDelete]>.self, from: data),
            envelope.version <= Self.formatVersion
        else { return [] }
        return envelope.value
    }

    /// No held delete leaves no file, so `holdsDeletes` is the answer for the next start.
    public func saveHeldDeletes(_ deletes: [MVHeldDelete]) {
        guard !isDiscarded else { return }
        guard !deletes.isEmpty else {
            try? FileManager.default.removeItem(at: heldDeletesURL)
            return
        }
        write(Envelope(version: Self.formatVersion, value: deletes), to: heldDeletesURL, excludedFromBackup: false)
    }

    /// Deletes every file and ignores every later save, so a save already on its way cannot write
    /// the calendar back after signing out.
    public func discard() {
        isDiscarded = true
        try? FileManager.default.removeItem(at: directory)
    }

    private func write<Value: Codable>(_ value: Envelope<Value>, to url: URL, excludedFromBackup: Bool) {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder.mvDefault.encode(value)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
            if excludedFromBackup {
                var target = url
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? target.setResourceValues(values)
            }
        } catch {
            // A copy that could not be written is read from the server again; the queue is written
            // again with its next change.
        }
    }
}

/// A calendar kept in memory only: a fixture run, and tests.
public actor MVMemoryCalendarStorage: MVCalendarStorage {
    private var copy: MVCalendarCopy?
    private var queue: [MVQueuedEvent]
    private var heldDeletes: [MVHeldDelete]
    public private(set) var copySaves = 0

    public init(copy: MVCalendarCopy? = nil, queue: [MVQueuedEvent] = [], heldDeletes: [MVHeldDelete] = []) {
        self.copy = copy
        self.queue = queue
        self.heldDeletes = heldDeletes
    }

    public func loadHeldDeletes() -> [MVHeldDelete] { heldDeletes }

    public func saveHeldDeletes(_ deletes: [MVHeldDelete]) { heldDeletes = deletes }

    public func loadCopy() -> MVCalendarCopy? { copy }

    public func saveCopy(_ copy: MVCalendarCopy) {
        self.copy = copy
        copySaves += 1
    }

    public func loadQueue() -> [MVQueuedEvent] { queue }

    public func saveQueue(_ queue: [MVQueuedEvent]) { self.queue = queue }

    public func discard() {
        copy = nil
        queue = []
        heldDeletes = []
    }
}
