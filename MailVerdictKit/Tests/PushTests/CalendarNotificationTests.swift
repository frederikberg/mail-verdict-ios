import Foundation
import MailVerdictKit
import PushEnvelope
import XCTest

@testable import Push

private let berlin = TimeZone(identifier: "Europe/Berlin")!
private let clock24 = PushBannerClock(timeZone: berlin, uses24Hour: true)

private func instant(_ text: String) -> Date { PushWireDate.parse(text)! }

private func openVector(_ name: String) throws -> PushPayload {
    let vector = try PushEnvelopeVectorTests.loadVector(name)
    return try PushEnvelope.openPayload(blob: vector.blob, key: vector.key, installationId: vector.installationId)
}

/// One event instance as the events API returns it, with only what the reminder code reads set.
private func event(
    objectId: UUID = UUID(), recurrenceId: String? = nil, uid: String = "uid-1", summary: String = "Dentist",
    start: String, end: String, allDay: Bool = false, location: String? = nil, url: String? = nil,
    reminders: [EventReminder], reminds: Bool = true, heldChange: MVHeldChange? = nil
) -> EventInstance {
    EventInstance(
        objectId: objectId, recurrenceId: recurrenceId, calendarId: UUID(), uid: uid, summary: summary,
        dtstart: instant(start), dtend: instant(end), tz: nil, allDay: allDay, location: location, description: nil,
        status: .confirmed, sequence: 0, rrule: nil, organizer: nil, partstat: nil, isRecurring: false,
        isException: false, pending: false, syncError: nil, ownReply: nil, sourceMessageId: nil, readOnly: false,
        reminders: reminders, transparency: .opaque, url: url, reminds: reminds, heldChange: heldChange)
}

private func reminder(_ id: String, firesAt: String, offset: Int = -15) -> EventReminder {
    EventReminder(offsetMinutes: offset, id: id, firesAt: instant(firesAt))
}

/// What a queued event sends; the reminder code never reads it.
private let wireTimes = CalendarTimeRules.allDay(
    first: MVCalendarDay(year: 2026, month: 12, day: 22), last: MVCalendarDay(year: 2026, month: 12, day: 22))

/// A reminder id of the server's shape at `time`, under one key.
private func rid(_ key: String, _ time: String) -> String {
    "mvr-\(key)@\(ReminderName.stamp(instant(time)))"
}

// MARK: - The push

final class CalendarPushPayloadTests: XCTestCase {

    func testTheReminderVectorCarriesItsOccurrenceFiringAndTheWithdrawnFiringsAfterTheAlerts() throws {
        let payload = try openVector("push_envelope_reminder_v1")
        let reminder = try XCTUnwrap(payload.reminder)
        XCTAssertEqual(reminder.reminderId, "mvr-dc1940549fe3a6590e14f85ab6b62b35@20261221T134500Z")
        XCTAssertEqual(reminder.firesAt, instant("2026-12-21T13:45:00Z"))
        XCTAssertEqual(reminder.objectId, "3f2b8c1e-5d4a-4e6f-9a7b-0c1d2e3f4a5b")
        XCTAssertEqual(reminder.uid, "dentist-2026-12-21@example.com")
        // An alert id withdraws a pushed banner; a reminder id the phone's own copy of that firing.
        XCTAssertEqual(payload.resolved, [UUID(uuidString: "19a8b7c6-d5e4-4f3a-8b2c-1d0e9f8a7b6c")!])
        XCTAssertEqual(payload.resolvedReminderIds, ["mvr-5617c642f9679b8eed555c9d5c6785a0@20261228T134500Z"])
    }

    func testTheInvitationVectorNamesItsEvent() throws {
        let invitation = try XCTUnwrap(try openVector("push_envelope_invitation_v1").invitationFacts)
        XCTAssertEqual(invitation.kind, .new)
        XCTAssertEqual(invitation.objectId, "7d4e1f2a-9b3c-4d5e-8f6a-1b2c3d4e5f60")
        XCTAssertEqual(invitation.overlap, "Dentist")
    }
}

// MARK: - Banner words

/// Every banner's words, printed so a reviewer can read them in the test log, and held to the
/// sentences the app promises.
final class CalendarBannerWordsTests: XCTestCase {

    private func say(_ title: String, _ body: String, file: StaticString = #filePath, line: UInt = #line) {
        print("BANNER | \(title) | \(body)")
    }

    func testTheRemindersBannerFromThePushIsTheEventTimeAndPlaceWithJoin() throws {
        let payload = try openVector("push_envelope_reminder_v1")
        let banner = PushBanner(payload: payload, clock: clock24, now: instant("2026-12-21T13:45:04Z"))
        say(banner.title, banner.body)
        XCTAssertEqual(banner.title, "Dentist")
        XCTAssertEqual(banner.body, "15:00 – 15:45 · Praxis Dr. Weber, Theaterstr. 12")
        XCTAssertEqual(banner.categoryIdentifier, PushNotificationKeys.reminderJoinCategory)
        XCTAssertEqual(banner.interruption, .timeSensitive)
        XCTAssertEqual(banner.userInfo[PushNotificationKeys.kind], PushNotificationKeys.reminderKind)
        XCTAssertEqual(banner.userInfo[PushNotificationKeys.alertId], "5c9e2b71-0a3d-4f8e-b6c1-7d2e4f6a8b90")
    }

    func testNoWordDependsOnTheDayTheBannerIsRead() {
        let train = ReminderFacts(
            reminderId: "mvr-a@20261222T071200Z", firesAt: instant("2026-12-22T07:12:00Z"), objectId: "o",
            recurrenceId: nil,
            uid: "u", summary: "Aachen Hbf → Utrecht Centraal", start: instant("2026-12-23T07:12:00Z"),
            end: instant("2026-12-23T09:47:00Z"), allDay: false, place: "Aachen Hbf", link: nil)
        let dayBefore = train.body(shownAt: train.firesAt, clock: clock24)
        say(train.title, dayBefore)
        XCTAssertEqual(dayBefore, "Wed 23 Dec, 08:12 – 10:47 · Aachen Hbf")
        XCTAssertEqual(train.categoryIdentifier, PushNotificationKeys.reminderDirectionsCategory)
        XCTAssertEqual(train.interruption(shownAt: train.firesAt), .active)

        let christmas = ReminderFacts(
            reminderId: "mvr-b@20261224T080000Z", firesAt: instant("2026-12-24T08:00:00Z"), objectId: "o",
            recurrenceId: nil, uid: "u", summary: "Christmas Eve", start: instant("2026-12-24T00:00:00Z"),
            end: instant("2026-12-25T00:00:00Z"), allDay: true, place: nil, link: nil)
        say(christmas.title, christmas.body(shownAt: christmas.firesAt, clock: clock24))
        XCTAssertEqual(christmas.body(shownAt: christmas.firesAt, clock: clock24), "Thu 24 Dec, all day")
        XCTAssertEqual(christmas.categoryIdentifier, PushNotificationKeys.reminderCategory)

        let holidays = ReminderFacts(
            reminderId: "mvr-c@20261223T170000Z", firesAt: instant("2026-12-23T17:00:00Z"), objectId: "o",
            recurrenceId: nil, uid: "u", summary: "Holidays", start: instant("2026-12-24T00:00:00Z"),
            end: instant("2026-12-27T00:00:00Z"), allDay: true, place: nil, link: nil)
        say(holidays.title, holidays.body(shownAt: holidays.firesAt, clock: clock24))
        XCTAssertEqual(holidays.body(shownAt: holidays.firesAt, clock: clock24), "Thu 24 – Sat 26 Dec")

        let newYear = ReminderFacts(
            reminderId: "mvr-d@20261231T180000Z", firesAt: instant("2026-12-31T18:00:00Z"), objectId: "o",
            recurrenceId: nil, uid: "u", summary: "Brunch", start: instant("2027-01-01T10:00:00Z"),
            end: instant("2027-01-01T12:00:00Z"), allDay: false, place: nil, link: nil)
        say(newYear.title, newYear.body(shownAt: newYear.firesAt, clock: clock24))
        XCTAssertEqual(newYear.body(shownAt: newYear.firesAt, clock: clock24), "Fri 1 Jan 2027, 11:00 – 13:00")
    }

