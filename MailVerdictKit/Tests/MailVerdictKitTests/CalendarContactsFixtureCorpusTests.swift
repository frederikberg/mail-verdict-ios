import XCTest

@testable import MailVerdictKit

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

#if DEBUG

    /// The fixture set answers every call of both areas, and what it answers is today-centred.
    final class CalendarContactsFixtureCorpusTests: XCTestCase {

        override func tearDown() {
            MVFixtureURLProtocol.resetToDefaults()
            super.tearDown()
        }

        private func makeClient() throws -> MVApiClient {
            let configuration = URLSessionConfiguration.ephemeral
            MVFixtureURLProtocol.installIfEnabled(in: configuration, enabled: true)
            let factory = try MVRequestFactory(
                baseURL: "https://fixture.invalid", deviceName: "Test iPhone", authProvider: { .none })
            return MVApiClient(requestFactory: factory, urlSession: URLSession(configuration: configuration))
        }

        /// Every client call the two areas have, against the table: a call with no route is a
        /// miss, and a body that does not decode throws.
        func testEveryCallOfBothAreasIsAnsweredAndDecodes() async throws {
            let now = Date()
            CalendarContactsFixtureCorpus.register(now: now)
            let client = try makeClient()
            let corpus = CalendarContactsFixtureCorpus.make(now: now)
            let event = try XCTUnwrap(corpus.events.first)
            let contact = try XCTUnwrap(corpus.contacts.first)
            let calendarId = try XCTUnwrap(corpus.calendars.first).id
            let serverId = try XCTUnwrap(corpus.davAccounts.first).id
            let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))

            let list = try await client.listEvents(year: 2026, month: 12, timeZone: utc)
            XCTAssertEqual(list.events.count, corpus.events.count)
            _ = try await client.getEvent(objectId: event.objectId)
            _ = try await client.createEvent(
                EventCreateRequest(
                    calendarId: calendarId, summary: "x", dtstart: "2026-12-24T15:00:00", dtend: "2026-12-24T16:00:00"))
            _ = try await client.updateEvent(objectId: event.objectId, EventUpdateRequest(summary: "y"))
            try await client.deleteEvent(objectId: event.objectId)
            _ = try await client.respondToEvent(
                objectId: event.objectId, RespondRequest(identityId: UUID(), partstat: .accepted))

            let listCalendars = try await client.listCalendars()
            XCTAssertFalse(listCalendars.isEmpty)
            _ = try await client.createCalendar(CalendarCreateRequest(davAccountId: serverId, displayName: "x"))
            _ = try await client.updateCalendar(id: calendarId, CalendarUpdateRequest(isVisible: false))
            try await client.deleteCalendar(id: calendarId, confirmEventCount: 0)
            let links = try await client.getCalendarLinks()
            _ = try await client.putCalendarLinks(
                CalendarLinksUpdateRequest(baseRevision: links.baseRevision, rows: []))
            _ = try await client.getCalendarSettings()
            _ = try await client.updateCalendarSettings(MVCalendarSettingsUpdate(defaultReminderMinutes: .some(nil)))

            let listDavAccounts = try await client.listDavAccounts()
            XCTAssertFalse(listDavAccounts.isEmpty)
            _ = try await client.getDavAccount(id: serverId)
            _ = try await client.createDavAccount(
                DavAccountCreateRequest(
                    name: "x", discoveryUrl: "https://dav.example.org/", username: "u", password: "p"))
            _ = try await client.updateDavAccount(id: serverId, DavAccountUpdateRequest(isActive: true))
            _ = try await client.syncDavAccount(id: serverId)
            try await client.deleteDavAccount(id: serverId)

            let contacts = try await client.listContacts()
            XCTAssertEqual(contacts.contacts.count, corpus.contacts.count)
            let listContactGroups = try await client.listContactGroups().groups
            XCTAssertFalse(listContactGroups.isEmpty)
            let resolved = try await client.resolveContact(email: "ada@example.org")
            XCTAssertNil(resolved)
            _ = try await client.getContact(id: contact.id)
            _ = try await client.createContact(
                ContactCreateRequest(addressbookId: contact.addressbookId, summary: "x", emails: []))
            _ = try await client.updateContact(id: contact.id, ContactUpdateRequest(notes: "y"))
            try await client.deleteContact(id: contact.id)
            let listAddressbooks = try await client.listAddressbooks()
            XCTAssertFalse(listAddressbooks.isEmpty)
            _ = try await client.createAddressbook(AddressbookCreateRequest(davAccountId: serverId, displayName: "x"))

            XCTAssertEqual(MVFixtureURLProtocol.misses, [])
        }

        /// A series' occurrences share one object: a list of instances, and the merge of two month
        /// windows that both return a multi-day event, is keyed by object and occurrence together.
        func testOccurrencesOfOneSeriesHaveDifferentIdentities() {
            let corpus = CalendarContactsFixtureCorpus.make()
            let standups = corpus.events.filter { $0.objectId == CalendarContactsFixtureCorpus.standupObjectId }
            XCTAssertGreaterThan(standups.count, 3)
            XCTAssertEqual(Set(standups.map(\.id)).count, standups.count)
        }

        func testTheSetIsCentredOnTheMomentItIsBuiltFor() throws {
            let calendar = Calendar(identifier: .gregorian)
            for hour in [0, 9, 23] {
                let now = calendar.date(from: DateComponents(year: 2027, month: 3, day: 3, hour: hour, minute: 40))!
                let corpus = CalendarContactsFixtureCorpus.make(now: now, calendar: calendar)
                let running = try XCTUnwrap(
                    corpus.events.first { $0.objectId == CalendarContactsFixtureCorpus.runningObjectId })
                XCTAssertTrue(running.dtstart < now && now < running.dtend)
                let waiting = corpus.events.first { $0.objectId == CalendarContactsFixtureCorpus.invitationObjectId }
                XCTAssertEqual(waiting?.partstat, .needsAction)
                let clara = corpus.contacts.first { $0.id == CalendarContactsFixtureCorpus.claraContactId }
                let birthday = clara?.birthday ?? ""
                XCTAssertTrue(birthday.hasSuffix("-03-03"), birthday)
            }
        }

        /// A cancelled event of a read-only calendar, free time, a series, an all-day span, a write
        /// that is not confirmed and one the server replaced: the states the event screens draw.
        func testTheSetHoldsTheStatesTheScreensDraw() {
            let corpus = CalendarContactsFixtureCorpus.make()
            let events = corpus.events
            // Made in another zone whatever the phone's is, so its page always shows a second time.
            XCTAssertTrue(
                events.contains { event in
                    let zone = event.tz.flatMap(TimeZone.init(identifier:))
                    return event.status == .cancelled && event.readOnly
                        && zone?.secondsFromGMT(for: event.dtstart)
                            != TimeZone.current.secondsFromGMT(for: event.dtstart)
                })
            XCTAssertTrue(events.contains { $0.transparency == .transparent })
            XCTAssertTrue(events.contains { $0.allDay && $0.dtend.timeIntervalSince($0.dtstart) > 86_400 })
            XCTAssertTrue(events.contains { $0.pending })
            XCTAssertTrue(events.contains { $0.syncError != nil })
            XCTAssertTrue(events.contains { $0.partstat == .declined })
            XCTAssertTrue(corpus.calendars.contains { $0.readOnly })
            XCTAssertTrue(corpus.contacts.contains { $0.readOnly })
            XCTAssertTrue(corpus.groups.contains { $0.isGroupCard })
        }
    }

#endif
