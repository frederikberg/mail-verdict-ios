import XCTest

@testable import MailVerdictKit

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// The requests the calendar and contacts calls build: which query a month list sends, what a
/// delete carries, and how a `null` answer reads.
final class CalendarContactsApiTests: XCTestCase {

    override func tearDown() {
        MVStubURLProtocol.reset()
        super.tearDown()
    }

    private func makeClient() throws -> MVApiClient {
        let factory = try MVRequestFactory(
            baseURL: "https://mail.example.com", deviceName: "Test iPhone", authProvider: { .none })
        return MVApiClient(requestFactory: factory, urlSession: MVStubURLProtocol.makeSession())
    }

    private func answer(_ body: String, status: Int = 200) {
        MVStubURLProtocol.stub = .init(statusCode: status, headers: [:], body: Data(body.utf8))
    }

    private func queryValue(_ name: String) throws -> String? {
        let url = try XCTUnwrap(MVStubURLProtocol.capturedRequest?.url)
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    /// The server cuts a month at midnight of the zone it is told, UTC without one.
    func testAMonthListNamesItsMonthAndTheDeviceTimeZone() async throws {
        answer(#"{"events":[],"truncated":false}"#)
        let berlin = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let calendarId = UUID()

        _ = try await makeClient().listEvents(year: 2026, month: 3, calendarIds: [calendarId], timeZone: berlin)

        XCTAssertEqual(MVStubURLProtocol.capturedRequest?.url?.path, "/api/calendar/events")
        XCTAssertEqual(try queryValue("month"), "2026-03")
        XCTAssertEqual(try queryValue("tz"), "Europe/Berlin")
        XCTAssertEqual(try queryValue("calendars"), calendarId.uuidString)
    }

    func testAMonthListWithoutACalendarSetAsksForEveryEnabledCalendar() async throws {
        answer(#"{"events":[]}"#)
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))

        let list = try await makeClient().listEvents(year: 2026, month: 12, timeZone: utc)

        XCTAssertNil(try queryValue("calendars"))
        XCTAssertFalse(list.truncated)
    }

    /// Three months are one request from the first day of the first to the first day after the
    /// last, never a month at a time; the server cannot say which month it did not finish, so an
    /// unfinished answer marks all three.
    func testAThreeMonthRangeIsOneDayRangeRequest() async throws {
        answer(#"{"events":[],"truncated":true}"#)
        let berlin = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let december = MVCalendarMonth(year: 2026, month: 12)

        let range = try await makeClient().events(
            from: december, through: december.adding(months: 2), timeZone: berlin)

        XCTAssertEqual(MVStubURLProtocol.capturedRequests.count, 1)
        XCTAssertNil(try queryValue("month"))
        XCTAssertEqual(try queryValue("start"), "2026-12-01")
        XCTAssertEqual(try queryValue("end"), "2027-03-01")
        XCTAssertEqual(try queryValue("tz"), "Europe/Berlin")
        XCTAssertEqual(
            range.truncatedMonths, [december, december.adding(months: 1), december.adding(months: 2)])
    }

    /// The server refuses a request over 100 days; whatever run of months the store asks for, no
    /// request may exceed it, and together they cover the run exactly once.
    func testNoRangeRequestSpansMoreDaysThanTheServerTakes() {
        let start = MVCalendarMonth(year: 2026, month: 1)
        for length in 0..<14 {
            let through = start.adding(months: length)
            let runs = MVApiClient.requestRuns(from: start, through: through)
            XCTAssertEqual(runs.first?.lowerBound, start)
            XCTAssertEqual(runs.last?.upperBound, through)
            for (index, run) in runs.enumerated() {
                let first = MVCalendarDay(year: run.lowerBound.year, month: run.lowerBound.month, day: 1)
                let next = run.upperBound.adding(months: 1)
                let days = MVCalendarDay(year: next.year, month: next.month, day: 1).days(since: first)
                XCTAssertLessThanOrEqual(days, MVApiClient.maxRangeDays, "\(run)")
                if index > 0 { XCTAssertEqual(runs[index - 1].upperBound.adding(months: 1), run.lowerBound) }
            }
        }
        XCTAssertEqual(MVApiClient.requestRuns(from: start, through: start.adding(months: 2)).count, 1)
    }

    /// An all-day reminder's firing time depends on the zone; the event's own read names the one
    /// the List reads in, so both agree on its id.
    func testReadingOneEventNamesTheZoneAndTheOccurrence() async throws {
        answer(Self.minimalEvent)
        let berlin = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))

        let event = try await makeClient().getEvent(
            objectId: UUID(), recurrenceId: "20261221T090000Z", timeZone: berlin)

        XCTAssertEqual(try queryValue("tz"), "Europe/Berlin")
        XCTAssertEqual(try queryValue("recurrence_id"), "20261221T090000Z")
        XCTAssertEqual(event.reminders.first?.id, "mvr-0123@20261221T084500Z")
        XCTAssertNotNil(event.reminders.first?.firesAt)
        XCTAssertTrue(event.reminds)
        XCTAssertEqual(event.url, "https://todo.example.com/t/1")
    }

