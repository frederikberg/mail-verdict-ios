import Foundation
import Observation

/// The server call event search makes. `MVApiClient` is the real one.
public protocol MVEventSearchBackend: Sendable {
    func searchEvents(query: String, cursor: String?, limit: Int, timeZone: TimeZone) async throws
        -> EventSearchResponse
}

extension MVApiClient: MVEventSearchBackend {}

/// The last searches, kept on this phone.
public protocol MVEventSearchRecents: Sendable {
    func load() -> [String]
    func save(_ queries: [String])
}

// `@unchecked Sendable`: `UserDefaults` is thread-safe by Apple's documentation; swift-corelibs
// just does not say so.
public struct MVEventSearchRecentsDefaults: MVEventSearchRecents, @unchecked Sendable {
    private static let key = "calendar.search.recent"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> [String] { defaults.stringArray(forKey: Self.key) ?? [] }
    public func save(_ queries: [String]) { defaults.set(queries, forKey: Self.key) }

    /// Signing out forgets them with the calendar's copy: the next person to sign in on this
    /// phone does not see what the last one searched for.
    public static func forget(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }
}

public final class MVMemoryEventSearchRecents: MVEventSearchRecents, @unchecked Sendable {
    private let lock = NSLock()
    private var queries: [String]

    public init(_ queries: [String] = []) {
        self.queries = queries
    }

    public func load() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return queries
    }

    public func save(_ queries: [String]) {
        lock.lock()
        defer { lock.unlock() }
        self.queries = queries
    }
}

/// Searching events: the server's search over every calendar and year, typed into and asked after
/// a pause, upcoming hits before past ones. Without a connection it searches what the phone holds
/// (the months the calendar has saved) and says that this is all it searched; it never presents a
/// search of the saved months as a search of the calendar.
@Observable
@MainActor
public final class MVEventSearchStore {
    public enum Source: Equatable, Sendable {
        /// The server's search.
        case server
        /// The calendar's copy on this phone, while the server cannot be reached.
        case phone(savedAt: Date?)
    }

    public static let pageSize = 30
    public static let recentCount = 5

    public private(set) var query = ""
    /// The hits of the query searched last, in the order drawn.
    public private(set) var hits: [EventSearchHit] = []
    public private(set) var source = Source.server
    /// The server ran out of time before it read every event: a hit may be missing.
    public private(set) var truncated = false
    public private(set) var nextCursor: String?
    public private(set) var isSearching = false
    public private(set) var isLoadingMore = false
    /// The query the hits belong to; `nil` before the first search ends.
    public private(set) var searchedQuery: String?
    /// The last search failed for another reason than the server being unreachable.
    public private(set) var failure: String?
    /// A further page could not be read: the hits shown stay, the end of the list says so, and
    /// Try again asks for that page again.
    public private(set) var moreFailure: String?
    /// The server has no event search (an older server).
    public private(set) var isUnsupported = false
    public private(set) var recent: [String]

    private let backend: any MVEventSearchBackend
    private let calendarStore: MVCalendarStore
    private let recents: any MVEventSearchRecents
    private let debounce: Duration
    private var debounceTask: Task<Void, Never>?
    private var generation = 0

    public init(
        backend: any MVEventSearchBackend, calendarStore: MVCalendarStore, recents: any MVEventSearchRecents,
        debounce: Duration = .milliseconds(300)
    ) {
        self.backend = backend
        self.calendarStore = calendarStore
        self.recents = recents
        self.debounce = debounce
        recent = recents.load()
    }

    /// Every hit there is was read: the server's search, not cut short, every page in. Only then
    /// do the sections say how many they hold.
    public var isComplete: Bool { source == .server && !truncated && nextCursor == nil && moreFailure == nil }

    /// Fewer than two characters search nothing: the last searches show instead.
    public var showsRecent: Bool { query.trimmingCharacters(in: .whitespaces).count < 2 }

