import XCTest

@testable import MailVerdictKit

/// A search server that records what it was asked, answers from a script, and can answer late or
/// not at all.
actor ScriptedSearchServer: MVEventSearchBackend {
    var answers: [String: EventSearchResponse] = [:]
    var delays: [String: Duration] = [:]
    var failure: Error?
    private(set) var queries: [String] = []

    func set(_ query: String, _ answer: EventSearchResponse, delay: Duration? = nil) {
        answers[query] = answer
        delays[query] = delay
    }

    func setFailure(_ error: Error?) { failure = error }

    func searchEvents(query: String, cursor: String?, limit: Int, timeZone: TimeZone) async throws
        -> EventSearchResponse
    {
        queries.append(query)
        if let delay = delays[query] { try? await Task.sleep(for: delay) }
        if let failure { throw failure }
        return answers[query] ?? EventSearchResponse(hits: [])
    }
}

@MainActor
final class CalendarSearchAndSettingsTests: XCTestCase {
    private let now = CalendarFixture.now

    private func hit(_ n: Int, _ summary: String, upcoming: Bool, hidden: Bool = false, field: String = "title")
        -> EventSearchHit
    {
        let start = now.addingTimeInterval(Double(upcoming ? n : -n) * 86400)
        return EventSearchHit(
            objectId: CalendarFixture.id(n), recurrenceId: nil, calendarId: CalendarFixture.personal, uid: "\(n)",
            summary: summary, dtstart: start, dtend: start.addingTimeInterval(1800), tz: "Europe/Berlin",
            allDay: false, location: "Praxis", status: .confirmed, rrule: nil, isRecurring: false, organizer: nil,
            partstat: nil, upcoming: upcoming, calendarHidden: hidden,
            match: EventSearchMatch(field: field, text: field == "notes" ? "…from the dentist…" : summary))
    }

    private func calendarStore(_ events: [EventInstance] = [], down: Bool = false) async -> MVCalendarStore {
        let server = FakeCalendarServer(
            events: events, calendars: CalendarFixture.calendars(), timeZone: CalendarFixture.berlin)
        let store = MVCalendarStore(
            backend: server, storage: MVMemoryCalendarStorage(), clock: CalendarFixture.clock, now: { [now] in now })
        await store.load()
        await store.settle()
        if down { await server.setDown(true) }
        return store
    }

