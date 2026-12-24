import XCTest

@testable import MailVerdictKit

/// A search server that records what it was asked, answers from a script, and can answer late or
/// not at all.
actor ScriptedSearchServer: MVEventSearchBackend {
    var answers: [String: EventSearchResponse] = [:]
    var delays: [String: Duration] = [:]
    var failure: Error?
    /// Further pages, by the cursor that asks for them.
    var pages: [String: EventSearchResponse] = [:]
    private(set) var queries: [String] = []

    func set(_ query: String, _ answer: EventSearchResponse, delay: Duration? = nil) {
        answers[query] = answer
        delays[query] = delay
    }

    func setFailure(_ error: Error?) { failure = error }
    func setPage(_ cursor: String, _ answer: EventSearchResponse) { pages[cursor] = answer }

    func searchEvents(query: String, cursor: String?, limit: Int, timeZone: TimeZone) async throws
        -> EventSearchResponse
    {
        queries.append(query)
        if let delay = delays[query] { try? await Task.sleep(for: delay) }
        if let failure { throw failure }
        if let cursor { return pages[cursor] ?? EventSearchResponse(hits: []) }
        return answers[query] ?? EventSearchResponse(hits: [])
    }
}

@MainActor
final class CalendarSearchAndSettingsTests: XCTestCase {
    private let now = CalendarFixture.now

