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

    func testDeletingOneOccurrenceSendsItsScopeAsTheBody() async throws {
        answer("", status: 204)

        try await makeClient().deleteEvent(
            objectId: UUID(), EventDeleteRequest(scope: .this, recurrenceId: "20261221T090000Z"))

        let request = try XCTUnwrap(MVStubURLProtocol.capturedRequest)
        XCTAssertEqual(request.httpMethod, "DELETE")
        let sent = try XCTUnwrap(request.httpBody ?? request.httpBodyStream.map(Self.readAll))
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: sent) as? [String: Any])
        XCTAssertEqual(body["scope"] as? String, "this")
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