    func testAReminderShownAfterTheStartSaysWhenItStarted() {
        let standup = ReminderFacts(
            reminderId: "mvr-e@20261221T080000Z", firesAt: instant("2026-12-21T08:00:00Z"), objectId: "o",
            recurrenceId: nil, uid: "u", summary: "Standup", start: instant("2026-12-21T08:00:00Z"),
            end: instant("2026-12-21T08:15:00Z"), allDay: false, place: nil, link: "https://meet.google.com/abc")
        // At the start itself, the seconds a push takes do not make it "started".
        XCTAssertEqual(
            standup.body(shownAt: instant("2026-12-21T08:00:08Z"), clock: clock24), "09:00 – 09:15 · Video call")
        let late = standup.body(shownAt: instant("2026-12-21T08:03:00Z"), clock: clock24)
        say(standup.title, late)
        XCTAssertEqual(late, "Started 09:00 · Video call")
    }

    func testATwelveHourPhoneReadsItsOwnClock() {
        let dentist = ReminderFacts(
            reminderId: "mvr-f@20261221T134500Z", firesAt: instant("2026-12-21T13:45:00Z"), objectId: "o",
            recurrenceId: nil, uid: "u", summary: "Dentist", start: instant("2026-12-21T14:00:00Z"),
            end: instant("2026-12-21T14:45:00Z"), allDay: false, place: "Praxis Dr. Weber", link: nil)
        let clock12 = PushBannerClock(timeZone: berlin, uses24Hour: false)
        let body = dentist.body(shownAt: dentist.firesAt, clock: clock12)
        say(dentist.title, body)
        XCTAssertEqual(body, "3:00 PM – 3:45 PM · Praxis Dr. Weber")
    }

    /// The four kinds of invitation banner, each from a push as the server sends it.
    func testTheFourInvitationBanners() throws {
        func banner(_ keys: [String: Any]) throws -> PushBanner {
            var json: [String: Any] = [
                "v": 1, "alert_id": UUID().uuidString, "kind": "invitation", "title": "fallback", "body": "fallback",
                "account_id": UUID().uuidString, "message_id": UUID().uuidString, "badge": 0, "all_day": false,
            ]
            json.merge(keys) { _, new in new }
            let payload = try JSONDecoder().decode(
                PushPayload.self, from: JSONSerialization.data(withJSONObject: json))
            return PushBanner(payload: payload, clock: clock24, now: instant("2026-12-21T12:41:00Z"))
        }
        let object = UUID().uuidString
        let rows: [(keys: [String: Any], title: String, body: String, category: String?)] = [
            (
                [
                    "invitation": "new", "organizer": "Mira Klein", "summary": "Quarterly planning Q1",
                    "overlap": "Dentist", "object_id": object, "start": "2026-12-21T14:30:00Z",
                    "end": "2026-12-21T15:30:00Z",
                ],
                "Mira Klein invited you", "Quarterly planning Q1 · Mon 21 Dec, 15:30 – 16:30 · overlaps Dentist",
                PushNotificationKeys.invitationCategory
            ),
            (
                [
                    "invitation": "change", "organizer": "Mira Klein", "summary": "Quarterly planning Q1",
                    "object_id": object, "start": "2026-12-22T09:00:00Z", "end": "2026-12-22T10:00:00Z",
                ],
                "Mira Klein changed an event", "Quarterly planning Q1 · now Tue 22 Dec, 10:00 – 11:00", nil
            ),
            (
                [
                    "invitation": "cancellation", "organizer": "Ada Lovelace", "summary": "Team wrap-up",
                    "object_id": object, "start": "2026-12-23T15:00:00Z", "end": "2026-12-23T16:00:00Z",
                ],
                "Ada Lovelace cancelled an event", "Team wrap-up · Wed 23 Dec, 16:00 – 17:00", nil
            ),
            (
                [
                    "invitation": "new", "organizer": "Jonas Weber", "summary": "Offsite",
                    "start": "2027-01-07T08:00:00Z", "end": "2027-01-07T16:00:00Z",
                ],
                "Jonas Weber invited you", "Offsite · Thu 7 Jan 2027, 09:00 – 17:00 · not in a calendar yet", nil
            ),
        ]
        for row in rows {
            let made = try banner(row.keys)
            say(made.title, made.body)
            XCTAssertEqual(made.title, row.title)
            XCTAssertEqual(made.body, row.body)
            // Accept and Decline only on a new invitation that is in a calendar.
            XCTAssertEqual(made.categoryIdentifier, row.category, row.title)
        }
    }

    func testTheQueuesNoticeNamesTheEventItWaitsFor() {
        say(QueueNoticeWords.title(count: 1), QueueNoticeWords.body(count: 1, firstTitle: "Call the landlord"))
        XCTAssertEqual(
            QueueNoticeWords.body(count: 1, firstTitle: "Call the landlord"),
            "“Call the landlord” is on this phone only. Open MailVerdict to send it.")
        say(QueueNoticeWords.title(count: 3), QueueNoticeWords.body(count: 3, firstTitle: "x"))
        XCTAssertEqual(QueueNoticeWords.title(count: 3), "3 events are not saved yet")
    }

    func testAMailBannerIsWhatItWasBeforeCalendarBannersExisted() throws {
        let vector = try PushEnvelopeVectorTests.loadVector()
        let payload = try PushEnvelope.openPayload(
            blob: vector.blob, key: vector.key, installationId: vector.installationId)
        let banner = PushBanner(payload: payload, clock: clock24, now: instant("2026-12-21T12:00:00Z"))
        XCTAssertEqual(banner.title, "Anna Schmidt")
        XCTAssertEqual(banner.body, "Grüße aus Aachen")
        XCTAssertEqual(banner.categoryIdentifier, PushNotificationKeys.mailCategory)
        XCTAssertNil(banner.interruption)
        XCTAssertEqual(
            Set(banner.userInfo.keys),
            [
                PushNotificationKeys.alertId, PushNotificationKeys.kind, PushNotificationKeys.messageId,
                PushNotificationKeys.accountId, PushNotificationKeys.url,
            ])
    }
}

// MARK: - One reminder, one notification

final class ReminderOneNotificationTests: XCTestCase {

    /// The server's reminder, as the events API gives it to the phone and as the push carries it.
    private func dentist(_ payload: PushPayload) -> EventInstance {
        event(
            objectId: UUID(uuidString: payload.objectId!)!, uid: payload.uid!, summary: payload.title,
            start: "2026-12-21T14:00:00Z", end: "2026-12-21T14:45:00Z",
            location: "Praxis Dr. Weber, Theaterstr. 12", url: "https://meet.google.com/abc-defg-hij",
            reminders: [reminder(payload.reminderId!, firesAt: "2026-12-21T13:45:00Z")])
    }