    /// The last searches leave with the sign-out, so the next person on the phone starts with none.
    func testTheLastSearchesAreForgottenAtSignOut() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "recents-\(UUID().uuidString)"))
        let recents = MVEventSearchRecentsDefaults(defaults: defaults)
        recents.save(["dentist", "standup"])
        XCTAssertEqual(recents.load(), ["dentist", "standup"])
        MVEventSearchRecentsDefaults.forget(defaults: defaults)
        XCTAssertEqual(recents.load(), [])
    }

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
        XCTAssertEqual(insurance?.hiddenLine, "In Personal, a hidden calendar", "the line names the calendar")
        XCTAssertEqual(insurance?.details.first?.symbol, "text.alignleft")
        XCTAssertTrue(insurance?.details.first?.text.pieces.contains { $0.marked && $0.text == "dentist" } == true)
        XCTAssertTrue(drawn.past.allSatisfy(\.isPast))
    }

    /// A series' hit says it repeats in the short form, the time of another year after it, and
    /// leaves the rule's days and end to the page: three lines where the whole sentence took five.
    func testASeriesHitSaysItRepeatsInTheShortForm() {
        let start = now.addingTimeInterval(-420 * 86400)
        let breakfast = EventSearchHit(
            objectId: CalendarFixture.id(70), recurrenceId: nil, calendarId: CalendarFixture.personal, uid: "70",
            summary: "Team breakfast", dtstart: start, dtend: start.addingTimeInterval(3600), tz: "Europe/Berlin",
            allDay: false, location: nil, status: .confirmed, rrule: "FREQ=MONTHLY;BYMONTHDAY=4;COUNT=6",
            isRecurring: true, organizer: nil, partstat: nil, upcoming: false, calendarHidden: false,
            match: EventSearchMatch(field: "guest", text: "A. Dentist"))
        let row = MVEventSearchList.row(breakfast, query: "dentist", color: nil, now: now, clock: CalendarFixture.clock)
        let time = CalendarFixture.clock.time(start)
        XCTAssertEqual(row.details.map(\.symbol), ["repeat", "person"])
        XCTAssertEqual(row.details.first?.text.plain, "repeats monthly · \(time)")
        XCTAssertEqual(RecurrenceSentence.short(rrule: "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO"), "repeats every 2 weeks")
        XCTAssertEqual(RecurrenceSentence.short(rrule: "RRULE:FREQ=YEARLY"), "repeats yearly")
        XCTAssertEqual(RecurrenceSentence.short(rrule: "FREQ=HOURLY"), "repeats", "a rule it cannot read still says so")
        XCTAssertNil(RecurrenceSentence.short(rrule: nil))
    }

    /// A person's next birthday is found by their name among the upcoming hits, once, in its place
    /// by day, and opens the person; with Birthdays hidden on this phone it says so.
    func testAPersonsNextBirthdayIsFoundAmongTheUpcomingHitsAndOpensThePerson() async {
        let clara = ContactResponse(
            id: CalendarFixture.id(70), addressbookId: CalendarFixture.id(500), addressbookName: "Personal",
            readOnly: false, summary: "Clara Neumann", birthday: "1992-12-24",
            name: ContactNameIO(given: "Clara", family: "Neumann"))
        let felix = ContactResponse(
            id: CalendarFixture.id(71), addressbookId: CalendarFixture.id(500), addressbookName: "Personal",
            readOnly: false, summary: "Felix Braun", birthday: "1990-12-22",
            name: ContactNameIO(given: "Felix", family: "Braun"))
        let calendar = await calendarStore()
        calendar.setBirthdays(from: [clara, felix])
        let server = ScriptedSearchServer()
        await server.set(
            "clara",
            EventSearchResponse(hits: [
                hit(1, "Lunch with Clara", upcoming: true), hit(5, "Call Clara", upcoming: true),
            ]))
        let store = MVEventSearchStore(backend: server, calendarStore: calendar, recents: MVMemoryEventSearchRecents())
        await store.submit("clara")
        XCTAssertEqual(store.birthdays.count, 1, "one birthday, the next, of the one person it names")

        let drawn = MVEventSearchList.sections(
            store.hits, query: "clara", calendars: CalendarFixture.calendars(), now: now, clock: CalendarFixture.clock,
            birthdays: store.birthdays)
        XCTAssertEqual(
            drawn.upcoming.map(\.title.plain), ["Lunch with Clara", "Clara Neumann’s birthday", "Call Clara"])
        let birthday = drawn.upcoming[1]
        XCTAssertEqual(calendar.destination(for: birthday.key), .person(.contact(clara.id)))
        XCTAssertNil(birthday.hiddenLine)

        let hidden = MVEventSearchList.sections(
            store.hits, query: "clara", calendars: CalendarFixture.calendars(), now: now, clock: CalendarFixture.clock,
            birthdays: store.birthdays, birthdaysHidden: true)
        XCTAssertEqual(hidden.upcoming[1].hiddenLine, "In Birthdays, a hidden calendar")
    }

    /// The server finds nothing for a name, and the address book on the phone is still being read
    /// when the words are searched: once the book's read ends, the person's birthday is the list,
    /// without typing again, and the list is not the "no results" state.
    func testContactsArrivingAfterTheSearchAddTheBirthdayAndTheListIsNotEmpty() async {
        let clara = ContactsTestData.contact(70, "Clara Neumann", birthday: "1992-12-24")
        let book = MVContactsStore(
            backend: FakeContactsServer([clara]), storage: MVMemoryContactsCopy(), saveDelay: .milliseconds(1))
        let calendar = await calendarStore()
        let store = MVEventSearchStore(
            backend: ScriptedSearchServer(), calendarStore: calendar, recents: MVMemoryEventSearchRecents())
        await store.submit("clara")
        XCTAssertTrue(store.hits.isEmpty, "the server has no event with the name")
        XCTAssertTrue(store.showsNoHits, "nothing is known yet: no results")

        await calendar.feedBirthdays(from: book)
        XCTAssertEqual(store.birthdays.map(\.title), ["Clara Neumann’s birthday"])
        XCTAssertFalse(store.showsNoHits, "the birthday is a result")
        let drawn = MVEventSearchList.sections(
            store.hits, query: "clara", calendars: CalendarFixture.calendars(), now: now, clock: CalendarFixture.clock,
            birthdays: store.birthdays)
        XCTAssertEqual(drawn.upcoming.map(\.title.plain), ["Clara Neumann’s birthday"])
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

    /// The sections count only a list holding every hit: not one cut short by the server, not the
    /// saved months searched offline, not one whose next page could not be read. A page that
    /// failed is asked for again from where the list ended.
    func testOnlyAWholeListIsCountedAndAFailedPageIsAskedForAgain() async {
        let server = ScriptedSearchServer()
        await server.set("dentist", EventSearchResponse(hits: [hit(1, "Dentist", upcoming: true)], truncated: true))
        let store = MVEventSearchStore(
            backend: server, calendarStore: await calendarStore(), recents: MVMemoryEventSearchRecents())
        await store.submit("dentist")
        XCTAssertFalse(store.isComplete, "cut short by the server")

        await server.set(
            "dentist", EventSearchResponse(hits: [hit(1, "Dentist", upcoming: true)], nextCursor: "page-2"))
        await server.setPage("page-2", EventSearchResponse(hits: [hit(2, "Dentist again", upcoming: true)]))
        await store.submit("dentist")
        await server.setFailure(MVError.detail("Search failed", statusCode: 500))
        await store.loadMore()
        XCTAssertNotNil(store.moreFailure)
        XCTAssertNil(store.failure, "the top of the list stays as it was")
        XCTAssertFalse(store.isComplete)
        XCTAssertEqual(store.hits.count, 1)
        await server.setFailure(nil)
        await store.loadMore()
        XCTAssertEqual(store.hits.map(\.summary), ["Dentist", "Dentist again"])
        XCTAssertTrue(store.isComplete)

        await server.setFailure(URLError(.notConnectedToInternet))
        await store.submit("dentist")
        XCTAssertFalse(store.isComplete, "the saved months only")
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
        XCTAssertEqual(store.lengthText, "30 min")
        XCTAssertEqual(store.reminderText, "None")
        XCTAssertEqual(calendar.eventSettings?.defaultCalendarId, CalendarFixture.work)
        let defaults = calendar.newEventDefaults
        XCTAssertEqual(defaults.lengthMinutes, 30)
    }

    /// The default calendar the person sets is where the next new event on this phone goes, also
    /// on a phone whose last event went elsewhere; a calendar picked for an event after that is
    /// kept for the next one again, until the setting changes, here or on the web.
    func testTheDefaultCalendarSetIsWhereTheNextNewEventGoesOnAPhoneThatUsedAnother() async {
        let server = SettingsServer()
        let calendar = await calendarStore()
        let store = MVCalendarSettingsStore(calendarStore: calendar, backend: server)
        await store.load()
        calendar.calendarPicked(CalendarFixture.personal)
        XCTAssertEqual(calendar.newEventDefaults.calendar?.id, CalendarFixture.personal)

        await store.setCalendar(CalendarFixture.calendars()[1])
        XCTAssertEqual(calendar.newEventDefaults.calendar?.id, CalendarFixture.work, "the setting just changed wins")

        calendar.calendarPicked(CalendarFixture.personal)
        XCTAssertEqual(calendar.newEventDefaults.calendar?.id, CalendarFixture.personal, "a later pick is kept")

        // The settings read again as they were: the pick stays. Another field changed: it stays.
        let readAgain = MVCalendarSettings(
            defaultEventDurationMinutes: 45, defaultCalendarId: CalendarFixture.work, defaultReminderMinutes: 15)
        calendar.takeEventSettings(readAgain)
        XCTAssertEqual(calendar.newEventDefaults.calendar?.id, CalendarFixture.personal)
        // The default calendar changed on the web: it outranks the pick.
        calendar.takeEventSettings(
            MVCalendarSettings(
                defaultEventDurationMinutes: 45, defaultCalendarId: CalendarFixture.hidden, defaultReminderMinutes: 15))
        XCTAssertEqual(calendar.newEventDefaults.calendar?.id, CalendarFixture.hidden)
    }

    /// The settings row names where new events go on this phone, the answer the calendars sheet
    /// and the quick sheet read; while the phone's last pick outranks the setting the row says so,
    /// and picking the setting's own calendar takes the phone back to it without a write.
    func testTheRowSaysWhereNewEventsGoAndPickingTheDefaultTakesThePhoneBack() async {
        let server = SettingsServer()
        let calendar = await calendarStore()
        let store = MVCalendarSettingsStore(calendarStore: calendar, backend: server)
        await store.load()
        XCTAssertNil(store.lastPickNote)

        calendar.calendarPicked(CalendarFixture.work)
        XCTAssertEqual(store.calendar?.id, CalendarFixture.work)
        XCTAssertEqual(store.calendar?.id, calendar.newEventDefaults.calendar?.id)
        XCTAssertEqual(store.lastPickNote?.contains("Your default is Personal"), true)

        await store.setCalendar(CalendarFixture.calendars()[0])
        let written = await server.updates
        XCTAssertTrue(written.isEmpty, "the setting already names it")
        XCTAssertEqual(store.calendar?.id, CalendarFixture.personal)
        XCTAssertEqual(calendar.newEventDefaults.calendar?.id, CalendarFixture.personal)
        XCTAssertNil(store.lastPickNote)
    }

    /// A refused change puts the value back and says which value stays.
    func testARefusedChangeKeepsTheOldValueAndSaysWhich() async {
        let server = SettingsServer()
        let calendar = await calendarStore()
        let store = MVCalendarSettingsStore(calendarStore: calendar, backend: server)
        await store.load()
        await server.setRefusal(MVError.detail("Settings are read-only", statusCode: 403))
        await store.setLength(90)
        XCTAssertEqual(store.lengthText, "1 h")
        XCTAssertEqual(store.failure?.contains("Settings are read-only"), true)
        XCTAssertEqual(store.failure?.contains("The length stays 1 h."), true)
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
