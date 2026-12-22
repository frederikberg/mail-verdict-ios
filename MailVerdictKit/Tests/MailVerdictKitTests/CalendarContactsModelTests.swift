import XCTest

@testable import MailVerdictKit

/// What the calendar and contacts request bodies put on the wire, which `ContractTests` cannot
/// see (it checks the schema's keys and that responses decode, never what an encoder writes).
final class CalendarContactsModelTests: XCTestCase {

    private func json<T: Encodable>(_ value: T) throws -> [String: Any] {
        let data = try JSONEncoder.mvDefault.encode(value)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: Event bodies

    func testACreateKeepsTheWallClockTextItWasGiven() throws {
        let body = try json(
            EventCreateRequest(
                calendarId: UUID(), summary: "Dentist", dtstart: "2026-12-24T15:00:00", dtend: "2026-12-24T15:45:00",
                tz: "Europe/Berlin"))
        XCTAssertEqual(body["dtstart"] as? String, "2026-12-24T15:00:00")
        XCTAssertEqual(body["tz"] as? String, "Europe/Berlin")
        XCTAssertEqual(body["all_day"] as? Bool, false)
        XCTAssertNil(body["rrule"])
    }

    func testAnEditSendsOnlyWhatChanged() throws {
        let body = try json(EventUpdateRequest(summary: "Moved"))
        XCTAssertEqual(Set(body.keys), ["summary"])
    }

    /// The server leaves a `nil` alone and reads `""` as "remove the repeat" and `[]` as "no
    /// reminders", so a clear must reach the wire as exactly that and not be dropped.
    func testAClearTravelsAsAnEmptyValueNotAnOmittedKey() throws {
        let body = try json(EventUpdateRequest(rrule: "", reminders: [], url: ""))
        XCTAssertEqual(body["rrule"] as? String, "")
        XCTAssertEqual((body["reminders"] as? [Any])?.count, 0)
        XCTAssertEqual(body["url"] as? String, "")
    }

    func testAnOccurrenceDeleteNamesItsScopeAndOccurrence() throws {
        let body = try json(EventDeleteRequest(scope: .this, recurrenceId: "20261221T090000Z"))
        XCTAssertEqual(body["scope"] as? String, "this")
        XCTAssertEqual(body["recurrence_id"] as? String, "20261221T090000Z")
    }

    // MARK: Three-state PATCH fields

    /// `PATCH /api/calendars/{id}` reads its body with `exclude_unset`: absent leaves a field,
    /// `null` clears it. A synthesized encoding writes neither `null` nor tells them apart.
    func testACalendarPatchTellsLeavingFromClearingFromSetting() throws {
        let body = try json(
            CalendarUpdateRequest(
                colorOverride: .some(nil), isVisible: false, defaultReminderMinutes: .some(.some(30))))
        XCTAssertTrue(body["color_override"] is NSNull)
        XCTAssertEqual(body["is_visible"] as? Bool, false)
        XCTAssertEqual(body["default_reminder_minutes"] as? Int, 30)
        XCTAssertNil(body["identity_id"])
        XCTAssertNil(body["reminders_enabled"])
        XCTAssertNil(body["notify_reminders"])
    }

    /// `null` puts "Reminders from this calendar" back on the server's default; it must reach the
    /// wire as `null`, not be dropped as "leave it".
    func testACalendarPatchCanPutItsRemindersSwitchBackOnTheDefault() throws {
        XCTAssertTrue(try json(CalendarUpdateRequest(notifyReminders: .some(nil)))["notify_reminders"] is NSNull)
        XCTAssertEqual(try json(CalendarUpdateRequest(notifyReminders: false))["notify_reminders"] as? Bool, false)
    }

    func testTheCalendarSettingsPutNestsItsKeysUnderDataAndCanClearTheDefaultCalendar() throws {
        let body = try json(MVCalendarSettingsUpdate(defaultCalendarId: .some(nil), defaultReminderMinutes: .some(10)))
        let data = try XCTUnwrap(body["data"] as? [String: Any])
        XCTAssertTrue(data["default_calendar_id"] is NSNull)
        XCTAssertEqual(data["default_reminder_minutes"] as? Int, 10)
        XCTAssertNil(data["default_event_duration_minutes"])
    }

    /// The server requires the key even for an identity that receives nothing.
    func testALinkRowAlwaysWritesItsInvitationCalendar() throws {
        let body = try json(CalendarLinkRowIn(identityId: UUID(), calendarIds: [], receivesInvitationsCalendarId: nil))
        XCTAssertTrue(body["receives_invitations_calendar_id"] is NSNull)
    }

    // MARK: Reaching the areas

    func testTheAreasAreOffInThisBuild() {
        XCTAssertFalse(MVCalendarContactsGate.isOn)
    }

    func testTheAreasNeedTheSwitchTheServerAndACalendarServer() {
        func reachable(_ switchIsOn: Bool, _ server: Bool, _ calendarServer: Bool) -> Bool {
            MVCalendarContactsGate.areasAreReachable(
                switchIsOn: switchIsOn, serverSupportsAreas: server, hasCalendarServer: calendarServer)
        }
        XCTAssertTrue(reachable(true, true, true))
        XCTAssertFalse(reachable(false, true, true))
        XCTAssertFalse(reachable(true, false, true))
        XCTAssertFalse(reachable(true, true, false))
    }

    func testASavedPathNeverRestoresADestinationOfAnAreaThatIsOff() {
        let routes: [Route] = [
            .settings, .calendar,
            .calendarEvent(MVEventKey(objectId: UUID().uuidString.lowercased(), recurrenceId: nil)),
        ]
        XCTAssertEqual(MVPersistedPath.sanitizedForColdLaunch(routes, areasAreReachable: false), [.settings])
        XCTAssertEqual(MVPersistedPath.sanitizedForColdLaunch(routes, areasAreReachable: true), routes)
    }

    func testEveryAreaRouteSurvivesAPathRoundTrip() throws {
        let routes: [Route] = [
            .calendar,
            .calendarEvent(MVEventKey(objectId: UUID().uuidString.lowercased(), recurrenceId: "20261221T090000Z")),
            .calendarInvitations, .calendarSearch, .calendarSettings, .calendarPage(UUID()), .calendarSetup,
            .contacts, .person(.contact(UUID())), .person(.address(email: "ada@example.org", name: nil)),
            .addressBooks,
        ]
        XCTAssertTrue(routes.allSatisfy(\.isCalendarOrContacts))
        let decoded = try JSONDecoder().decode([Route].self, from: try JSONEncoder().encode(routes))
        XCTAssertEqual(decoded, routes)
        XCTAssertFalse(Route.orders.isCalendarOrContacts)
    }
}
