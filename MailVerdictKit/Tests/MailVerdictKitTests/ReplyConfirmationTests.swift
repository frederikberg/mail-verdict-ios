import XCTest

@testable import MailVerdictKit

final class ReplyConfirmationTests: XCTestCase {
    private let calendarId = UUID()
    private let identityId = UUID()
    private let messageId = UUID()
    private let objectId = UUID()

    private func event(
        organizer: EventOrganizer? = EventOrganizer(email: "org@example.org", cn: "Olga Organizer"),
        partstat: MVPartstat? = .needsAction, ownReply: OwnReply? = nil, recurring: Bool = false
    ) -> EventInstance {
        EventInstance(
            objectId: objectId, recurrenceId: nil, calendarId: calendarId, uid: "u", summary: "Kickoff",
            dtstart: Date(timeIntervalSince1970: 1_704_099_600), dtend: Date(timeIntervalSince1970: 1_704_105_000),
            tz: nil, allDay: false, location: nil, description: nil, status: .confirmed, sequence: 0, rrule: nil,
            organizer: organizer, partstat: partstat, isRecurring: recurring, isException: false, pending: false,
            syncError: nil, ownReply: ownReply, sourceMessageId: nil, readOnly: false, transparency: .opaque)
    }

    private func reply(_ partstat: MVPartstat, status: String = "sent") -> OwnReply {
        OwnReply(partstat: partstat, outboxId: UUID(), outboxStatus: status, error: nil, updatedAt: Date())
    }

    private var invitation: Invitation {
        Invitation(
            messageId: messageId, method: .request, status: .imported, uid: "u", summary: "Kickoff",
            dtstart: Date(timeIntervalSince1970: 1_704_099_600), dtend: Date(timeIntervalSince1970: 1_704_105_000),
            allDay: false, location: nil, organizer: EventOrganizer(email: "org@example.org", cn: nil), attendees: [],
            ownAddress: "me@example.org", sequence: 0, calendarId: calendarId, calendarName: nil, objectId: objectId,
            error: nil, ownReply: nil, fromAddr: "org@example.org")
    }

    private var calendar: MVCalendar {
        MVCalendar(
            id: calendarId, davAccountId: UUID(), davAccountName: "a", displayName: "Personal", color: "#22c55e",
            colorOverride: nil, isVisible: true, isEnabled: true, readOnly: false, identityId: identityId,
            intake: .none, holdsEvents: true, syncError: nil, initialSyncDone: true, totalCount: 0,
            defaultReminderMinutes: nil, remindersEnabled: nil, resolvedDefaultReminderMinutes: nil)
    }

    private var identity: IdentityResponse {
        IdentityResponse(
            id: identityId, accountId: UUID(), address: "me@example.org", displayName: nil, isDefault: true,
            createdAt: Date())
    }

    private func model(_ event: EventInstance, comment: String = "", busy: InvitationCardModel.BusyControl? = nil)
        -> InvitationCardModel
    {
        InvitationCardModel(
            invitation: invitation, calendars: [calendar], identities: [identity], event: event, comment: comment,
            busy: busy)
    }

    func testTheConfirmationNamesRecipientSenderSubjectAndTheExactText() throws {
        let confirmation = try XCTUnwrap(
            model(event(), comment: "  Running late \n").confirmation(for: .tentative))
        XCTAssertEqual(confirmation.title, "Answer tentatively to “Kickoff”?")
        XCTAssertEqual(confirmation.recipient, "Olga Organizer <org@example.org>")
        XCTAssertEqual(confirmation.subject, "Tentative: Kickoff")
        XCTAssertEqual(confirmation.text, "me@example.org has tentative the invitation.\n\nRunning late")
        XCTAssertEqual(
            confirmation.routing, "Your answer is mailed to Olga Organizer <org@example.org> from me@example.org.")
    }

    func testAnEmptyNoteLeavesOutItsParagraphAndASeriesSaysSo() throws {
        let confirmation = try XCTUnwrap(model(event(recurring: true)).confirmation(for: .accepted))
        XCTAssertEqual(confirmation.text, "me@example.org has accepted the invitation.")
        XCTAssertTrue(confirmation.routing.hasSuffix(", and answers every occurrence of the series."))
        XCTAssertEqual(confirmation.title, "Accept “Kickoff”?")
    }

    func testTheNoteTypedInTheSheetOverridesTheStoredOne() throws {
        let confirmation = try XCTUnwrap(model(event(), comment: "old").confirmation(for: .declined, comment: "new"))
        XCTAssertEqual(confirmation.text, "me@example.org has declined the invitation.\n\nnew")
    }

    func testNobodyToTellMeansNothingToConfirm() {
        XCTAssertNil(model(event(organizer: nil)).confirmation(for: .accepted))
        let noIdentity = InvitationCardModel(invitation: invitation, calendars: [calendar], event: event())
        XCTAssertNil(noIdentity.confirmation(for: .accepted))
    }

    func testAnAnswerRecordedAfterTheLastMailedReplyReadsNotSent() {
        let silent = model(event(partstat: .declined, ownReply: reply(.accepted)))
        XCTAssertTrue(silent.answeredSilently)
        XCTAssertNil(silent.ownReply)
        let html = InvitationCardBuilder.html(for: silent)
        XCTAssertTrue(html.contains("Not sent to the organizer"))
        XCTAssertFalse(html.contains("Reply sent"))
    }

    func testAMailedAnswerReadsSentAndNeverNotSent() {
        let sent = model(event(partstat: .accepted, ownReply: reply(.accepted)))
        XCTAssertFalse(sent.answeredSilently)
        let html = InvitationCardBuilder.html(for: sent)
        XCTAssertTrue(html.contains("Reply sent"))
        XCTAssertFalse(html.contains("Not sent to the organizer"))
    }

