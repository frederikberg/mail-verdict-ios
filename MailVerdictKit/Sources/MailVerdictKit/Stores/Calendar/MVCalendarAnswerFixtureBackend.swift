import Foundation

#if DEBUG

    /// A calendar server for the fixture screens of answering and of the calendars sheet: the
    /// answering fixture server's events, with the invitations those screens are drawn for, and
    /// writes kept in memory, so an answer, a reminder or a calendar changed in a fixture run
    /// reads back the way the server would answer it.
    public struct MVCalendarAnswerFixtureBackend: MVCalendarBackend, MVCalendarWriteBackend {
        /// How the person last answered the invitations the screens show.
        public enum Story: Sendable {
            /// Nobody has answered yet.
            case unanswered
            /// Budget review accepted, its reply in the outbox in this state ("sent", "pending",
            /// "dead").
            case accepted(outboxStatus: String)
            /// Budget review accepted without telling the organizer: no reply on record.
            case acceptedSilently
        }

        public static let offsiteObjectId = UUID(uuidString: "ca1e0000-0000-4000-8000-000000000601")!
        static let offsiteMailId = UUID(uuidString: "ca1e0000-0000-4000-8000-000000000611")!
        static let planningMailId = UUID(uuidString: "ca1e0000-0000-4000-8000-000000000612")!

        private let base: MVCalendarFixtureBackend
        private let corpus: CalendarContactsFixtureCorpus.Corpus
        private let now: Date
        private let story: Story
        private let extras: [EventInstance]
        private let memory = Memory()
        /// An answer the server refuses, in its words.
        private let respondRefusal: String?
        /// A change of a calendar the server refuses, in its words.
        private let calendarRefusal: String?

        public init(
            base: MVCalendarFixtureBackend, story: Story, now: Date, calendar: Calendar, respondRefusal: String? = nil,
            calendarRefusal: String? = nil
        ) {
            self.base = base
            self.story = story
            self.now = now
            self.respondRefusal = respondRefusal
            self.calendarRefusal = calendarRefusal
            corpus = CalendarContactsFixtureCorpus.make(now: now, calendar: calendar)
            extras = [Self.offsite(now: now, calendar: calendar)]
        }

        /// Quarterly planning as one occurrence of a series every three months, overlapping the
        /// Dentist and come in by mail; Budget review as the story has it; a team offsite next week,
        /// all day, not answered yet.
        func shaped(_ event: EventInstance) -> EventInstance {
            switch event.objectId {
            case CalendarContactsFixtureCorpus.invitationObjectId:
                let dentist = corpus.events.first { $0.objectId == CalendarContactsFixtureCorpus.nextObjectId }
                return Self.rebuilt(
                    event, recurrenceId: MVCalendarFixtureBackend.recurrenceId(event.dtstart),
                    rrule: "FREQ=MONTHLY;INTERVAL=3", sourceMessageId: Self.planningMailId,
                    overlaps: dentist.map {
                        [
                            EventOverlap(
                                objectId: $0.objectId, recurrenceId: nil, summary: $0.summary, start: $0.dtstart,
                                end: $0.dtend, calendarId: $0.calendarId)
                        ]
                    } ?? [])
            case MVCalendarFixtureBackend.budgetReviewObjectId:
                if case .acceptedSilently = story {
                    return Self.rebuilt(event, partstat: .accepted, reminders: [EventReminder(offsetMinutes: -15)])
                }
                guard case .accepted(let status) = story else { return Self.rebuilt(event, overlaps: []) }
                return Self.rebuilt(
                    event, partstat: .accepted,
                    ownReply: OwnReply(
                        partstat: .accepted, outboxId: UUID(uuidString: "ca1e0000-0000-4000-8000-000000000621")!,
                        outboxStatus: status, error: status == "dead" ? "Connection refused" : nil,
                        updatedAt: now.addingTimeInterval(-60)),
                    reminders: [EventReminder(offsetMinutes: -15)])
            default:
                return event
            }
        }

        /// Quarterly planning's key as these screens read it: one occurrence of its series.
        public static func planningKey(now: Date, calendar: Calendar) -> MVEventKey {
            let event = CalendarContactsFixtureCorpus.make(now: now, calendar: calendar).events.first {
                $0.objectId == CalendarContactsFixtureCorpus.invitationObjectId
            }
            return MVEventKey(
                objectId: CalendarContactsFixtureCorpus.invitationObjectId.uuidString.lowercased(),
                recurrenceId: event.map { MVCalendarFixtureBackend.recurrenceId($0.dtstart) })
        }

        public static var offsiteKey: MVEventKey {
            MVEventKey(objectId: offsiteObjectId.uuidString.lowercased(), recurrenceId: nil)
        }

        /// A calendar taken out of the list and a read-only one only hidden, on the second server,
        /// for the calendars sheet's folded row and its hidden circle.
        func extraCalendars() -> [MVCalendar] {
            func calendar(_ id: UUID, _ name: String, _ color: String, visible: Bool, enabled: Bool) -> MVCalendar {
                MVCalendar(
                    id: id, davAccountId: CalendarContactsFixtureCorpus.studioServerId,
                    davAccountName: "Studio Kaltwasser", displayName: name, color: color, colorOverride: nil,
                    isVisible: visible, isEnabled: enabled, readOnly: true, identityId: nil, intake: .none,
                    supportedComponents: ["VEVENT"], holdsEvents: true, syncError: nil, initialSyncDone: true,
                    totalCount: 12, defaultReminderMinutes: nil, remindersEnabled: nil,
                    resolvedDefaultReminderMinutes: nil, notifyReminders: false)
            }
            return [
                calendar(
                    UUID(uuidString: "ca1e0000-0000-4000-8000-000000000631")!, "Hall opening hours", "#65a30d",
                    visible: false, enabled: true),
                calendar(
                    UUID(uuidString: "ca1e0000-0000-4000-8000-000000000632")!, "Public holidays", "#ea580c",
                    visible: true, enabled: false),
            ]
        }

        // MARK: Reading

        public func calendars() async throws -> [MVCalendar] {
            let read = try await base.calendars() + extraCalendars()
            return await memory.calendars(over: read)
        }

        public func calendarLinks() async throws -> CalendarLinksOut {
            try await base.calendarLinks()
        }

        public func events(from: MVCalendarMonth, through: MVCalendarMonth, timeZone: TimeZone) async throws
            -> MVCalendarRangeAnswer
        {
            var answer = try await base.events(from: from, through: through, timeZone: timeZone)
            let range = from...through
            let added = extras.filter { event in
                MVCalendarCache.touchedMonths(event, timeZone: timeZone).contains { range.contains($0) }
            }
            var events: [EventInstance] = []
            for event in answer.events + added { events.append(await memory.patched(shaped(event))) }
            answer.events = events
            return answer
        }

        public func event(objectId: UUID, recurrenceId: String?, timeZone: TimeZone) async throws -> EventInstance {
            if let extra = extras.first(where: { $0.objectId == objectId }) { return await memory.patched(extra) }
            if objectId == CalendarContactsFixtureCorpus.invitationObjectId {
                let plain = try await base.event(objectId: objectId, recurrenceId: nil, timeZone: timeZone)
                return await memory.patched(shaped(plain))
            }
            return await memory.patched(
                shaped(try await base.event(objectId: objectId, recurrenceId: recurrenceId, timeZone: timeZone)))
        }

        /// The occurrence named, or for a whole series its first occurrence in the coming months, as
        /// the server answers a write to a series with the series itself.
        private func instance(_ objectId: UUID, _ recurrenceId: String?) async throws -> EventInstance {
            if let found = try? await event(objectId: objectId, recurrenceId: recurrenceId, timeZone: .current) {
                return found
            }
            let month = MVWallClock(now, in: .current).day.calendarMonth
            let read = try await events(from: month, through: month.adding(months: 2), timeZone: .current)
            guard let first = read.events.first(where: { $0.objectId == objectId }) else {
                throw MVError.detail("Event not found", statusCode: 404)
            }
            return first
        }

        public func createEvent(_ request: EventCreateRequest) async throws -> EventInstance {
            try await base.createEvent(request)
        }

        public func openInvitationCount() async throws -> Int? {
            try await base.openInvitationCount()
        }

        public func deleteEvent(objectId: UUID, _ request: EventDeleteRequest?) async throws -> EventMailOut? {
            try await base.deleteEvent(objectId: objectId, request)
        }

        public func calendarSettings() async throws -> MVCalendarSettings {
            try await base.calendarSettings()
        }

        // MARK: Writing

        public func respondToEvent(objectId: UUID, _ request: RespondRequest) async throws -> EventInstance {
            if let respondRefusal { throw MVError.detail(respondRefusal, statusCode: 400) }
            let partstat = MVPartstat(rawValue: request.partstat.rawValue) ?? .accepted
            await memory.patch(objectId) { patch in
                patch.partstat = partstat
                patch.ownReply =
                    request.sendReply
                    ? OwnReply(
                        partstat: partstat, outboxId: UUID(), outboxStatus: "sent", error: nil, updatedAt: Date())
                    : nil
                if let reminders = request.reminders { patch.reminders = reminders }
            }
            return try await instance(objectId, request.recurrenceId)
        }

        public func updateEvent(objectId: UUID, _ request: EventUpdateRequest) async throws -> EventInstance {
            await memory.patch(objectId) { patch in
                if let reminders = request.reminders { patch.reminders = reminders }
                if let transparency = request.transparency { patch.transparency = transparency }
                if let calendarId = request.calendarId { patch.calendarId = calendarId }
            }
            return try await instance(objectId, request.recurrenceId)
        }

        public func updateCalendar(id: UUID, _ request: CalendarUpdateRequest) async throws -> MVCalendar {
            guard let current = try await calendars().first(where: { $0.id == id }) else {
                throw MVError.detail("Calendar not found", statusCode: 404)
            }
            if let calendarRefusal { throw MVError.detail(calendarRefusal, statusCode: 403) }
            let updated = Self.updated(current, request)
            await memory.keep(updated)
            return updated
        }

        public func createCalendar(_ request: CalendarCreateRequest) async throws -> MVCalendar {
            let server = corpus.davAccounts.first { $0.id == request.davAccountId }
            let made = MVCalendar(
                id: UUID(), davAccountId: request.davAccountId, davAccountName: server?.name ?? "",
                displayName: request.displayName, color: request.color ?? "", colorOverride: nil, isVisible: true,
                isEnabled: true, readOnly: false, identityId: nil, intake: .none, supportedComponents: ["VEVENT"],
                holdsEvents: true, syncError: nil, initialSyncDone: true, totalCount: 0, defaultReminderMinutes: nil,
                remindersEnabled: nil, resolvedDefaultReminderMinutes: 15, notifyReminders: true)
            await memory.keep(made, isNew: true)
            return made
        }

        public func getCalendarSettings() async throws -> MVCalendarSettings {
            corpus.settings
        }

        public func listDavAccounts() async throws -> [DavAccountResponse] {
            corpus.davAccounts
        }

        // MARK: The events these screens add

        /// A whole-day team offsite in a week, organized by Ada, not answered, in the Work
        /// calendar, without a reminder of its own, come in by a mail still unread.
        static func offsite(now: Date, calendar: Calendar) -> EventInstance {
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(identifier: "UTC")!
            let parts = calendar.dateComponents([.year, .month, .day], from: now.addingTimeInterval(7 * 86_400))
            let start = utc.date(from: parts)!
            return EventInstance(
                objectId: offsiteObjectId, recurrenceId: nil, calendarId: CalendarContactsFixtureCorpus.workCalendarId,
                uid: "offsite@example.org", summary: "Team offsite", dtstart: start,
                dtend: start.addingTimeInterval(86_400), tz: nil, allDay: true, location: "Haus Overbach, Jülich",
                description: nil, status: .confirmed, sequence: 0, rrule: nil,
                organizer: EventOrganizer(email: "ada@example.org", cn: "Ada Lovelace"),
                attendees: [
                    EventAttendee(email: "ada@example.org", cn: "Ada Lovelace", partstat: .accepted, role: .chair),
                    EventAttendee(
                        email: "sam@example.com", cn: "Sam Berger", partstat: .needsAction, role: .reqParticipant),
                ], partstat: .needsAction, isRecurring: false, isException: false, pending: false, syncError: nil,
                ownReply: nil, sourceMessageId: offsiteMailId, readOnly: false, transparency: .opaque, overlaps: [])
        }

        static func rebuilt(
            _ event: EventInstance, recurrenceId: String?? = nil, rrule: String?? = nil, partstat: MVPartstat?? = nil,
            ownReply: OwnReply?? = nil, sourceMessageId: UUID?? = nil, reminders: [EventReminder]? = nil,
            transparency: MVEventTransparency? = nil, calendarId: UUID? = nil, overlaps: [EventOverlap]?? = nil
        ) -> EventInstance {
            let newRule = rrule ?? event.rrule
            let newPartstat = partstat ?? event.partstat
            let undecided = newPartstat == .needsAction || newPartstat == .tentative
            return EventInstance(
                objectId: event.objectId, recurrenceId: recurrenceId ?? event.recurrenceId,
                calendarId: calendarId ?? event.calendarId, uid: event.uid, summary: event.summary,
                dtstart: event.dtstart, dtend: event.dtend, tz: event.tz, allDay: event.allDay,
                location: event.location,
                description: event.description, status: event.status, sequence: event.sequence, rrule: newRule,
                organizer: event.organizer,
                attendees: event.attendees.map { attendee in
                    guard attendee.email == "sam@example.com", let newPartstat else { return attendee }
                    return EventAttendee(
                        email: attendee.email, cn: attendee.cn, partstat: newPartstat, role: attendee.role)
                }, partstat: newPartstat, isRecurring: newRule != nil, isException: event.isException,
                pending: event.pending, syncError: event.syncError, ownReply: ownReply ?? event.ownReply,
                sourceMessageId: sourceMessageId ?? event.sourceMessageId, readOnly: event.readOnly,
                reminders: reminders ?? event.reminders, transparency: transparency ?? event.transparency,
                url: event.url, reminds: event.reminds,
                overlaps: undecided ? (overlaps ?? event.overlaps) : nil)
        }

        static func updated(_ calendar: MVCalendar, _ request: CalendarUpdateRequest) -> MVCalendar {
            let minutes = request.defaultReminderMinutes ?? calendar.defaultReminderMinutes
            let enabled = request.remindersEnabled ?? calendar.remindersEnabled
            return MVCalendar(
                id: calendar.id, davAccountId: calendar.davAccountId, davAccountName: calendar.davAccountName,
                displayName: request.displayName ?? calendar.displayName, color: calendar.color,
                colorOverride: request.colorOverride ?? calendar.colorOverride,
                isVisible: request.isVisible ?? calendar.isVisible, isEnabled: request.isEnabled ?? calendar.isEnabled,
                readOnly: calendar.readOnly, identityId: calendar.identityId, intake: calendar.intake,
                supportedComponents: calendar.supportedComponents, holdsEvents: calendar.holdsEvents,
                syncError: calendar.syncError, initialSyncDone: calendar.initialSyncDone,
                totalCount: calendar.totalCount, defaultReminderMinutes: minutes, remindersEnabled: enabled,
                resolvedDefaultReminderMinutes: enabled == false ? nil : minutes ?? 15,
                notifyReminders: request.notifyReminders.map { $0 ?? !calendar.readOnly } ?? calendar.notifyReminders)
        }

        /// What the fixture run changed, kept for the rest of the run.
        actor Memory {
            struct Patch {
                var partstat: MVPartstat?
                var ownReply: OwnReply??
                var reminders: [EventReminder]?
                var transparency: MVEventTransparency?
                var calendarId: UUID?
            }

            private var patches: [UUID: Patch] = [:]
            private var calendars: [UUID: MVCalendar] = [:]
            private var added: [MVCalendar] = []

            func patch(_ objectId: UUID, _ change: (inout Patch) -> Void) {
                var patch = patches[objectId] ?? Patch()
                change(&patch)
                patches[objectId] = patch
            }

            func patched(_ event: EventInstance) -> EventInstance {
                guard let patch = patches[event.objectId] else { return event }
                return MVCalendarAnswerFixtureBackend.rebuilt(
                    event, partstat: patch.partstat.map { .some($0) }, ownReply: patch.ownReply,
                    reminders: patch.reminders, transparency: patch.transparency, calendarId: patch.calendarId)
            }

            func keep(_ calendar: MVCalendar, isNew: Bool = false) {
                if isNew { added.append(calendar) }
                calendars[calendar.id] = calendar
            }

            func calendars(over read: [MVCalendar]) -> [MVCalendar] {
                read.map { calendars[$0.id] ?? $0 }
                    + added.filter { new in !read.contains { $0.id == new.id } }
                    .map { calendars[$0.id] ?? $0 }
            }
        }
    }

    /// The invitation mails of the fixture screens: every one unread, marked read in memory only.
    extension MVInvitationMail {
        public static let fixture = MVInvitationMail(
            state: { messageId in
                MailState(messageId: messageId, accountId: CalendarContactsFixtureCorpus.identityId, isSeen: false)
            },
            markRead: { _ in })
    }

#endif