    private static let minimalEvent = #"""
        {"object_id":"00000000-0000-4000-8000-000000000001","recurrence_id":"20261221T090000Z",
         "calendar_id":"00000000-0000-4000-8000-000000000002","uid":"u","summary":"Standup",
         "dtstart":"2026-12-21T09:00:00+00:00","dtend":"2026-12-21T09:15:00+00:00","tz":null,
         "all_day":false,"location":null,"description":null,"status":"confirmed","sequence":0,
         "rrule":"FREQ=DAILY","organizer":null,"attendees":[],"partstat":null,"is_recurring":true,
         "is_exception":false,"pending":false,"sync_error":null,"own_reply":null,
         "source_message_id":null,"read_only":false,"transparency":"opaque",
         "url":"https://todo.example.com/t/1","reminds":true,
         "reminders":[{"offset_minutes":-15,"at":null,"id":"mvr-0123@20261221T084500Z",
                       "fires_at":"2026-12-21T08:45:00+00:00"}]}
        """#

    func testDeletingOneOccurrenceSendsItsScopeAsTheBody() async throws {
        answer("", status: 204)

        let mailed = try await makeClient().deleteEvent(
            objectId: UUID(), EventDeleteRequest(scope: .this, recurrenceId: "20261221T090000Z"))
        XCTAssertNil(mailed, "a server answering without a body says nothing about mail")

        let request = try XCTUnwrap(MVStubURLProtocol.capturedRequest)
        XCTAssertEqual(request.httpMethod, "DELETE")
        let sent = try XCTUnwrap(request.httpBody ?? request.httpBodyStream.map(Self.readAll))
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: sent) as? [String: Any])
        XCTAssertEqual(body["scope"] as? String, "this")
    }

    func testADeleteAnswersWhoWasSentACancellation() async throws {
        answer(#"{"mailed":{"invited":[],"updated":[],"cancelled":["ben@example.com","ada@example.org"]}}"#)

        let mailed = try await makeClient().deleteEvent(objectId: UUID(), EventDeleteRequest(notify: true))

        XCTAssertEqual(mailed?.cancelled, ["ben@example.com", "ada@example.org"])
    }

    func testDeletingACalendarCarriesTheEventCountItConfirms() async throws {
        answer("", status: 204)

        try await makeClient().deleteCalendar(id: UUID(), confirmEventCount: 212)

        XCTAssertEqual(try queryValue("confirm_event_count"), "212")
    }

    func testResolvingAnAddressNobodyHasReadsAsNil() async throws {
        answer("null")

        let contact = try await makeClient().resolveContact(email: "nobody@example.org")

        XCTAssertNil(contact)
        XCTAssertEqual(try queryValue("email"), "nobody@example.org")
    }

    func testAContactPageAsksForItsGroupAndCursor() async throws {
        answer(#"{"contacts":[],"has_more":false,"next_cursor":null}"#)

        _ = try await makeClient().listContacts(
            addressbookId: nil, query: "ada", group: "category:Family", limit: 200, cursor: "MTAw")

        XCTAssertEqual(try queryValue("q"), "ada")
        XCTAssertEqual(try queryValue("group"), "category:Family")
        XCTAssertEqual(try queryValue("limit"), "200")
        XCTAssertEqual(try queryValue("cursor"), "MTAw")
        XCTAssertNil(try queryValue("addressbook_id"))
    }

    private static func readAll(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}