    func testTheOwnCopyAndThePushAreOneNotificationUnderTheServersId() throws {
        let payload = try openVector("push_envelope_reminder_v1")
        let own = try XCTUnwrap(
            MVReminderPlan.wanted(
                events: [dentist(payload)], queue: [], now: instant("2026-12-21T12:00:00Z"), clock: clock24
            ).first)
        // Same name, same words, same buttons: the phone never names a reminder of its own.
        XCTAssertEqual(own.identifier, payload.reminderId)
        let pushed = PushBanner(payload: payload, clock: clock24, now: own.deliverAt)
        XCTAssertEqual(own.title, pushed.title)
        XCTAssertEqual(own.body, pushed.body)
        XCTAssertEqual(own.categoryIdentifier, pushed.categoryIdentifier)
        XCTAssertEqual(own.deliverAt, instant("2026-12-21T13:45:45Z"))
        XCTAssertNil(own.userInfo[PushNotificationKeys.alertId], "the clearing passes look for an alert id")
        XCTAssertNil(UUID(uuidString: own.identifier), "nor a UUID")

        // The push comes first, as it normally does: the own copy must not follow it.
        let shown = MVReminderPlan.shownList(
            previous: [], scheduled: [own], pending: [own.identifier], takenBack: [],
            now: instant("2026-12-21T12:00:00Z"))
        let first = ReminderArrival.decide(
            reminderId: payload.reminderId!, uid: payload.uid, firesAt: payload.firesAt!, shown: shown,
            pending: [own.identifier], now: instant("2026-12-21T13:45:06Z"))
        XCTAssertFalse(first.quiet)
        XCTAssertEqual(first.removePending, [own.identifier])
        XCTAssertEqual(first.removeDelivered, [])

        // Without reception the own copy fired; the push arriving later replaces it, quietly.
        let late = ReminderArrival.decide(
            reminderId: payload.reminderId!, uid: payload.uid, firesAt: payload.firesAt!, shown: shown, pending: [],
            now: instant("2026-12-21T13:52:00Z"))
        XCTAssertTrue(late.quiet)
        XCTAssertEqual(late.removeDelivered, [own.identifier])
    }

    func testAPushForAMovedReminderTakesBackTheCopyAtTheOldTime() {
        let old = rid("k1", "2026-12-21T13:45:00Z")
        let new = rid("k1", "2026-12-21T15:45:00Z")
        let other = rid("k2", "2026-12-21T15:45:00Z")
        let decision = ReminderArrival.decide(
            reminderId: new, uid: "u", firesAt: instant("2026-12-21T15:45:00Z"), shown: [],
            pending: [old, other], now: instant("2026-12-21T15:45:03Z"))
        XCTAssertEqual(decision.removePending, [new, old].sorted())
        XCTAssertFalse(decision.quiet)
    }

    func testAPushForAnEventMadeOfflineTakesBackThePhonesOwnNames() {
        let local = ReminderName.local(uid: "u-9", offsetMinutes: -15, firesAt: instant("2026-12-22T11:15:00Z"))
        let server = rid("k9", "2026-12-22T11:15:00Z")
        let shown = [ReminderShownEntry(name: local, firesAt: instant("2026-12-22T11:15:00Z"), uid: "u-9")]
        // The phone's own copy fired while offline; the server's push for the same firing follows.
        let decision = ReminderArrival.decide(
            reminderId: server, uid: "u-9", firesAt: instant("2026-12-22T11:15:00Z"), shown: shown, pending: [],
            now: instant("2026-12-22T11:30:00Z"))
        XCTAssertTrue(decision.quiet)
        XCTAssertEqual(decision.removeDelivered, [local])
    }

    func testWithoutThePendingListTheOwnCopysTimeDecides() {
        let name = rid("k1", "2026-12-21T13:45:00Z")
        let shown = [ReminderShownEntry(name: name, firesAt: instant("2026-12-21T13:45:00Z"), uid: nil)]
        let early = ReminderArrival.decide(
            reminderId: name, uid: nil, firesAt: instant("2026-12-21T13:45:00Z"), shown: shown, pending: nil,
            now: instant("2026-12-21T13:45:10Z"))
        XCTAssertFalse(early.quiet)
        let late = ReminderArrival.decide(
            reminderId: name, uid: nil, firesAt: instant("2026-12-21T13:45:00Z"), shown: shown, pending: nil,
            now: instant("2026-12-21T13:47:00Z"))
        XCTAssertTrue(late.quiet)
    }
}

// MARK: - The window

final class ReminderWindowTests: XCTestCase {
    private let now = instant("2026-12-21T12:00:00Z")

    func testOnlyRemindingOccurrencesWithinTheNextTwoDaysAndNotYetDue() {
        let events = [
            event(
                start: "2026-12-21T14:00:00Z", end: "2026-12-21T15:00:00Z",
                reminders: [reminder(rid("a", "2026-12-21T13:45:00Z"), firesAt: "2026-12-21T13:45:00Z")]),
            // Already due: the push, or the copy pending since, covers it.
            event(
                start: "2026-12-21T12:10:00Z", end: "2026-12-21T13:00:00Z",
                reminders: [reminder(rid("b", "2026-12-21T11:55:00Z"), firesAt: "2026-12-21T11:55:00Z")]),
            // Beyond the window.
            event(
                start: "2026-12-24T14:00:00Z", end: "2026-12-24T15:00:00Z",
                reminders: [reminder(rid("c", "2026-12-23T12:00:01Z"), firesAt: "2026-12-23T12:00:01Z")]),
            // Cancelled, declined or from a switched-off calendar: the server says it does not remind.
            event(
                start: "2026-12-21T16:00:00Z", end: "2026-12-21T17:00:00Z",
                reminders: [reminder(rid("d", "2026-12-21T15:45:00Z"), firesAt: "2026-12-21T15:45:00Z")],
                reminds: false),
            // A series' master read whole: the server gives it no id, and the phone invents none.
            event(
                start: "2026-12-21T18:00:00Z", end: "2026-12-21T19:00:00Z",
                reminders: [EventReminder(offsetMinutes: -15)]),
        ]
        let wanted = MVReminderPlan.wanted(events: events, queue: [], now: now, clock: clock24)
        XCTAssertEqual(wanted.map(\.identifier), [rid("a", "2026-12-21T13:45:00Z")])
    }

    func testTheNearestFortyAreKept() {
        let events = (1...45).map { index -> EventInstance in
            let fires = now.addingTimeInterval(TimeInterval(index * 600))
            let text = PushWireDate.string(fires)
            return event(
                start: PushWireDate.string(fires.addingTimeInterval(900)),
                end: PushWireDate.string(fires.addingTimeInterval(3600)),
                reminders: [reminder(rid("k\(index)", text), firesAt: text)])
        }
        let wanted = MVReminderPlan.wanted(events: events.shuffled(), queue: [], now: now, clock: clock24)
        XCTAssertEqual(wanted.count, 40)
        XCTAssertEqual(wanted.first?.identifier, rid("k1", PushWireDate.string(now.addingTimeInterval(600))))
        XCTAssertEqual(wanted.last?.identifier, rid("k40", PushWireDate.string(now.addingTimeInterval(24_000))))
    }

    func testAMovedEventsCopyFollowsItAndACancelledOnesGoes() {
        let old = rid("moved", "2026-12-21T13:45:00Z")
        let new = rid("moved", "2026-12-21T15:45:00Z")
        let gone = rid("gone", "2026-12-21T14:45:00Z")
        let kept = rid("kept", "2026-12-21T16:45:00Z")
        let events = [
            event(
                start: "2026-12-21T16:00:00Z", end: "2026-12-21T17:00:00Z",
                reminders: [reminder(new, firesAt: "2026-12-21T15:45:00Z")]),
            event(
                start: "2026-12-21T17:00:00Z", end: "2026-12-21T18:00:00Z",
                reminders: [reminder(kept, firesAt: "2026-12-21T16:45:00Z")]),
            event(
                start: "2026-12-21T15:00:00Z", end: "2026-12-21T16:00:00Z",
                reminders: [reminder(gone, firesAt: "2026-12-21T14:45:00Z")], reminds: false),
        ]
        let wanted = MVReminderPlan.wanted(events: events, queue: [], now: now, clock: clock24)
        let known = MVReminderPlan.known(events: events, queue: [], timeZone: berlin)
        let changes = MVReminderPlan.changes(
            pending: [old, gone, kept], wanted: wanted, known: known, held: [], queue: [], windowIsKnown: true,
            now: now)
        XCTAssertEqual(changes.add.map(\.identifier), [new])
        XCTAssertEqual(changes.remove, [gone, old].sorted())

        // With part of the window not on the phone, only what is known to be wrong goes.
        let partial = MVReminderPlan.changes(
            pending: [old, gone, kept], wanted: wanted, known: known, held: [], queue: [], windowIsKnown: false,
            now: now)
        XCTAssertEqual(partial.remove, [old])
    }