    func testWhileAnAnswerIsInFlightTheOldReplyDoesNotSpeakForIt() {
        let inFlight = model(event(partstat: .declined, ownReply: reply(.accepted)), busy: .responding(.declined))
        XCTAssertFalse(inFlight.answeredSilently)
    }

    func testAnAnswerNeverMailedFromHereHasNothingToContradict() {
        XCTAssertFalse(model(event(partstat: .declined, ownReply: nil)).answeredSilently)
    }
}

@MainActor
final class InvitationStoreReplyTests: XCTestCase {
    private let messageId = UUID()
    private let objectId = UUID()
    private let calendarId = UUID()
    private let identityId = UUID()
    private let respondPath = "POST /api/calendar/events"

    override func setUp() async throws {
        ReaderRouteStub.reset()
    }

    private func eventJSON(partstat: String, organizer: Bool) -> String {
        let org = organizer ? #"{"email":"org@example.org","cn":null}"# : "null"
        return """
            {"object_id":"\(objectId)","recurrence_id":null,"calendar_id":"\(calendarId)","uid":"u",
            "summary":"Kickoff","dtstart":"2024-01-01T09:00:00Z","dtend":"2024-01-01T10:00:00Z","tz":null,
            "all_day":false,"location":null,"description":null,"status":"confirmed","sequence":0,"rrule":null,
            "organizer":\(org),"attendees":[],"partstat":"\(partstat)","is_recurring":false,"is_exception":false,
            "pending":false,"sync_error":null,"own_reply":null,"source_message_id":null,"read_only":false,
            "reminders":[],"transparency":"opaque"}
            """
    }

    private func loadedStore(organizer: Bool, calendarReadOnly: Bool = false) async throws -> InvitationStore {
        let invitation = Invitation(
            messageId: messageId, method: .request, status: .imported, uid: "u", summary: "Kickoff",
            dtstart: Date(timeIntervalSince1970: 1_704_099_600), dtend: Date(timeIntervalSince1970: 1_704_105_000),
            allDay: false, location: nil, organizer: nil, attendees: [], ownAddress: "me@example.org", sequence: 0,
            calendarId: calendarId, calendarName: nil, objectId: objectId, error: nil, ownReply: nil, fromAddr: nil)
        let calendar = MVCalendar(
            id: calendarId, davAccountId: UUID(), davAccountName: "a", displayName: "Personal", color: "#22c55e",
            colorOverride: nil, isVisible: true, isEnabled: true, readOnly: calendarReadOnly,
            identityId: identityId, intake: .none, holdsEvents: true, syncError: nil, initialSyncDone: true,
            totalCount: 0, defaultReminderMinutes: nil, remindersEnabled: nil, resolvedDefaultReminderMinutes: nil)
        let identity = IdentityResponse(
            id: identityId, accountId: UUID(), address: "me@example.org", displayName: nil, isDefault: true,
            createdAt: Date())
        ReaderRouteStub.route("GET", "/api/calendar/invitations/\(messageId)", json: invitation)
        ReaderRouteStub.route("GET", "/api/calendars", json: [calendar])
        ReaderRouteStub.route("GET", "/api/identities", json: [identity])
        let body = Data(eventJSON(partstat: "needs-action", organizer: organizer).utf8)
        ReaderRouteStub.route("GET", "/api/calendar/events/\(objectId)", body: body)
        ReaderRouteStub.route("POST", "/api/calendar/events/\(objectId)/respond", body: body)
        let api = MVApiClient(
            requestFactory: try MVRequestFactory(
                baseURL: "https://mail.example", deviceName: "Test iPhone", authProvider: { .none }),
            urlSession: ReaderRouteStub.makeSession())
        let store = InvitationStore(messageId: messageId, api: api, lookups: ReaderLookups(api: api))
        await store.load()
        return store
    }

    private func sentBody() throws -> [String: Any] {
        let data = try XCTUnwrap(ReaderRouteStub.recordedBody("POST", "/api/calendar/events/\(objectId)/respond"))
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// A tap on a stale link, or any other caller, still cannot write to a read-only calendar.
    func testNothingIsSentForAnEventOfAReadOnlyCalendar() async throws {
        let store = try await loadedStore(organizer: true, calendarReadOnly: true)

        let failure = await store.respond(.accepted)

        XCTAssertNil(failure)
        XCTAssertNil(ReaderRouteStub.recordedBody("POST", "/api/calendar/events/\(objectId)/respond"))
    }

    func testDontSendAnswersWithoutAMail() async throws {
        let store = try await loadedStore(organizer: true)
        XCTAssertNotNil(store.confirmation(for: .declined))
        let failure = await store.respond(.declined, sendReply: false)
        XCTAssertNil(failure)
        let body = try sentBody()
        XCTAssertEqual(body["send_reply"] as? Bool, false)
        XCTAssertEqual(body["partstat"] as? String, "declined")
    }

    func testSendReplyAnswersAndCarriesTheNote() async throws {
        let store = try await loadedStore(organizer: true)
        store.setComment("See you there")
        let failure = await store.respond(.accepted)
        XCTAssertNil(failure)
        let body = try sentBody()
        XCTAssertEqual(body["send_reply"] as? Bool, true)
        XCTAssertEqual(body["comment"] as? String, "See you there")
    }

    func testAnEventWithoutAnOrganizerAsksNothing() async throws {
        let store = try await loadedStore(organizer: false)
        XCTAssertNil(store.confirmation(for: .accepted))
    }
}