    /// Typing: the search runs once the typing pauses, and a search still under way for an older
    /// text is dropped when it answers.
    public func queryChanged(_ text: String) {
        guard text != query else { return }
        query = text
        debounceTask?.cancel()
        generation += 1
        if showsRecent {
            hits = []
            searchedQuery = nil
            truncated = false
            nextCursor = nil
            failure = nil
            moreFailure = nil
            isSearching = false
            return
        }
        isSearching = true
        let debounce = self.debounce
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled else { return }
            await self?.search()
        }
    }

    /// Return on the keyboard, a recent search tapped, or Search again: at once, and remembered.
    public func submit(_ text: String? = nil) async {
        if let text { query = text }
        debounceTask?.cancel()
        remember(query)
        await search()
    }

    /// A hit opened: its query is worth keeping among the last searches.
    public func opened() {
        remember(query)
    }

    private func remember(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return }
        recent = Array(([trimmed] + recent.filter { $0.lowercased() != trimmed.lowercased() }).prefix(Self.recentCount))
        recents.save(recent)
    }

    public func search() async {
        guard !showsRecent else { return }
        generation += 1
        let thisGeneration = generation
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        isSearching = true
        failure = nil
        moreFailure = nil
        do {
            let answer = try await backend.searchEvents(
                query: text, cursor: nil, limit: Self.pageSize, timeZone: calendarStore.clock.timeZone)
            guard thisGeneration == generation else { return }
            hits = Self.ordered(answer.hits)
            truncated = answer.truncated
            nextCursor = answer.nextCursor
            source = .server
            isUnsupported = false
        } catch {
            guard thisGeneration == generation, !error.mvIsCancellation else { return }
            nextCursor = nil
            truncated = false
            isUnsupported = (error as? MVError)?.statusCode == 404
            if error.mvIsServerUnreachable {
                hits = Self.searchCopy(text, store: calendarStore)
                source = .phone(savedAt: calendarStore.cache.months.values.map(\.savedAt).max())
            } else if isUnsupported {
                hits = []
            } else {
                hits = []
                failure = error.mvUserMessage
            }
        }
        searchedQuery = text
        isSearching = false
    }

    /// The people's next birthdays whose entry holds the searched words, from the phone's own
    /// Birthdays (also while it is hidden, as the server's search finds hidden calendars), one per
    /// person, from today on.
    public var birthdays: [MVBirthdayEntry] {
        guard let searched = searchedQuery, !searched.isEmpty else { return [] }
        return Self.nextBirthdays(searched, in: calendarStore.birthdays.values, today: calendarStore.today)
    }

    nonisolated static func nextBirthdays(
        _ text: String, in entries: some Collection<MVBirthdayEntry>, today: MVCalendarDay
    ) -> [MVBirthdayEntry] {
        var next: [UUID: MVBirthdayEntry] = [:]
        for entry in entries where entry.day >= today {
            guard entry.title.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil else {
                continue
            }
            if let kept = next[entry.contactId], kept.day <= entry.day { continue }
            next[entry.contactId] = entry
        }
        return next.values.sorted { ($0.day, $0.title) < ($1.day, $1.title) }
    }

    /// The search ended with nothing to list: no hit from the server or the saved months and no
    /// birthday, and nothing went wrong that the lines above the list say instead.
    public var showsNoHits: Bool {
        searchedQuery != nil && !isSearching && hits.isEmpty && birthdays.isEmpty && failure == nil && !isUnsupported
    }

    /// Forgets the last searches on this phone.
    public func clearRecent() {
        recent = []
        recents.save([])
    }

    /// The next page, when the last row shows.
    public func loadMore() async {
        guard let cursor = nextCursor, !isLoadingMore, let searched = searchedQuery else { return }
        let thisGeneration = generation
        isLoadingMore = true
        moreFailure = nil
        defer { isLoadingMore = false }
        do {
            let answer = try await backend.searchEvents(
                query: searched, cursor: cursor, limit: Self.pageSize, timeZone: calendarStore.clock.timeZone)
            guard thisGeneration == generation else { return }
            let known = Set(hits.map(\.objectId))
            hits = Self.ordered(hits + answer.hits.filter { !known.contains($0.objectId) })
            truncated = truncated || answer.truncated
            nextCursor = answer.nextCursor
        } catch {
            guard thisGeneration == generation, !error.mvIsCancellation else { return }
            // The hits shown stay; the end of the list says the rest could not be read, and the
            // cursor stays for Try again.
            moreFailure = error.mvUserMessage
        }
    }

    /// Upcoming before past, each in the server's order (nearest first, then newest first).
    nonisolated static func ordered(_ hits: [EventSearchHit]) -> [EventSearchHit] {
        hits.filter(\.upcoming) + hits.filter { !$0.upcoming }
    }

    // MARK: - Searching the phone's copy

    /// The events of the saved months whose title, place, notes, guests or organizer hold `text`.
    static func searchCopy(_ text: String, store: MVCalendarStore) -> [EventSearchHit] {
        search(text, events: Array(store.cache.events.values), calendars: store.calendars, now: store.now)
    }

    /// One hit per event holding `text` in an offered calendar: a series by its next occurrence
    /// not over, else its last; upcoming nearest first, then past newest first, as the server
    /// orders them.
    nonisolated static func search(_ text: String, events: [EventInstance], calendars: [MVCalendar], now: Date)
        -> [EventSearchHit]
    {
        let calendars = Dictionary(calendars.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var byObject: [UUID: [EventInstance]] = [:]
        for event in events {
            guard let calendar = calendars[event.calendarId], calendar.isEnabled else { continue }
            byObject[event.objectId, default: []].append(event)
        }
        var hits: [EventSearchHit] = []
        for (_, instances) in byObject {
            guard let match = match(text, in: instances[0]) else { continue }
            let sorted = instances.sorted { $0.dtstart < $1.dtstart }
            let event = sorted.first { $0.dtend > now } ?? sorted[sorted.count - 1]
            hits.append(
                EventSearchHit(
                    objectId: event.objectId, recurrenceId: event.recurrenceId, calendarId: event.calendarId,
                    uid: event.uid, summary: event.summary, dtstart: event.dtstart, dtend: event.dtend, tz: event.tz,
                    allDay: event.allDay, location: event.location, status: event.status, rrule: event.rrule,
                    isRecurring: event.isRecurring, organizer: event.organizer, partstat: event.partstat,
                    upcoming: event.dtend > now, calendarHidden: calendars[event.calendarId]?.isVisible == false,
                    match: match))
        }
        let upcoming = hits.filter(\.upcoming).sorted { $0.dtstart < $1.dtstart }
        let past = hits.filter { !$0.upcoming }.sorted { $0.dtstart > $1.dtstart }
        return upcoming + past
    }

    /// Where `text` is found in the event, in the server's order of fields: title, place, notes,
    /// a guest, the organizer.
    nonisolated static func match(_ text: String, in event: EventInstance) -> EventSearchMatch? {
        func holds(_ value: String?) -> Bool {
            value.map { $0.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil } ?? false
        }
        if holds(event.summary) { return EventSearchMatch(field: "title", text: event.summary) }
        if holds(event.location) { return EventSearchMatch(field: "place", text: event.location ?? "") }
        if let notes = event.description, holds(notes) {
            return EventSearchMatch(field: "notes", text: snippet(notes, around: text))
        }
        if let guest = event.attendees.first(where: { holds($0.cn) || holds($0.email) }) {
            return EventSearchMatch(field: "guest", text: person(guest.cn, guest.email))
        }
        if let organizer = event.organizer, holds(organizer.cn) || holds(organizer.email) {
            return EventSearchMatch(field: "organizer", text: person(organizer.cn, organizer.email))
        }
        return nil
    }

    nonisolated private static func person(_ name: String?, _ email: String) -> String {
        guard let name, !name.isEmpty else { return email }
        return "\(name) <\(email)>"
    }

    /// About thirty characters either side of the first match, on one line.
    nonisolated static func snippet(_ text: String, around query: String) -> String {
        let flat = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        guard let range = flat.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return String(flat.prefix(60))
        }
        let start = flat.index(range.lowerBound, offsetBy: -30, limitedBy: flat.startIndex) ?? flat.startIndex
        let end = flat.index(range.upperBound, offsetBy: 30, limitedBy: flat.endIndex) ?? flat.endIndex
        return (start > flat.startIndex ? "…" : "") + flat[start..<end] + (end < flat.endIndex ? "…" : "")
    }
}