    func testACopyWhoseTimeHasComeStaysUntilItShowsUnlessItsReminderIsGone() {
        let due = rid("due", "2026-12-21T11:59:40Z")
        let stale = rid("stale", "2026-12-21T11:59:40Z")
        let events = [
            event(
                start: "2026-12-21T12:14:40Z", end: "2026-12-21T13:00:00Z",
                reminders: [reminder(due, firesAt: "2026-12-21T11:59:40Z")])
        ]
        let changes = MVReminderPlan.changes(
            pending: [due, stale], wanted: [],
            known: MVReminderPlan.known(events: events, queue: [], timeZone: berlin), held: [], queue: [],
            windowIsKnown: true, now: now)
        XCTAssertEqual(changes.remove, [stale])
    }

    func testAnEventMadeOfflineRemindsUnderThePhonesNamesUntilTheServerNamesThem() {
        let queued = MVQueuedEvent(
            uid: "6f1c0c1e-9d0b-4f3a-8a53-2b7e5a1d9c40", calendarId: UUID(), summary: "Call the landlord",
            times: wireTimes, allDay: false,
            start: instant("2026-12-22T11:30:00Z"), end: instant("2026-12-22T12:00:00Z"), reminderOffsets: [-15],
            createdAt: now)
        let wanted = MVReminderPlan.wanted(events: [], queue: [queued], now: now, clock: clock24)
        XCTAssertEqual(
            wanted.map(\.identifier), ["mvl-6f1c0c1e-9d0b-4f3a-8a53-2b7e5a1d9c40|o-15@20261222T111500Z"])

        // Sent: the server's copy carries its own ids, the phone's names are taken back.
        let saved = event(
            uid: queued.uid, summary: queued.summary, start: "2026-12-22T11:30:00Z", end: "2026-12-22T12:00:00Z",
            reminders: [reminder(rid("srv", "2026-12-22T11:15:00Z"), firesAt: "2026-12-22T11:15:00Z")])
        let after = MVReminderPlan.wanted(events: [saved], queue: [], now: now, clock: clock24)
        let changes = MVReminderPlan.changes(
            pending: wanted.map(\.identifier), wanted: after,
            known: MVReminderPlan.known(events: [saved], queue: [], timeZone: berlin), held: [], queue: [],
            windowIsKnown: false, now: now)
        XCTAssertEqual(changes.remove, wanted.map(\.identifier))
        XCTAssertEqual(changes.add.map(\.identifier), [rid("srv", "2026-12-22T11:15:00Z")])
    }

    func testAnAllDayEventMadeOfflineRemindsAtItsDaysWallClockHere() {
        // 09:00 on 29 March 2026 in Berlin, the night the clocks go forward: 07:00 UTC.
        let queued = MVQueuedEvent(
            uid: "u", calendarId: UUID(), summary: "Garden",
            times: wireTimes, allDay: true,
            start: instant("2026-03-29T00:00:00Z"), end: instant("2026-03-30T00:00:00Z"), reminderOffsets: [540],
            createdAt: instant("2026-03-28T08:00:00Z"))
        let wanted = MVReminderPlan.wanted(
            events: [], queue: [queued], now: instant("2026-03-28T08:00:00Z"), clock: clock24)
        XCTAssertEqual(wanted.map(\.identifier), ["mvl-u|o540@20260329T070000Z"])
    }

    func testOwnCopiesOnScreenGoOnceTheirEventEnded() {
        let delivered: [(identifier: String, userInfo: [String: String])] = [
            ("mvr-a@20261221T090000Z", [PushNotificationKeys.end: "2026-12-21T11:00:00Z"]),
            ("mvr-b@20261221T110000Z", [PushNotificationKeys.end: "2026-12-21T13:00:00Z"]),
            // A push's banner is the server's to withdraw.
            ("5c9e2b71-0a3d-4f8e-b6c1-7d2e4f6a8b90", [PushNotificationKeys.end: "2026-12-21T11:00:00Z"]),
        ]
        XCTAssertEqual(MVReminderPlan.ended(delivered: delivered, now: now), ["mvr-a@20261221T090000Z"])
    }

    func testRemindInTenMinutesReplacesTheBannerItCameFrom() throws {
        let payload = try openVector("push_envelope_reminder_v1")
        let banner = PushBanner(payload: payload, clock: clock24, now: instant("2026-12-21T13:45:04Z"))
        let facts = try XCTUnwrap(ReminderFacts(userInfo: banner.userInfo))
        let again = MVReminderPlan.snooze(facts, now: instant("2026-12-21T13:55:00Z"), clock: clock24)
        XCTAssertEqual(again.identifier, payload.reminderId)
        XCTAssertEqual(again.deliverAt, instant("2026-12-21T14:05:00Z"))
        print("BANNER | \(again.title) | \(again.body)")
        XCTAssertEqual(again.body, "Started 15:00 · Praxis Dr. Weber, Theaterstr. 12")
        XCTAssertNil(again.userInfo[PushNotificationKeys.alertId])
    }
}

/// The organizer's change or cancellation by mail that waits to be applied.
final class HeldByMailReminderTests: XCTestCase {
    private let now = instant("2026-12-21T12:00:00Z")
    private let firing = rid("held", "2026-12-21T13:45:00Z")

    private func lunch(_ held: MVHeldChange?, reminds: Bool) -> EventInstance {
        event(
            summary: "Team lunch", start: "2026-12-21T14:00:00Z", end: "2026-12-21T14:45:00Z", location: "Mensa",
            reminders: [reminder(firing, firesAt: "2026-12-21T13:45:00Z")], reminds: reminds, heldChange: held)
    }

    /// The phone's own copy, the push and a snooze of either end the way the server's text does.
    func testAHeldChangeRemindsAtTheStoredTimeAndSaysTheChangeIsNotAppliedYet() throws {
        let own = try XCTUnwrap(
            MVReminderPlan.wanted(events: [lunch(.change, reminds: true)], queue: [], now: now, clock: clock24).first)
        XCTAssertEqual(own.deliverAt, instant("2026-12-21T13:45:45Z"))
        XCTAssertEqual(own.body, "15:00 – 15:45 · Mensa · the organizer sent a change you have not accepted")

        let json: [String: Any] = [
            "v": 1, "alert_id": UUID().uuidString, "kind": PushNotificationKeys.reminderKind, "title": "Team lunch",
            "badge": 0, "reminder_id": firing, "fires_at": "2026-12-21T13:45:00Z", "start": "2026-12-21T14:00:00Z",
            "end": "2026-12-21T14:45:00Z", "all_day": false, "place": "Mensa", "held_change": "change",
        ]
        let payload = try JSONDecoder().decode(PushPayload.self, from: JSONSerialization.data(withJSONObject: json))
        let pushed = PushBanner(payload: payload, clock: clock24, now: own.deliverAt)
        XCTAssertEqual(pushed.body, own.body, "the push and the own copy read alike")

        let facts = try XCTUnwrap(ReminderFacts(userInfo: pushed.userInfo))
        let again = MVReminderPlan.snooze(facts, now: instant("2026-12-21T13:46:00Z"), clock: clock24)
        XCTAssertTrue(again.body.hasSuffix(" · the organizer sent a change you have not accepted"), again.body)

        let plain = try XCTUnwrap(
            MVReminderPlan.wanted(events: [lunch(nil, reminds: true)], queue: [], now: now, clock: clock24).first)
        XCTAssertEqual(plain.body, "15:00 – 15:45 · Mensa")
    }

    /// The server answers `reminds` false for an occurrence whose cancellation by mail is held:
    /// no own copy is scheduled, and one already pending is taken back.
    func testAHeldCancellationIsNotScheduledAndAPendingCopyIsTakenBack() {
        let events = [lunch(.cancellation, reminds: false)]
        let wanted = MVReminderPlan.wanted(events: events, queue: [], now: now, clock: clock24)
        XCTAssertTrue(wanted.isEmpty)
        let changes = MVReminderPlan.changes(
            pending: [firing], wanted: wanted, known: MVReminderPlan.known(events: events, queue: [], timeZone: berlin),
            held: [], queue: [], windowIsKnown: true, now: now)
        XCTAssertEqual(changes.remove, [firing])
    }
}

