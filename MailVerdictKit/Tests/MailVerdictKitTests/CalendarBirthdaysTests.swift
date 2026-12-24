import XCTest

@testable import MailVerdictKit

@MainActor
final class CalendarBirthdaysTests: XCTestCase {
    private func contact(_ n: Int, _ given: String, _ birthday: String?) -> ContactResponse {
        ContactResponse(
            id: CalendarFixture.id(n), addressbookId: CalendarFixture.id(500), addressbookName: "Personal",
            readOnly: false, summary: "\(given) Neumann", birthday: birthday,
            name: ContactNameIO(given: given, family: "Neumann"))
    }

    private func entry(_ entries: [MVBirthdayEntry], _ n: Int, _ year: Int) -> MVBirthdayEntry? {
        entries.first { $0.contactId == CalendarFixture.id(n) && $0.day.year == year }
    }

    func testTheAgeIsSaidOnlyWhenTheYearOfBirthIsKnown() async {
        let entries = MVBirthdayCalendar.entries(
            [
                contact(1, "Clara", "1992-12-21"),
                contact(2, "Felix", "--12-25"),
                // The phone's own address book writes 1604 for "no year".
                contact(3, "Jonas", "1604-12-23"),
            ], years: 2026...2026)
        XCTAssertEqual(entry(entries, 1, 2026)?.age, "turns 34")
        XCTAssertEqual(entry(entries, 1, 2026)?.title, "Clara Neumann’s birthday")
        XCTAssertEqual(entry(entries, 1, 2026)?.day, CalendarFixture.day("2026-12-21"))
        XCTAssertNotNil(entry(entries, 2, 2026))
        XCTAssertNil(entry(entries, 2, 2026)?.age)
        XCTAssertNotNil(entry(entries, 3, 2026))
        XCTAssertNil(entry(entries, 3, 2026)?.age)
    }

    func testTheTwentyNinthOfFebruaryFallsOnTheTwentyEighthInAYearWithoutIt() async {
        let entries = MVBirthdayCalendar.entries([contact(1, "Lea", "2000-02-29")], years: 2027...2028)
        XCTAssertEqual(entry(entries, 1, 2027)?.day, CalendarFixture.day("2027-02-28"))
        XCTAssertEqual(entry(entries, 1, 2028)?.day, CalendarFixture.day("2028-02-29"))
        XCTAssertEqual(entry(entries, 1, 2028)?.age, "turns 28")
    }

    func testNothingIsDrawnBeforeTheYearOfBirthAndNoAgeOnTheDayOfBirth() async {
        let entries = MVBirthdayCalendar.entries([contact(1, "Mia", "2026-03-01")], years: 2025...2027)
        XCTAssertNil(entry(entries, 1, 2025))
        XCTAssertNil(entry(entries, 1, 2026)?.age)
        XCTAssertEqual(entry(entries, 1, 2027)?.age, "turns 1")
    }

    func testABirthdayIsAFreeAllDayRowThatOpensThePersonAndHidesWithItsCircle() async throws {
        let server = FakeCalendarServer(
            events: CalendarFixture.standardEvents(), calendars: CalendarFixture.calendars(),
            timeZone: CalendarFixture.berlin)
        let store = MVCalendarStore(
            backend: server, storage: MVMemoryCalendarStorage(), clock: CalendarFixture.clock,
            now: { CalendarFixture.now }, saveDelay: .milliseconds(1))
        await store.load()
        await store.settle()
        store.setBirthdays(from: [contact(1, "Clara", "1992-12-21")])

        func birthdayRow() -> MVCalendarEventRow? {
            store.rows.lazy.compactMap { row -> MVCalendarEventRow? in
                if case .event(let event) = row, event.title == "Clara Neumann’s birthday" { return event }
                return nil
            }.first
        }
        let row = try XCTUnwrap(birthdayRow())
        XCTAssertEqual(row.day, CalendarFixture.day("2026-12-21"))
        XCTAssertEqual(row.timeTop, "all-day")
        XCTAssertEqual(row.bar, .thin, "marked Free: drawn the way a Free event is")
        XCTAssertTrue(row.isRegularWeight)
        XCTAssertEqual(row.detail, "turns 34")
        XCTAssertEqual(store.destination(for: row.key), .person(.contact(CalendarFixture.id(1))))
        let day = CalendarFixture.day("2026-12-21")
        XCTAssertEqual(store.birthdaysByDay[day]?.map(\.title), ["Clara Neumann’s birthday"])
        let stripDay = store.strip.week(containing: day).days.first { $0.day == day }
        XCTAssertEqual(stripDay?.birthdays.map(\.key), [row.key], "the strip's cake")
        XCTAssertEqual(stripDay?.dots.contains(MVBirthdayCalendar.colorHex), false, "a cake, not a dot as well")
        XCTAssertEqual(store.dayState(day), .events, "a day with only a birthday is not free")

        store.showsBirthdays = false
        XCTAssertNil(birthdayRow())
        XCTAssertNil(store.birthdaysByDay[day])
        XCTAssertEqual(store.strip.week(containing: day).days.first { $0.day == day }?.birthdays, [])
    }

    func testAnEventsRowStillOpensTheEventsPage() async {
        let key = MVEventKey(objectId: CalendarFixture.id(3).uuidString.lowercased(), recurrenceId: nil)
        let store = MVCalendarStore(
            backend: FakeCalendarServer(events: [], calendars: [], timeZone: CalendarFixture.berlin),
            storage: MVMemoryCalendarStorage(), clock: CalendarFixture.clock, now: { CalendarFixture.now })
        XCTAssertEqual(store.destination(for: key), .calendarEvent(key))
    }
}