    private func until(_ condition: @MainActor () async -> Bool) async {
        for _ in 0..<300 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: - Search

    /// Typing quickly asks once, for the last text; an answer for an earlier text that arrives
    /// late never replaces the later one.
    func testTypingAsksOnceAndALateAnswerForOlderTextIsDropped() async {
        let server = ScriptedSearchServer()
        await server.set(
            "dent", EventSearchResponse(hits: [hit(1, "Dentist old", upcoming: true)]), delay: .milliseconds(300))
        await server.set("dentist", EventSearchResponse(hits: [hit(2, "Dentist", upcoming: true)]))
        let store = MVEventSearchStore(
            backend: server, calendarStore: await calendarStore(), recents: MVMemoryEventSearchRecents(),
            debounce: .milliseconds(40))
        store.queryChanged("d")
        store.queryChanged("de")
        store.queryChanged("den")
        store.queryChanged("dent")
        try? await Task.sleep(for: .milliseconds(80))
        store.queryChanged("dentist")
        await until { store.searchedQuery == "dentist" }
        try? await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(store.hits.map(\.summary), ["Dentist"])
        let asked = await server.queries
        XCTAssertEqual(asked, ["dent", "dentist"])
    }

    /// Upcoming before past whatever order the hits come in; where a hit matched, and that it is in
    /// a hidden calendar, reach its row; a truncated answer is kept as such.
    func testUpcomingBeforePastWithWhereItMatchedAndHiddenCalendars() async {
        let server = ScriptedSearchServer()
        await server.set(
            "dentist",
            EventSearchResponse(
                hits: [
                    hit(5, "Call insurance", upcoming: false, hidden: true, field: "notes"),
                    hit(1, "Dentist", upcoming: true), hit(3, "Dentist", upcoming: false),
                    hit(9, "Dentist: check-up", upcoming: true),
                ], truncated: true))
        let store = MVEventSearchStore(
            backend: server, calendarStore: await calendarStore(), recents: MVMemoryEventSearchRecents())
        await store.submit("dentist")
        XCTAssertEqual(store.hits.map(\.upcoming), [true, true, false, false])
        XCTAssertTrue(store.truncated)
        let drawn = MVEventSearchList.sections(
            store.hits, query: "dentist", calendars: CalendarFixture.calendars(), now: now, clock: CalendarFixture.clock
        )
        XCTAssertEqual(drawn.upcoming.map(\.title.plain), ["Dentist", "Dentist: check-up"])
        XCTAssertTrue(drawn.upcoming[1].title.pieces.first?.marked == true)
        let insurance = drawn.past.first { $0.title.plain == "Call insurance" }
        XCTAssertEqual(insurance?.inHiddenCalendar, true)
        XCTAssertEqual(insurance?.details.first?.symbol, "text.alignleft")
        XCTAssertTrue(insurance?.details.first?.text.pieces.contains { $0.marked && $0.text == "dentist" } == true)
        XCTAssertTrue(drawn.past.allSatisfy(\.isPast))
    }

    /// Without a connection the phone searches its own copy and says so; a series is one hit, at its
    /// next occurrence.
    func testOfflineTheCopyIsSearchedAndSaidToBe() async {
        let series = (0..<3).map { (week: Int) in
            let offset: TimeInterval = TimeInterval(week * 7 - 7) * 86400
            let start: Date = now.addingTimeInterval(offset)
            let end: Date = start.addingTimeInterval(1800)
            return CalendarFixture.event(
                20, "Dentist round", start: start, end: end, recurrence: "r\(week)", rrule: "FREQ=WEEKLY")
        }
        let other = CalendarFixture.event(
            21, "Lunch", start: now.addingTimeInterval(3600), end: now.addingTimeInterval(7200), location: "Dentist bar"
        )
        let calendar = await calendarStore(series + [other], down: true)
        let server = ScriptedSearchServer()
        await server.setFailure(URLError(.notConnectedToInternet))
        let store = MVEventSearchStore(backend: server, calendarStore: calendar, recents: MVMemoryEventSearchRecents())
        await store.submit("dentist")
        guard case .phone = store.source else { return XCTFail("searched \(store.source)") }
        XCTAssertEqual(store.hits.filter { $0.summary == "Dentist round" }.count, 1)
        XCTAssertEqual(store.hits.first { $0.summary == "Dentist round" }?.recurrenceId, "r1")
        XCTAssertEqual(store.hits.first { $0.summary == "Lunch" }?.match.field, "place")
    }

    /// An older server without event search says so; another failure is said with its reason.
    func testAServerWithoutSearchAndAFailureAreToldApart() async {
        let server = ScriptedSearchServer()
        await server.setFailure(MVError.detail("Not Found", statusCode: 404))
        let store = MVEventSearchStore(
            backend: server, calendarStore: await calendarStore(), recents: MVMemoryEventSearchRecents())
        await store.submit("dentist")
        XCTAssertTrue(store.isUnsupported)
        XCTAssertNil(store.failure)
        await server.setFailure(MVError.detail("Search failed", statusCode: 500))
        await store.submit("dentist")
        XCTAssertFalse(store.isUnsupported)
        XCTAssertNotNil(store.failure)
    }

    /// The last five searches, newest first, once each.
    func testTheLastFiveSearchesAreKept() async {
        let recents = MVMemoryEventSearchRecents()
        let store = MVEventSearchStore(
            backend: ScriptedSearchServer(), calendarStore: await calendarStore(), recents: recents)
        for query in ["one", "two", "three", "Two", "four", "five", "six"] { await store.submit(query) }
        XCTAssertEqual(store.recent, ["six", "five", "four", "Two", "three"])
        XCTAssertEqual(recents.load(), store.recent)
    }

    // MARK: - Settings

    actor SettingsServer: MVCalendarSettingsBackend {
        var settings = MVCalendarSettings(
            defaultEventDurationMinutes: 60, defaultCalendarId: CalendarFixture.personal, defaultReminderMinutes: 15)
        var refusal: Error?
        private(set) var updates: [MVCalendarSettingsUpdate] = []

        func setRefusal(_ error: Error?) { refusal = error }

        func getCalendarSettings() async throws -> MVCalendarSettings { settings }

        func updateCalendarSettings(_ update: MVCalendarSettingsUpdate) async throws -> MVCalendarSettings {
            updates.append(update)
            if let refusal { throw refusal }
            settings = MVCalendarSettings(
                defaultEventDurationMinutes: update.defaultEventDurationMinutes ?? settings.defaultEventDurationMinutes,
                defaultCalendarId: update.defaultCalendarId ?? settings.defaultCalendarId,
                defaultReminderMinutes: update.defaultReminderMinutes ?? settings.defaultReminderMinutes)
            return settings
        }
    }

    private func body(_ update: MVCalendarSettingsUpdate) throws -> [String: Any] {
        let data = try JSONEncoder.mvDefault.encode(update)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return json?["data"] as? [String: Any] ?? [:]
    }

    /// Each row writes only its own setting; what the server keeps is what new events start with,
    /// on the screen and in the calendar's own copy.
    func testEachDefaultIsWrittenAloneAndReachesNewEvents() async throws {
        let server = SettingsServer()
        let calendar = await calendarStore()
        let store = MVCalendarSettingsStore(calendarStore: calendar, backend: server)
        await store.load()
        await store.setLength(30)
        await store.setCalendar(CalendarFixture.calendars()[1])
        await store.setReminder(nil)
        let updates = await server.updates
        XCTAssertEqual(updates.count, 3)
        XCTAssertEqual(try body(updates[0]).keys.sorted(), ["default_event_duration_minutes"])
        XCTAssertEqual(try body(updates[1])["default_calendar_id"] as? String, CalendarFixture.work.uuidString)
        let reminder = try body(updates[2])
        XCTAssertEqual(reminder.keys.sorted(), ["default_reminder_minutes"])
        XCTAssertTrue(reminder["default_reminder_minutes"] is NSNull, "no reminder is sent as null, not left out")
        XCTAssertEqual(store.lengthText, "30 minutes")
        XCTAssertEqual(store.reminderText, "None")
        XCTAssertEqual(calendar.eventSettings?.defaultCalendarId, CalendarFixture.work)
        let defaults = MVNewEventDefaults(
            writable: calendar.writableCalendars, lastCalendarId: nil, settings: calendar.eventSettings)
        XCTAssertEqual(defaults.lengthMinutes, 30)
    }

    /// A refused change puts the value back and says which value stays.
    func testARefusedChangeKeepsTheOldValueAndSaysWhich() async {
        let server = SettingsServer()
        let calendar = await calendarStore()
        let store = MVCalendarSettingsStore(calendarStore: calendar, backend: server)
        await store.load()
        await server.setRefusal(MVError.detail("Settings are read-only", statusCode: 403))
        await store.setLength(90)
        XCTAssertEqual(store.lengthText, "1 hour")
        XCTAssertEqual(store.failure?.contains("Settings are read-only"), true)
        XCTAssertEqual(store.failure?.contains("The length stays 1 hour."), true)
        XCTAssertEqual(calendar.eventSettings?.defaultEventDurationMinutes, 60)
    }

    // MARK: - Week numbers

    func testWeekNumbersAreAChoiceThisPhoneKeeps() async {
        let defaults = UserDefaults(suiteName: "week-numbers-\(UUID())")!
        let calendar = await calendarStore()
        calendar.phonePreferences = MVCalendarPhonePreferences(defaults: defaults)
        calendar.showsWeekNumbers = false
        let again = await calendarStore()
        again.phonePreferences = MVCalendarPhonePreferences(defaults: defaults)
        XCTAssertFalse(again.showsWeekNumbers)
    }
}