// MARK: - The scheduler

final class FakeNotificationCenter: MVLocalNotificationCenter, @unchecked Sendable {
    var pending: [String: MVLocalReminder] = [:]
    var shownOnScreen: [(identifier: String, userInfo: [String: String])] = []
    var calls = 0

    func pending() async -> [(identifier: String, userInfo: [String: String])] {
        calls += 1
        return pending.values.map { (identifier: $0.identifier, userInfo: $0.userInfo) }
    }

    /// The pending copy fires: it leaves the pending requests and shows.
    func fire(_ identifier: String) {
        guard let reminder = pending.removeValue(forKey: identifier) else { return }
        shownOnScreen.append((identifier, reminder.userInfo))
    }

    func add(_ reminder: MVLocalReminder) async { pending[reminder.identifier] = reminder }
    func removePending(_ identifiers: [String]) { for id in identifiers { pending[id] = nil } }
    func delivered() async -> [(identifier: String, userInfo: [String: String])] { shownOnScreen }
    func removeDelivered(_ identifiers: [String]) { shownOnScreen.removeAll { identifiers.contains($0.identifier) } }
}

final class MemoryShownList: MVReminderShownStoring, @unchecked Sendable {
    var entries: [ReminderShownEntry] = []
    func load() -> [ReminderShownEntry] { entries }
    func save(_ entries: [ReminderShownEntry]) { self.entries = entries }
}

@MainActor
final class ReminderSchedulerTests: XCTestCase {
    private let now = instant("2026-12-21T12:00:00Z")

    private func make(_ center: FakeNotificationCenter, _ shown: MemoryShownList) -> MVReminderScheduler {
        let now = self.now
        return MVReminderScheduler(center: center, shown: shown, clock: { clock24 }, now: { now })
    }

    private var events: [EventInstance] {
        [
            event(
                start: "2026-12-21T14:00:00Z", end: "2026-12-21T15:00:00Z",
                reminders: [reminder(rid("a", "2026-12-21T13:45:00Z"), firesAt: "2026-12-21T13:45:00Z")])
        ]
    }

    func testAPhoneThatSaidYesGetsItsCopiesAndTheExtensionTheirList() async {
        let center = FakeNotificationCenter(), shown = MemoryShownList()
        await make(center, shown).rebuild(
            .init(events: events, queue: [], windowIsKnown: true, remindersOn: true, mayNotify: true))
        XCTAssertEqual(Array(center.pending.keys), [rid("a", "2026-12-21T13:45:00Z")])
        XCTAssertEqual(shown.entries.map(\.name), [rid("a", "2026-12-21T13:45:00Z")])
    }

    func testAPhoneThatNeverSaidYesSchedulesNothing() async {
        let center = FakeNotificationCenter(), shown = MemoryShownList()
        let scheduler = make(center, shown)
        await scheduler.rebuild(
            .init(events: events, queue: [], windowIsKnown: true, remindersOn: false, mayNotify: true))
        XCTAssertTrue(center.pending.isEmpty)
        await scheduler.rebuild(
            .init(events: events, queue: [], windowIsKnown: true, remindersOn: true, mayNotify: false))
        XCTAssertTrue(center.pending.isEmpty)
    }

    func testTurningRemindersOffOrSigningOutTakesEveryOwnCopyBackAndLeavesTheRest() async {
        let center = FakeNotificationCenter(), shown = MemoryShownList()
        let scheduler = make(center, shown)
        await scheduler.rebuild(
            .init(events: events, queue: [], windowIsKnown: true, remindersOn: true, mayNotify: true))
        // Something that is not a reminder of this code's.
        center.pending["someone-elses"] = MVReminderPlan.local(
            ReminderFacts(
                reminderId: "someone-elses", firesAt: now, objectId: nil, recurrenceId: nil, uid: nil, summary: "",
                start: now, end: now, allDay: false, place: nil, link: nil), clock: clock24)
        await scheduler.rebuild(
            .init(events: events, queue: [], windowIsKnown: true, remindersOn: false, mayNotify: true))
        XCTAssertEqual(Array(center.pending.keys), ["someone-elses"])

        await scheduler.rebuild(
            .init(events: events, queue: [], windowIsKnown: true, remindersOn: true, mayNotify: true))
        center.shownOnScreen = [(rid("x", "2026-12-21T09:00:00Z"), [:])]
        await scheduler.rebuild(nil)
        XCTAssertEqual(Array(center.pending.keys), ["someone-elses"])
        XCTAssertTrue(center.shownOnScreen.isEmpty)
        XCTAssertTrue(shown.entries.isEmpty)
    }

    /// The arrival decision the notification extension makes for a push of reminder `name`, from
    /// what the scheduler left: the shown list and the pending requests.
    private func pushArrives(
        _ name: String, at time: String, _ center: FakeNotificationCenter, _ shown: MemoryShownList
    ) -> ReminderArrival.Decision {
        ReminderArrival.decide(
            reminderId: name, uid: "uid-1", firesAt: ReminderName.firesAt(of: name)!, shown: shown.entries,
            pending: Set(center.pending.keys), now: instant(time))
    }

    private func dentist(objectId: UUID, reminds: Bool) -> EventInstance {
        event(
            objectId: objectId, start: "2026-12-21T14:00:00Z", end: "2026-12-21T15:00:00Z",
            reminders: [reminder(rid("a", "2026-12-21T13:45:00Z"), firesAt: "2026-12-21T13:45:00Z")],
            reminds: reminds)
    }

    func testACopyTakenBackBeforeItFiredLeavesThePushItsSoundInEveryWindow() async {
        let name = rid("a", "2026-12-21T13:45:00Z")
        for windowIsKnown in [true, false] {
            let center = FakeNotificationCenter(), shown = MemoryShownList()
            let scheduler = make(center, shown)
            let objectId = UUID()
            await scheduler.rebuild(
                .init(
                    events: [dentist(objectId: objectId, reminds: true)], queue: [], windowIsKnown: windowIsKnown,
                    remindersOn: true, mayNotify: true))
            XCTAssertEqual(Array(center.pending.keys), [name], "the copy is scheduled first")
            // Declined on this phone: the occurrence the phone holds no longer reminds.
            await scheduler.rebuild(
                .init(
                    events: [dentist(objectId: objectId, reminds: false)], queue: [], windowIsKnown: windowIsKnown,
                    remindersOn: true, mayNotify: true))
            XCTAssertTrue(center.pending.isEmpty, "window known: \(windowIsKnown)")
            // Accepted again on the web while the phone slept: the server's push is the reminder.
            let decision = pushArrives(name, at: "2026-12-21T13:45:05Z", center, shown)
            XCTAssertFalse(decision.quiet, "window known: \(windowIsKnown)")
        }
    }

    func testACopyTakenBackWhileThePhoneMayNotNotifyLeavesThePushItsSound() async {
        let name = rid("a", "2026-12-21T13:45:00Z")
        let center = FakeNotificationCenter(), shown = MemoryShownList()
        let scheduler = make(center, shown)
        await scheduler.rebuild(
            .init(events: events, queue: [], windowIsKnown: true, remindersOn: true, mayNotify: true))
        await scheduler.rebuild(
            .init(events: events, queue: [], windowIsKnown: true, remindersOn: true, mayNotify: false))
        XCTAssertTrue(center.pending.isEmpty)
        XCTAssertFalse(pushArrives(name, at: "2026-12-21T13:45:05Z", center, shown).quiet)

        // Turned off and on again in between: the same.
        await scheduler.rebuild(
            .init(events: events, queue: [], windowIsKnown: true, remindersOn: true, mayNotify: true))
        await scheduler.rebuild(
            .init(events: events, queue: [], windowIsKnown: true, remindersOn: false, mayNotify: true))
        XCTAssertFalse(pushArrives(name, at: "2026-12-21T13:45:05Z", center, shown).quiet)
    }

