import Foundation

#if DEBUG

    /// The fixture servers of the invitations list, event search and the calendar settings: every
    /// date relative to the run's `now`, the events those screens are drawn for, and writes kept in
    /// memory so a change reads back.
    public enum MVCalendarListsFixtures {
        private static func id(_ n: Int) -> UUID {
            UUID(uuidString: String(format: "ca1e0000-0000-4000-8000-%012x", n))!
        }

        private static func day(_ offset: Int, _ hour: Int, _ minute: Int = 0, now: Date, calendar: Calendar) -> Date {
            let start = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: start)!
        }

        static let mira = EventOrganizer(email: "mira.klein@example.com", cn: "Mira Klein")

        /// What waits in the design's drawing: two answers owed (one of them a series overlapping
        /// the Dentist), a change by the organizer, an invitation forwarded into no calendar; two
        /// set aside and one from mail marked as spam, which are not counted. Four are counted,
        /// the number the calendar's fixture server gives for the line and the badge.
        public static func invitations(now: Date, calendar: Calendar = .current) -> [InvitationItem] {
            let corpus = CalendarContactsFixtureCorpus.make(now: now, calendar: calendar)
            let dentist = corpus.events.first { $0.objectId == CalendarContactsFixtureCorpus.nextObjectId }
            let planningStart = now.addingTimeInterval(88 * 60)
            let overlaps =
                dentist.map {
                    [
                        EventOverlap(
                            objectId: $0.objectId, recurrenceId: nil, summary: $0.summary, start: $0.dtstart,
                            end: $0.dtend, calendarId: $0.calendarId)
                    ]
                } ?? []
            func at(_ offset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
                day(offset, hour, minute, now: now, calendar: calendar)
            }
            let work = CalendarContactsFixtureCorpus.workCalendarId
            let personal = CalendarContactsFixtureCorpus.personalCalendarId
            return [
                InvitationItem(
                    item: "event:\(CalendarContactsFixtureCorpus.invitationObjectId.uuidString.lowercased())",
                    kind: .needsAnswer, uid: "planning@example.com", summary: "Quarterly planning Q1",
                    start: planningStart, end: planningStart.addingTimeInterval(3600), organizer: mira,
                    objectId: CalendarContactsFixtureCorpus.invitationObjectId, calendarId: work,
                    rrule: "FREQ=MONTHLY;INTERVAL=3", overlaps: overlaps),
                InvitationItem(
                    item: "event:\(id(0x1a1).uuidString.lowercased())", kind: .needsAnswer,
                    uid: "housewarming@example.com", summary: "Mira's housewarming", start: at(17, 19),
                    end: at(17, 23), organizer: mira, objectId: id(0x1a1), calendarId: personal),
                InvitationItem(
                    item: "mail:\(id(0x30).uuidString.lowercased()):INBOX:4711", kind: .pendingReview,
                    status: "pending_review", messageId: id(0x1b1), method: "REQUEST", uid: "offsite@example.org",
                    summary: "Offsite kick-off", start: at(21, 10), end: at(21, 12), oldStart: at(20, 9),
                    oldEnd: at(20, 11), organizer: EventOrganizer(email: "ada@example.org", cn: "Ada Lovelace"),
                    fromAddr: "ada@example.org", objectId: id(0x1a2), calendarId: work),
                InvitationItem(
                    item: "mail:\(id(0x30).uuidString.lowercased()):INBOX:4712", kind: .unfiled, status: "unlinked",
                    messageId: id(0x1b2), method: "REQUEST", uid: "bookclub@example.com", summary: "Book club: January",
                    start: at(30, 19, 30), end: at(30, 21),
                    organizer: EventOrganizer(email: "clara.neumann@example.com", cn: "Clara Neumann"),
                    fromAddr: "ben@example.com"),
                InvitationItem(
                    item: "event:\(id(0x1a3).uuidString.lowercased())", kind: .needsAnswer, uid: "demo@example.com",
                    summary: "Vendor demo", start: at(6, 11), end: at(6, 12),
                    organizer: EventOrganizer(email: "sales@vendor.example.net", cn: "Vendor sales"),
                    objectId: id(0x1a3), calendarId: work, setAside: true),
                InvitationItem(
                    item: "event:\(id(0x1a4).uuidString.lowercased())", kind: .needsAnswer, uid: "allhands@example.com",
                    summary: "All-hands", start: at(9, 16), end: at(9, 17),
                    organizer: EventOrganizer(email: "office@example.com", cn: "Office"), objectId: id(0x1a4),
                    calendarId: work, rrule: "FREQ=MONTHLY;BYDAY=1FR", setAside: true),
                InvitationItem(
                    item: "event:\(id(0x1a5).uuidString.lowercased())", kind: .needsAnswer,
                    uid: "webinar@example.net", summary: "Exclusive webinar: grow your reach", start: at(3, 18),
                    end: at(3, 19), organizer: EventOrganizer(email: "promo@example.net", cn: nil),
                    objectId: id(0x1a5), calendarId: personal, fromSpam: true),
            ]
        }

        /// The invitations server: the list, "Not now" and filing, in memory; `unreachable` answers
        /// nothing at all; `failing` answers every read with a server error.
        public actor InvitationsBackend: MVInvitationsBackend {
            private var items: [InvitationItem]
            private let unreachable: Bool
            private let failing: Bool

            public init(items: [InvitationItem], unreachable: Bool = false, failing: Bool = false) {
                self.items = items
                self.unreachable = unreachable
                self.failing = failing
            }

            private func check() throws {
                if unreachable { throw URLError(.notConnectedToInternet) }
                if failing { throw MVError.detail("The list could not be read", statusCode: 500) }
            }

            public func invitations() async throws -> InvitationListResponse {
                try check()
                return InvitationListResponse(items: items, count: items.filter { !$0.setAside && !$0.fromSpam }.count)
            }

            public func setInvitationsAside(_ keys: [String], setAside: Bool) async throws -> Int {
                try check()
                items = items.map { keys.contains($0.item) ? $0.withSetAside(setAside) : $0 }
                return items.filter { !$0.setAside && !$0.fromSpam }.count
            }

            public func importInvitation(messageId: UUID, _ request: ImportInvitationRequest) async throws -> Invitation
            {
                try check()
                guard let item = items.first(where: { $0.messageId == messageId }) else {
                    throw MVError.detail("Invitation not found", statusCode: 404)
                }
                items.removeAll { $0.messageId == messageId }
                return Invitation(
                    messageId: messageId, method: .request, status: .imported, uid: item.uid, summary: item.summary,
                    dtstart: item.start, dtend: item.end, allDay: item.allDay, location: nil, organizer: item.organizer,
                    ownAddress: "sam@example.com", sequence: 1, calendarId: request.calendarId ?? item.calendarId,
                    calendarName: nil, objectId: item.objectId, error: nil, ownReply: nil, fromAddr: item.fromAddr)
            }
        }

        // MARK: - Search

        /// Events only search finds: past ones, next year's, one with the word in its notes and one
        /// with it in a guest's name, around the corpus's Dentist today.
        public static func searchEvents(now: Date, calendar: Calendar = .current) -> [EventInstance] {
            func event(
                _ n: Int, _ summary: String, start: Date, minutes: Int, location: String? = nil,
                description: String? = nil, rrule: String? = nil, attendees: [EventAttendee] = [],
                calendarId: UUID = CalendarContactsFixtureCorpus.personalCalendarId
            ) -> EventInstance {
                EventInstance(
                    objectId: id(n), recurrenceId: nil, calendarId: calendarId, uid: "search-\(n)@example.com",
                    summary: summary, dtstart: start, dtend: start.addingTimeInterval(TimeInterval(minutes * 60)),
                    tz: calendar.timeZone.identifier, allDay: false, location: location, description: description,
                    status: .confirmed, sequence: 0, rrule: rrule, organizer: nil, attendees: attendees, partstat: nil,
                    isRecurring: rrule != nil, isException: false, pending: false, syncError: nil, ownReply: nil,
                    sourceMessageId: nil, readOnly: false, transparency: .opaque)
            }
            func at(_ offset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
                day(offset, hour, minute, now: now, calendar: calendar)
            }
            let corpus = CalendarContactsFixtureCorpus.make(now: now, calendar: calendar).events
            return corpus + [
                event(0x1c1, "Dentist: check-up", start: at(176, 9, 30), minutes: 30, location: "Praxis Dr. Weber"),
                event(0x1c2, "Dentist", start: at(-14, 10), minutes: 45, location: "Praxis Dr. Weber"),
                event(0x1c3, "Dentist: check-up", start: at(-190, 9, 30), minutes: 30, location: "Praxis Dr. Weber"),
                event(
                    0x1c4, "Call insurance", start: at(-330, 16), minutes: 15,
                    description: "Ask about the invoice from the dentist from November and the second claim."),
                event(
                    0x1c5, "Team breakfast", start: at(-415, 8, 30), minutes: 60, rrule: "FREQ=MONTHLY;COUNT=6",
                    attendees: [
                        EventAttendee(
                            email: "a.dentist@example.org", cn: "A. Dentist", partstat: .accepted, role: .reqParticipant
                        )
                    ], calendarId: CalendarContactsFixtureCorpus.workCalendarId),
            ]
        }

        /// The search server: the corpus and the search-only events, searched by the phone's own
        /// rule; `truncated` says a hit may be missing; `unreachable` answers nothing at all;
        /// `pageFails` answers the first three hits as a first page and refuses the next one.
        public struct SearchBackend: MVEventSearchBackend {
            let events: [EventInstance]
            let calendars: [MVCalendar]
            let now: Date
            let truncated: Bool
            let unreachable: Bool
            let pageFails: Bool
            /// Objects whose calendar the person hid, as the server reports them.
            let hidden: Set<UUID>

            public init(
                now: Date, calendar: Calendar = .current, truncated: Bool = false, unreachable: Bool = false,
                pageFails: Bool = false
            ) {
                self.pageFails = pageFails
                events = MVCalendarListsFixtures.searchEvents(now: now, calendar: calendar)
                calendars = CalendarContactsFixtureCorpus.make(now: now, calendar: calendar).calendars
                self.now = now
                self.truncated = truncated
                self.unreachable = unreachable
                hidden = [MVCalendarListsFixtures.id(0x1c5)]
            }

            public func searchEvents(query: String, cursor: String?, limit: Int, timeZone: TimeZone) async throws
                -> EventSearchResponse
            {
                if unreachable { throw URLError(.notConnectedToInternet) }
                let hits = MVEventSearchStore.search(query, events: events, calendars: calendars, now: now).map {
                    hidden.contains($0.objectId) ? $0.inHiddenCalendar() : $0
                }
                if pageFails {
                    if cursor != nil { throw MVError.detail("The search failed", statusCode: 500) }
                    return EventSearchResponse(hits: Array(hits.prefix(3)), nextCursor: "page-2")
                }
                return EventSearchResponse(hits: Array(hits.prefix(limit)), nextCursor: nil, truncated: truncated)
            }
        }

        // MARK: - Settings

        public actor SettingsBackend: MVCalendarSettingsBackend {
            private var settings: MVCalendarSettings

            public init(settings: MVCalendarSettings) {
                self.settings = settings
            }

            public func getCalendarSettings() async throws -> MVCalendarSettings { settings }

            public func updateCalendarSettings(_ update: MVCalendarSettingsUpdate) async throws -> MVCalendarSettings {
                settings = MVCalendarSettings(
                    defaultEventDurationMinutes: update.defaultEventDurationMinutes
                        ?? settings.defaultEventDurationMinutes,
                    defaultCalendarId: update.defaultCalendarId ?? settings.defaultCalendarId,
                    defaultReminderMinutes: update.defaultReminderMinutes ?? settings.defaultReminderMinutes)
                return settings
            }
        }
    }

    extension EventSearchHit {
        func inHiddenCalendar() -> EventSearchHit {
            EventSearchHit(
                objectId: objectId, recurrenceId: recurrenceId, calendarId: calendarId, uid: uid, summary: summary,
                dtstart: dtstart, dtend: dtend, tz: tz, allDay: allDay, location: location, status: status,
                rrule: rrule,
                isRecurring: isRecurring, organizer: organizer, partstat: partstat, upcoming: upcoming,
                calendarHidden: true, match: match)
        }
    }

#endif