    func testACopyThatFiredMakesALatePushQuietAfterAnyRebuild() async {
        let name = rid("a", "2026-12-21T13:45:00Z")
        let center = FakeNotificationCenter(), shown = MemoryShownList()
        await make(center, shown).rebuild(
            .init(events: events, queue: [], windowIsKnown: true, remindersOn: true, mayNotify: true))
        center.fire(name)
        // A rebuild after it fired, with the event declined since, and then with reminders off.
        let later = MVReminderScheduler(
            center: center, shown: shown, clock: { clock24 }, now: { instant("2026-12-21T13:50:00Z") })
        await later.rebuild(
            .init(
                events: [dentist(objectId: UUID(), reminds: false)], queue: [], windowIsKnown: true,
                remindersOn: true, mayNotify: true))
        XCTAssertTrue(pushArrives(name, at: "2026-12-21T13:52:00Z", center, shown).quiet)
        await later.rebuild(
            .init(events: events, queue: [], windowIsKnown: true, remindersOn: false, mayNotify: true))
        XCTAssertTrue(pushArrives(name, at: "2026-12-21T13:52:00Z", center, shown).quiet)
    }

    func testAPushShownBeforeItsTimeIsNotFollowedByTheOwnCopy() async {
        let name = rid("a", "2026-12-21T13:45:00Z")
        let center = FakeNotificationCenter(), shown = MemoryShownList()
        let scheduler = make(center, shown)
        await scheduler.rebuild(
            .init(events: events, queue: [], windowIsKnown: false, remindersOn: true, mayNotify: true))
        // The phone's clock is behind the server's: the push is shown before the reminder's time
        // here, and the extension took the own copy back.
        let decision = pushArrives(name, at: "2026-12-21T11:59:58Z", center, shown)
        XCTAssertFalse(decision.quiet)
        center.removePending(decision.removePending)
        center.shownOnScreen.append(
            (
                "5c9e2b71-0a3d-4f8e-b6c1-7d2e4f6a8b90",
                [PushNotificationKeys.kind: PushNotificationKeys.reminderKind, PushNotificationKeys.reminderId: name]
            ))
        // The tap on that banner brings the app to the front, which rebuilds.
        for windowIsKnown in [true, false] {
            await scheduler.rebuild(
                .init(events: events, queue: [], windowIsKnown: windowIsKnown, remindersOn: true, mayNotify: true))
            XCTAssertTrue(center.pending.isEmpty, "window known: \(windowIsKnown)")
        }
    }

    func testACopyOfAnOccurrenceThePhoneHoldsGoesWhenItStopsRemindingWhateverTheWindow() async {
        let center = FakeNotificationCenter(), shown = MemoryShownList()
        let scheduler = make(center, shown)
        let objectId = UUID()
        let other = event(
            start: "2026-12-21T17:00:00Z", end: "2026-12-21T18:00:00Z",
            reminders: [reminder(rid("b", "2026-12-21T16:45:00Z"), firesAt: "2026-12-21T16:45:00Z")])
        await scheduler.rebuild(
            .init(
                events: [dentist(objectId: objectId, reminds: true), other], queue: [], windowIsKnown: false,
                remindersOn: true, mayNotify: true))
        // The reminder removed from the event, in a month the phone holds; the other event's month
        // is no longer on the phone, so its copy is not known wrong and stays.
        let withoutReminder = event(
            objectId: objectId, start: "2026-12-21T14:00:00Z", end: "2026-12-21T15:00:00Z", reminders: [])
        await scheduler.rebuild(
            .init(events: [withoutReminder], queue: [], windowIsKnown: false, remindersOn: true, mayNotify: true))
        XCTAssertEqual(Array(center.pending.keys), [rid("b", "2026-12-21T16:45:00Z")])
    }

    func testAShownReminderOfAnEventDeletedElsewhereGoesAtTheNextReadThatHoldsTheWindow() async {
        let name = rid("a", "2026-12-21T13:45:00Z")
        let center = FakeNotificationCenter(), shown = MemoryShownList()
        center.shownOnScreen = [(name, [:])]
        let later = MVReminderScheduler(
            center: center, shown: shown, clock: { clock24 }, now: { instant("2026-12-21T13:50:00Z") })
        await later.rebuild(.init(events: events, queue: [], windowIsKnown: true, remindersOn: true, mayNotify: true))
        XCTAssertEqual(center.shownOnScreen.map(\.identifier), [name], "still in the calendar: it stays")

        // Moved later on the web: the same reminder at another time, still the event's.
        let moved = event(
            start: "2026-12-21T15:00:00Z", end: "2026-12-21T16:00:00Z",
            reminders: [reminder(rid("a", "2026-12-21T14:45:00Z"), firesAt: "2026-12-21T14:45:00Z")])
        await later.rebuild(.init(events: [moved], queue: [], windowIsKnown: true, remindersOn: true, mayNotify: true))
        XCTAssertEqual(center.shownOnScreen.map(\.identifier), [name], "a moved event's reminder stays")

        await later.rebuild(.init(events: [], queue: [], windowIsKnown: false, remindersOn: true, mayNotify: true))
        XCTAssertEqual(center.shownOnScreen.count, 1, "a read that does not hold the window decides nothing")

        await later.rebuild(.init(events: [], queue: [], windowIsKnown: true, remindersOn: true, mayNotify: true))
        XCTAssertTrue(center.shownOnScreen.isEmpty, "gone from the calendar: taken back")
    }

    func testTheQueuesNoticeFollowsTheQueue() async {
        let center = FakeNotificationCenter(), shown = MemoryShownList()
        let scheduler = make(center, shown)
        let queued = MVQueuedEvent(
            uid: "u", calendarId: UUID(), summary: "Call the landlord",
            times: wireTimes, allDay: false,
            start: instant("2026-12-22T11:30:00Z"), end: instant("2026-12-22T12:00:00Z"),
            createdAt: instant("2026-12-21T10:00:00Z"))
        await scheduler.rebuild(
            .init(events: [], queue: [queued], windowIsKnown: true, remindersOn: false, mayNotify: true))
        let notice = center.pending[MVReminderPlan.queueNoticeIdentifier]
        XCTAssertEqual(notice?.deliverAt, instant("2026-12-21T14:00:00Z"))
        XCTAssertEqual(notice?.userInfo[PushNotificationKeys.day], "2026-12-22")
        await scheduler.rebuild(
            .init(events: [], queue: [], windowIsKnown: true, remindersOn: false, mayNotify: true))
        XCTAssertNil(center.pending[MVReminderPlan.queueNoticeIdentifier])
    }

    func testAQueueNoticePastItsTimeSoundsOnceAndAgainOnlyWithNewWords() async {
        let center = FakeNotificationCenter(), shown = MemoryShownList()
        let scheduler = make(center, shown)
        func queued(_ uid: String, _ summary: String) -> MVQueuedEvent {
            MVQueuedEvent(
                uid: uid, calendarId: UUID(), summary: summary, times: wireTimes, allDay: false,
                start: instant("2026-12-22T11:30:00Z"), end: instant("2026-12-22T12:00:00Z"),
                createdAt: instant("2026-12-21T07:00:00Z"))
        }
        let landlord = queued("u", "Call the landlord")
        // Five hours after the event was made: the notice is due at once, and shows.
        await scheduler.rebuild(
            .init(events: [], queue: [landlord], windowIsKnown: true, remindersOn: false, mayNotify: true))
        XCTAssertNotNil(center.pending[MVReminderPlan.queueNoticeIdentifier])
        center.fire(MVReminderPlan.queueNoticeIdentifier)

        // Rebuilds while it is on screen, and after the person cleared it, sound nothing.
        await scheduler.rebuild(
            .init(events: [], queue: [landlord], windowIsKnown: true, remindersOn: false, mayNotify: true))
        XCTAssertNil(center.pending[MVReminderPlan.queueNoticeIdentifier], "the same words were handed over again")
        center.shownOnScreen.removeAll()
        await scheduler.rebuild(
            .init(events: [], queue: [landlord], windowIsKnown: true, remindersOn: true, mayNotify: true))
        XCTAssertNil(center.pending[MVReminderPlan.queueNoticeIdentifier])

        // A second event waiting changes the words: one new notice.
        await scheduler.rebuild(
            .init(
                events: [], queue: [landlord, queued("v", "Book the hall")], windowIsKnown: true, remindersOn: false,
                mayNotify: true))
        XCTAssertNotNil(center.pending[MVReminderPlan.queueNoticeIdentifier])
    }

    func testAQueueNoticeHeardOnceStaysSilentInEveryLaterProcess() async {
        let center = FakeNotificationCenter(), shown = MemoryShownList()
        func queued(_ uid: String, _ summary: String) -> MVQueuedEvent {
            MVQueuedEvent(
                uid: uid, calendarId: UUID(), summary: summary, times: wireTimes, allDay: false,
                start: instant("2026-12-22T11:30:00Z"), end: instant("2026-12-22T12:00:00Z"),
                createdAt: instant("2026-12-21T07:00:00Z"))
        }
        let landlord = queued("u", "Call the landlord")
        await make(center, shown).rebuild(
            .init(events: [], queue: [landlord], windowIsKnown: true, remindersOn: false, mayNotify: true))
        center.fire(MVReminderPlan.queueNoticeIdentifier)
        center.shownOnScreen.removeAll()

        // A cold start, a background refresh, a silent wake: each a new scheduler over the same
        // centre and the same stored list.
        for minutes in [5, 60, 600] {
            let later = MVReminderScheduler(
                center: center, shown: shown, clock: { clock24 },
                now: { instant("2026-12-21T12:00:00Z").addingTimeInterval(Double(minutes) * 60) })
            await later.rebuild(
                .init(events: [], queue: [landlord], windowIsKnown: true, remindersOn: true, mayNotify: true))
            XCTAssertNil(center.pending[MVReminderPlan.queueNoticeIdentifier], "sounded again after \(minutes) min")
        }

        // New words still sound, once.
        let fresh = make(center, shown)
        let both = [landlord, queued("v", "Book the hall")]
        await fresh.rebuild(
            .init(events: [], queue: both, windowIsKnown: true, remindersOn: false, mayNotify: true))
        XCTAssertNotNil(center.pending[MVReminderPlan.queueNoticeIdentifier])
        center.fire(MVReminderPlan.queueNoticeIdentifier)
        center.shownOnScreen.removeAll()
        await make(center, shown).rebuild(
            .init(events: [], queue: both, windowIsKnown: true, remindersOn: false, mayNotify: true))
        XCTAssertNil(center.pending[MVReminderPlan.queueNoticeIdentifier])

        // Once the queue was sent, the same words later are news again.
        await make(center, shown).rebuild(
            .init(events: [], queue: [], windowIsKnown: true, remindersOn: false, mayNotify: true))
        await make(center, shown).rebuild(
            .init(events: [], queue: both, windowIsKnown: true, remindersOn: false, mayNotify: true))
        XCTAssertNotNil(center.pending[MVReminderPlan.queueNoticeIdentifier])
    }

    func testAQueueNoticeTakenBackBeforeItSoundedIsHandedOverAgain() async {
        let center = FakeNotificationCenter(), shown = MemoryShownList()
        let queued = MVQueuedEvent(
            uid: "u", calendarId: UUID(), summary: "Call the landlord", times: wireTimes, allDay: false,
            start: instant("2026-12-22T11:30:00Z"), end: instant("2026-12-22T12:00:00Z"),
            createdAt: instant("2026-12-21T10:00:00Z"))
        await make(center, shown).rebuild(
            .init(events: [], queue: [queued], windowIsKnown: true, remindersOn: false, mayNotify: true))
        XCTAssertNotNil(center.pending[MVReminderPlan.queueNoticeIdentifier])
        // Notifications turned off in Settings before 14:00, and on again.
        await make(center, shown).rebuild(
            .init(events: [], queue: [queued], windowIsKnown: true, remindersOn: false, mayNotify: false))
        XCTAssertNil(center.pending[MVReminderPlan.queueNoticeIdentifier])
        await make(center, shown).rebuild(
            .init(events: [], queue: [queued], windowIsKnown: true, remindersOn: false, mayNotify: true))
        XCTAssertEqual(
            center.pending[MVReminderPlan.queueNoticeIdentifier]?.deliverAt, instant("2026-12-21T14:00:00Z"))
    }
}

// MARK: - The device switches

@MainActor
final class CalendarNotificationSettingsTests: XCTestCase {
    private let origin = "https://mail.example"

    private func make(
        _ backend: FakePushBackend, authorization: PushAuthorization = .authorized, registered: Bool = true,
        asked: Box<Int> = Box(0)
    ) -> MVCalendarNotificationSettings {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let records = PushRecordStore(defaults: defaults)
        if registered {
            records.save(
                PushRegistrationRecord(isEnabled: true, subscriptionId: backend.subscriptionId), serverOrigin: origin)
        }
        return MVCalendarNotificationSettings(
            dependencies: .init(
                backend: backend, records: records, serverOrigin: origin, defaults: defaults,
                authorization: { authorization },
                requestAuthorization: {
                    asked.value += 1
                    return true
                }, timeZone: { "Europe/Berlin" }))
    }

    func testNothingRemindsAndNothingIsSentBeforeTheQuestionWasAnswered() async {
        let backend = FakePushBackend()
        let settings = make(backend)
        XCTAssertTrue(settings.asksQuestion)
        XCTAssertFalse(settings.remindersOn)
        // A phone that does not show the calendar tells the server nothing.
        let sent = await settings.syncServer(calendarShown: false)
        XCTAssertFalse(sent)
        XCTAssertTrue(backend.changes.isEmpty)
    }

    func testYesAsksForThePermissionAndTellsTheServerWithTheZone() async {
        let backend = FakePushBackend()
        let asked = Box(0)
        let settings = make(backend, authorization: .notDetermined, asked: asked)
        await settings.answer(remind: true)
        XCTAssertEqual(asked.value, 1)
        XCTAssertTrue(settings.remindersOn)
        XCTAssertEqual(
            backend.changes, [.calendar(reminders: true, invitations: true, timeZone: "Europe/Berlin")])
        // Told once: a second pass asks nothing.
        await settings.syncServer(calendarShown: true)
        XCTAssertEqual(backend.changes.count, 1)
        // The invitations switch alone sends only itself.
        await settings.setInvitations(false)
        XCTAssertEqual(backend.changes.last, .calendar(reminders: nil, invitations: false, timeZone: nil))
    }

    func testAChoiceTheServerCouldNotTakeHoldsAndReachesItLater() async {
        let backend = FakePushBackend()
        backend.updateError = MVError.transport("offline")
        let settings = make(backend)
        await settings.setReminders(true)
        XCTAssertTrue(settings.remindersOn, "the phone follows the choice at once, saying nothing more")
        backend.updateError = nil
        let sent = await settings.syncServer(calendarShown: true)
        XCTAssertTrue(sent)
        XCTAssertEqual(backend.changes, [.calendar(reminders: true, invitations: true, timeZone: "Europe/Berlin")])
    }

    func testTheOneCheckSaysWhyAReminderCannotShow() {
        XCTAssertEqual(
            MVReminderReadiness.obstacle(authorization: .denied, remindersOn: false, pushWorks: false),
            .notificationsOff)
        XCTAssertEqual(
            MVReminderReadiness.obstacle(authorization: .authorized, remindersOn: false, pushWorks: false),
            .offOnThisPhone)
        XCTAssertEqual(
            MVReminderReadiness.obstacle(authorization: .authorized, remindersOn: true, pushWorks: false), .noPush)
        XCTAssertNil(MVReminderReadiness.obstacle(authorization: .authorized, remindersOn: true, pushWorks: true))
    }

    func testTheSwitchesSayWhenTheyAreOnAndNothingCanShow() {
        let denied = MVCalendarNotificationSection(
            authorization: .denied, remindersOn: true, invitationsOn: true, pushWorks: true)
        print("SECTION | \(denied.warning.map { "\($0.lead) \($0.text) \($0.actionTitle)" } ?? "-")")
        print("SECTION | \(denied.reminders.title) | \(denied.reminders.line)")
        print("SECTION | \(denied.invitations.title) | \(denied.invitations.line)")
        XCTAssertTrue(denied.reminders.lineIsWarning)
        XCTAssertTrue(denied.invitations.lineIsWarning)
        XCTAssertEqual(denied.warning?.action, .systemSettings)

        let fine = MVCalendarNotificationSection(
            authorization: .authorized, remindersOn: true, invitationsOn: true, pushWorks: true)
        print("SECTION | \(fine.reminders.title) | \(fine.reminders.line)")
        print("SECTION | \(fine.invitations.title) | \(fine.invitations.line)")
        XCTAssertNil(fine.warning)
        XCTAssertFalse(fine.reminders.lineIsWarning || fine.invitations.lineIsWarning)

        // Without push the phone's own reminders still show; invitations cannot.
        let noPush = MVCalendarNotificationSection(
            authorization: .authorized, remindersOn: true, invitationsOn: true, pushWorks: false)
        print("SECTION | \(noPush.warning.map { "\($0.lead) \($0.text) \($0.actionTitle)" } ?? "-")")
        XCTAssertFalse(noPush.reminders.lineIsWarning)
        XCTAssertTrue(noPush.invitations.lineIsWarning)
        XCTAssertEqual(noPush.warning?.action, .pushSettings)
        XCTAssertEqual(noPush.warning?.lead, "Reminders may come late on this phone:")
        XCTAssertEqual(noPush.invitations.line, "On · cannot arrive until the server reaches this phone")
    }
}

final class Box<Value>: @unchecked Sendable {
    var value: Value
    init(_ value: Value) { self.value = value }
}

// MARK: - Registration and taps

final class CalendarRegistrationAndTapTests: XCTestCase {

    func testARegistrationFromAPhoneThatDoesNotShowTheCalendarCarriesNothingNew() async throws {
        let backend = FakePushBackend()
        let service = PushRegistrationService(
            backend: backend, installations: FakeInstallations(), relay: FakeRelay())
        _ = try await service.register(
            apnsToken: "aa", serverOrigin: "https://mail.example", record: PushRegistrationRecord(isEnabled: true))
        XCTAssertNil(backend.registerRequests.first?.timeZone)
        XCTAssertTrue(backend.changes.isEmpty)
        let body = try JSONSerialization.jsonObject(with: JSONEncoder().encode(backend.registerRequests[0]))
        XCTAssertNil((body as? [String: Any])?["time_zone"])
    }

    func testAReminderOpensItsEventOverTheCalendarOnItsDay() {
        let info = ReminderFacts(
            reminderId: "mvr-a@20261221T134500Z", firesAt: instant("2026-12-21T13:45:00Z"),
            objectId: "3f2b8c1e-5d4a-4e6f-9a7b-0c1d2e3f4a5b", recurrenceId: "20261221T140000Z", uid: "u",
            summary: "Dentist", start: instant("2026-12-21T23:30:00Z"), end: instant("2026-12-22T00:30:00Z"),
            allDay: false, place: nil, link: nil
        ).userInfo
        let target = PushTapTarget(userInfo: info, timeZone: berlin)
        let key = MVEventKey(objectId: "3f2b8c1e-5d4a-4e6f-9a7b-0c1d2e3f4a5b", recurrenceId: "20261221T140000Z")
        XCTAssertEqual(target, .calendarEvent(key, day: MVCalendarDay(year: 2026, month: 12, day: 22)))
        XCTAssertEqual(target.path, [.calendar, .calendarEvent(key)])
        // On a phone that does not show the calendar it opens what an unknown alert always did.
        XCTAssertEqual(target.resolved(calendarShown: false, userInfo: info), .notifications)
    }

    func testAnEventNotSavedYetOpensFromTheQueue() {
        let info = ReminderFacts(
            reminderId: "mvl-u7|o-15@20261222T111500Z", firesAt: instant("2026-12-22T11:15:00Z"), objectId: nil,
            recurrenceId: nil, uid: "u7", summary: "Call", start: instant("2026-12-22T11:30:00Z"),
            end: instant("2026-12-22T12:00:00Z"), allDay: false, place: nil, link: nil
        ).userInfo
        XCTAssertEqual(
            PushTapTarget(userInfo: info, timeZone: berlin).path,
            [.calendar, .calendarEvent(MVEventKey(objectId: "queued:u7", recurrenceId: nil))])
    }

    func testAnInvitationOpensItsEventTheListOrOnAPhoneWithoutTheCalendarItsMail() {
        let message = UUID()
        let object = UUID().uuidString.lowercased()
        let filed = [
            "kind": "invitation", "object_id": object, "message_id": message.uuidString.lowercased(),
            "start": "2026-12-21T14:30:00Z", "all_day": "false",
        ]
        XCTAssertEqual(
            PushTapTarget(userInfo: filed, timeZone: berlin).path,
            [.calendar, .calendarEvent(MVEventKey(objectId: object, recurrenceId: nil))])
        let unfiled = ["kind": "invitation", "message_id": message.uuidString.lowercased()]
        let target = PushTapTarget(userInfo: unfiled, timeZone: berlin)
        XCTAssertEqual(target.path, [.calendar, .calendarInvitations])
        XCTAssertEqual(target.resolved(calendarShown: false, userInfo: unfiled), .message(message))
        XCTAssertEqual(target.resolved(calendarShown: true, userInfo: unfiled), .calendarInvitations(message: message))
        // The list opens on that invitation's row, which the list finds by its mail.
        XCTAssertEqual(target.resolved(calendarShown: true, userInfo: unfiled).invitationsRow, .message(message))
        XCTAssertNil(PushTapTarget(userInfo: filed, timeZone: berlin).invitationsRow)
    }

    func testTheQueuesNoticeOpensTheCalendarOnTheWaitingEventsDay() {
        let target = PushTapTarget(userInfo: ["kind": "calendar_queue", "day": "2026-12-22"], timeZone: berlin)
        XCTAssertEqual(target.path, [.calendar])
        XCTAssertEqual(target.calendarDay, MVCalendarDay(year: 2026, month: 12, day: 22))
    }

    func testTheButtonsDoWhatTheySay() {
        let object = UUID().uuidString.lowercased()
        XCTAssertEqual(
            PushNotificationAction(identifier: PushNotificationKeys.acceptAction, userInfo: ["object_id": object]),
            .answer(MVEventKey(objectId: object, recurrenceId: nil), accept: true))
        XCTAssertEqual(
            PushNotificationAction(identifier: PushNotificationKeys.declineAction, userInfo: ["object_id": object]),
            .answer(MVEventKey(objectId: object, recurrenceId: nil), accept: false))
        XCTAssertEqual(
            PushNotificationAction(
                identifier: PushNotificationKeys.joinAction, userInfo: ["link": "https://meet.google.com/abc"]),
            .open(URL(string: "https://meet.google.com/abc")!))
        guard
            case .open(let maps)? = PushNotificationAction(
                identifier: PushNotificationKeys.directionsAction,
                userInfo: ["place": "Praxis Dr. Weber, Theaterstr. 12"])
        else { return XCTFail("Directions opens the maps app") }
        XCTAssertEqual(maps.host, "maps.apple.com")
        XCTAssertEqual(
            PushNotificationAction(identifier: PushNotificationKeys.remindLaterAction, userInfo: [:]), .remindLater)
        XCTAssertEqual(
            PushNotificationAction(identifier: PushNotificationKeys.markReadAction, userInfo: [:]), .markRead)
    }
}
