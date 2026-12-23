import Foundation

#if DEBUG

    /// A calendar server for fixture runs, scripted into the states the fixture table cannot
    /// express: a first sync under way, a server that cannot be reached, one that fails, months
    /// that never finish loading, a month the server could not finish. It answers from the shared
    /// corpus (through `base`, the real API client over the fixture table, when one is given), plus
    /// events further out than the corpus reaches, so the List has something beyond the first
    /// weeks and at its far edge.
    public struct MVCalendarFixtureBackend: MVCalendarBackend {
        public enum Behaviour: Sendable {
            case answering
            /// Every request fails as if the phone were offline.
            case unreachable
            /// Every events request fails with a server error.
            case failing
            /// Months after this one never finish loading.
            case holding(after: MVCalendarMonth)
            /// The Work calendar's first read is still under way: only the other calendars'
            /// events of the first range arrive; later months never finish.
            case firstSync
        }

        private let base: (any MVCalendarBackend)?
        private let behaviour: Behaviour
        private let corpus: CalendarContactsFixtureCorpus.Corpus
        private let extras: [EventInstance]
        private let truncatedMonths: Set<MVCalendarMonth>
        private let invitations: Int?
        /// Events the server answers 404 for when asked for them alone: deleted on another device
        /// after the List read them.
        private let deletedObjectIds: Set<UUID>
        /// Every write is refused with this reason, the server's own words for it.
        private let writeRefusal: String?
        /// Events whose organizer's change or cancellation by mail waits to be applied.
        private let heldChanges: [UUID: MVHeldChange]
        private let timeZone: TimeZone

        /// `pageEvents` adds the events the event page's screens are drawn for (`pageEvents(now:calendar:)`).
        public init(
            base: (any MVCalendarBackend)? = nil, behaviour: Behaviour, now: Date = Date(),
            calendar: Calendar = .current, truncatedMonths: Set<MVCalendarMonth> = [], invitations: Int? = 4,
            deletedObjectIds: Set<UUID> = [], pageEvents: Bool = false, writeRefusal: String? = nil,
            heldChanges: [UUID: MVHeldChange] = [:]
        ) {
            self.base = base
            self.behaviour = behaviour
            corpus = CalendarContactsFixtureCorpus.make(now: now, calendar: calendar)
            extras =
                Self.extras(now: now, calendar: calendar)
                + (pageEvents ? Self.pageEvents(now: now, calendar: calendar) : [])
            self.truncatedMonths = truncatedMonths
            self.invitations = invitations
            self.deletedObjectIds = deletedObjectIds
            self.writeRefusal = writeRefusal
            self.heldChanges = heldChanges
            timeZone = calendar.timeZone
        }

        /// The event as the server names it while a change or cancellation by mail is held.
        private func held(_ event: EventInstance) -> EventInstance {
            guard let change = heldChanges[event.objectId] else { return event }
            var held = event
            held.heldChange = change
            return held
        }

        public func calendars() async throws -> [MVCalendar] {
            if case .unreachable = behaviour { throw URLError(.notConnectedToInternet) }
            if case .firstSync = behaviour {
                return corpus.calendars.map { item in
                    item.id == CalendarContactsFixtureCorpus.workCalendarId ? Self.syncing(item) : item
                }
            }
            if let base { return try await base.calendars() }
            return corpus.calendars
        }

        public func calendarLinks() async throws -> CalendarLinksOut {
            if case .unreachable = behaviour { throw URLError(.notConnectedToInternet) }
            if let base { return try await base.calendarLinks() }
            return corpus.links
        }

        public func events(from: MVCalendarMonth, through: MVCalendarMonth, timeZone: TimeZone) async throws
            -> MVCalendarRangeAnswer
        {
            switch behaviour {
            case .unreachable:
                throw URLError(.notConnectedToInternet)
            case .failing:
                throw MVError.detail("The calendar service failed to answer.", statusCode: 500)
            case .holding(let after) where through > after:
                try await Task.sleep(for: .seconds(3600))
            case .firstSync where from > Self.month(of: Date(), timeZone: timeZone):
                try await Task.sleep(for: .seconds(3600))
            default:
                break
            }
            var events = extras
            if let base, case .answering = behaviour {
                events += try await base.events(from: from, through: through, timeZone: timeZone).events
            } else {
                events += corpus.events
            }
            if case .firstSync = behaviour {
                events = events.filter { $0.calendarId != CalendarContactsFixtureCorpus.workCalendarId }
            }
            let range = from...through
            let touching = events.filter { event in
                MVCalendarCache.touchedMonths(event, timeZone: timeZone).contains { range.contains($0) }
            }
            return MVCalendarRangeAnswer(
                events: touching.map(held), truncatedMonths: truncatedMonths.filter(range.contains))
        }

        public func event(objectId: UUID, recurrenceId: String?, timeZone: TimeZone) async throws -> EventInstance {
            switch behaviour {
            case .unreachable: throw URLError(.notConnectedToInternet)
            case .failing: throw MVError.detail("The calendar service failed to answer.", statusCode: 500)
            case .holding: try await Task.sleep(for: .seconds(3600))
            default: break
            }
            let key = MVEventKey(objectId: objectId.uuidString.lowercased(), recurrenceId: recurrenceId)
            guard !deletedObjectIds.contains(objectId),
                let found = (extras + corpus.events).first(where: { $0.id == key })
            else { throw MVError.detail("Event not found", statusCode: 404) }
            return held(found)
        }

        /// Answers a create as the server would, with the guests it mailed; nothing is kept, so
        /// the next read no longer has it.
        public func createEvent(_ request: EventCreateRequest) async throws -> EventInstance {
            try checkWrite()
            let start = CalendarTimeRules.instant(wire: request.dtstart, timeZone: timeZone) ?? Date()
            let end = CalendarTimeRules.instant(wire: request.dtend, timeZone: timeZone) ?? start
            let guests = request.attendees ?? []
            return EventInstance(
                objectId: UUID(), recurrenceId: nil, calendarId: request.calendarId,
                uid: request.uid ?? UUID().uuidString, summary: request.summary, dtstart: start, dtend: end,
                tz: request.tz, allDay: request.allDay, location: request.location, description: request.description,
                status: .confirmed, sequence: 0, rrule: request.rrule,
                organizer: guests.isEmpty ? nil : EventOrganizer(email: "sam@example.com", cn: "Sam Berger"),
                attendees: guests.map {
                    EventAttendee(email: $0.email, cn: $0.cn, partstat: .needsAction, role: .reqParticipant)
                },
                partstat: nil, isRecurring: request.rrule != nil, isException: false, pending: true, syncError: nil,
                ownReply: nil, sourceMessageId: request.sourceMessageId, readOnly: false,
                reminders: request.reminders ?? [], transparency: request.transparency ?? .opaque,
                mailed: EventMailOut(invited: request.notify == false ? [] : guests.map(\.email)))
        }

        /// Answers a change with the event it was asked about at the times it was sent, every guest
        /// told unless `notify` is off.
        public func updateEvent(objectId: UUID, _ request: EventUpdateRequest) async throws -> EventInstance {
            try checkWrite()
            let key = MVEventKey(objectId: objectId.uuidString.lowercased(), recurrenceId: request.recurrenceId)
            guard
                let found = (extras + corpus.events).first(where: {
                    $0.id == key || ($0.objectId == objectId && request.recurrenceId == nil)
                })
            else { throw MVError.detail("Event not found", statusCode: 404) }
            let guests = found.attendees.map(\.email).filter { $0 != found.organizer?.email }
            return EventInstance(
                objectId: found.objectId, recurrenceId: found.recurrenceId,
                calendarId: request.calendarId ?? found.calendarId,
                uid: found.uid, summary: request.summary ?? found.summary,
                dtstart: request.dtstart.flatMap { CalendarTimeRules.instant(wire: $0, timeZone: timeZone) }
                    ?? found.dtstart,
                dtend: request.dtend.flatMap { CalendarTimeRules.instant(wire: $0, timeZone: timeZone) } ?? found.dtend,
                tz: found.tz, allDay: found.allDay, location: request.location ?? found.location,
                description: request.description ?? found.description, status: found.status,
                sequence: found.sequence + 1,
                rrule: found.rrule, organizer: found.organizer, attendees: found.attendees, partstat: found.partstat,
                isRecurring: found.isRecurring, isException: request.scope == .this, pending: true, syncError: nil,
                ownReply: found.ownReply, sourceMessageId: found.sourceMessageId, readOnly: false,
                reminders: request.reminders ?? found.reminders,
                transparency: request.transparency ?? found.transparency,
                url: found.url, mailed: EventMailOut(updated: request.notify == false ? [] : guests))
        }

        /// Answers a delete with every guest sent a cancellation unless `notify` is off.
        public func deleteEvent(objectId: UUID, _ request: EventDeleteRequest?) async throws -> EventMailOut? {
            try checkWrite()
            guard request?.notify != false,
                let found = (extras + corpus.events).first(where: { $0.objectId == objectId })
            else {
                return EventMailOut()
            }
            return EventMailOut(cancelled: found.attendees.map(\.email).filter { $0 != found.organizer?.email })
        }

        public func calendarSettings() async throws -> MVCalendarSettings {
            if case .unreachable = behaviour { throw URLError(.notConnectedToInternet) }
            return MVCalendarSettings(
                defaultEventDurationMinutes: 60, defaultCalendarId: nil, defaultReminderMinutes: 15)
        }

        private func checkWrite() throws {
            if case .unreachable = behaviour { throw URLError(.notConnectedToInternet) }
            if let writeRefusal { throw MVError.detail(writeRefusal, statusCode: 400) }
        }

        public func openInvitationCount() async throws -> Int? {
            if case .unreachable = behaviour { throw URLError(.notConnectedToInternet) }
            return invitations
        }

        private static func month(of date: Date, timeZone: TimeZone) -> MVCalendarMonth {
            MVWallClock(date, in: timeZone).day.calendarMonth
        }

        private static func syncing(_ calendar: MVCalendar) -> MVCalendar {
            MVCalendar(
                id: calendar.id, davAccountId: calendar.davAccountId, davAccountName: calendar.davAccountName,
                displayName: calendar.displayName, color: calendar.color, colorOverride: calendar.colorOverride,
                isVisible: calendar.isVisible, isEnabled: calendar.isEnabled, readOnly: calendar.readOnly,
                identityId: calendar.identityId, intake: calendar.intake,
                supportedComponents: calendar.supportedComponents, holdsEvents: calendar.holdsEvents,
                syncError: nil, initialSyncDone: false, totalCount: calendar.totalCount,
                defaultReminderMinutes: calendar.defaultReminderMinutes, remindersEnabled: calendar.remindersEnabled,
                resolvedDefaultReminderMinutes: calendar.resolvedDefaultReminderMinutes)
        }

        /// The minute a fixture run's calendar takes as its start: 14:02 on the run's own day, where
        /// the phone is, the minute the design draws its screens at. Today's events are placed around
        /// it, so every run shows the same day, whenever it runs: two events over, one running, the
        /// next within the hour and an evening still to come.
        public static func designNow(onDayOf real: Date, calendar: Calendar) -> Date {
            calendar.date(bySettingHour: 14, minute: 2, second: 0, of: real)!
        }

        // MARK: - Further out than the corpus

        public static let haircutObjectId = UUID(uuidString: "ca1e0000-0000-4000-8000-000000000401")!
        public static let passportObjectId = UUID(uuidString: "ca1e0000-0000-4000-8000-000000000402")!
        static let standupId = UUID(uuidString: "ca1e0000-0000-4000-8000-000000000403")!
        static let boulderingId = UUID(uuidString: "ca1e0000-0000-4000-8000-000000000404")!

        /// The two weekly series carried on past the corpus's three weeks to two months, a haircut in a
        /// little over three weeks, and two events near the List's far edge: an all-day reminder of
        /// a passport expiring 22 months out and a climbing evening on the edge's last weeks.
        static func extras(now: Date, calendar: Calendar) -> [EventInstance] {
            let start = calendar.startOfDay(for: now)
            func at(_ days: Int, _ hour: Int, _ minute: Int = 0) -> Date {
                let day = calendar.date(byAdding: .day, value: days, to: start)!
                return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
            }
            func event(
                _ id: UUID, _ summary: String, calendar calendarId: UUID, start: Date, end: Date, allDay: Bool = false,
                location: String? = nil, rrule: String? = nil, reminders: [EventReminder] = []
            ) -> EventInstance {
                EventInstance(
                    objectId: id, recurrenceId: rrule == nil ? nil : MVCalendarFixtureBackend.recurrenceId(start),
                    calendarId: calendarId, uid: "\(id.uuidString.lowercased())@example.com", summary: summary,
                    dtstart: start, dtend: end, tz: allDay ? nil : calendar.timeZone.identifier, allDay: allDay,
                    location: location, description: nil, status: .confirmed, sequence: 0, rrule: rrule,
                    organizer: nil, partstat: nil, isRecurring: rrule != nil, isException: false, pending: false,
                    syncError: nil, ownReply: nil, sourceMessageId: nil, readOnly: false, reminders: reminders,
                    transparency: .opaque)
            }
            var events: [EventInstance] = []
            for offset in 22...60 {
                let weekday = calendar.component(.weekday, from: at(offset, 12))
                if weekday != 1, weekday != 7 {
                    events.append(
                        event(
                            standupId, "Standup", calendar: CalendarContactsFixtureCorpus.workCalendarId,
                            start: at(offset, 9), end: at(offset, 9, 15), location: "https://meet.example.com/standup",
                            rrule: "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"))
                }
                if offset % 7 == 0 {
                    events.append(
                        event(
                            boulderingId, "Bouldering", calendar: CalendarContactsFixtureCorpus.climbingCalendarId,
                            start: at(offset, 18), end: at(offset, 20), location: "Kletterhalle Aachen",
                            rrule: "FREQ=WEEKLY"))
                }
            }
            events.append(
                event(
                    haircutObjectId, "Haircut", calendar: CalendarContactsFixtureCorpus.personalCalendarId,
                    start: at(23, 17, 30), end: at(23, 18, 15), location: "Salon Nord"))

            let edge = calendar.date(byAdding: .month, value: 24, to: start)!
            let passportDay = calendar.date(byAdding: .month, value: -2, to: edge)!
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(identifier: "UTC")!
            let parts = calendar.dateComponents([.year, .month, .day], from: passportDay)
            let passportStart = utc.date(from: parts)!
            events.append(
                event(
                    passportObjectId, "Passport expires", calendar: CalendarContactsFixtureCorpus.personalCalendarId,
                    start: passportStart, end: passportStart.addingTimeInterval(86_400), allDay: true,
                    reminders: [EventReminder(offsetMinutes: -7 * 1440)]))
            for weeksBefore in 0..<3 {
                let day = calendar.date(byAdding: .day, value: -7 * weeksBefore, to: edge)!
                let evening = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: day)!
                events.append(
                    event(
                        boulderingId, "Bouldering", calendar: CalendarContactsFixtureCorpus.climbingCalendarId,
                        start: evening, end: evening.addingTimeInterval(2 * 3600), location: "Kletterhalle Aachen",
                        rrule: "FREQ=WEEKLY"))
            }
            return events
        }

        // MARK: - The event page's screens

        public static let budgetReviewObjectId = UUID(uuidString: "ca1e0000-0000-4000-8000-000000000501")!
        public static let trainObjectId = UUID(uuidString: "ca1e0000-0000-4000-8000-000000000502")!
        public static let familyDinnerObjectId = UUID(uuidString: "ca1e0000-0000-4000-8000-000000000503")!

        /// An invitation to a monthly series from Mira tomorrow, not answered yet, with a video
        /// link and the mail it came in; a train journey of the person's own in two days with two
        /// reminders, the booking's link and the mail it was made from; and a weekly dinner Ben
        /// organizes, this one moved, declined, the answer not sent and the last change not kept.
        public static func pageEvents(now: Date, calendar: Calendar) -> [EventInstance] {
            let start = calendar.startOfDay(for: now)
            func at(_ days: Int, _ hour: Int, _ minute: Int = 0) -> Date {
                let day = calendar.date(byAdding: .day, value: days, to: start)!
                return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
            }
            func guest(_ name: String, _ email: String, _ partstat: MVPartstat) -> EventAttendee {
                EventAttendee(email: email, cn: name, partstat: partstat, role: .reqParticipant)
            }
            let mira = EventOrganizer(email: "mira.klein@example.com", cn: "Mira Klein")
            let ben = EventOrganizer(email: "ben@example.com", cn: "Ben Fischer")
            let budgetStart = at(1, 15, 30)
            let dinnerStart = at(5, 19)
            return [
                EventInstance(
                    objectId: budgetReviewObjectId, recurrenceId: recurrenceId(budgetStart),
                    calendarId: CalendarContactsFixtureCorpus.workCalendarId, uid: "budget-review@example.com",
                    summary: "Budget review", dtstart: budgetStart, dtend: budgetStart.addingTimeInterval(3600),
                    tz: calendar.timeZone.identifier, allDay: false, location: "Room Kopenhagen, 3rd floor",
                    description: "Numbers for Q1 first, then hiring.\nJoin: https://meet.google.com/abc-defg-hij",
                    status: .confirmed, sequence: 2,
                    rrule: "FREQ=MONTHLY;BYMONTHDAY=\(calendar.component(.day, from: budgetStart))", organizer: mira,
                    attendees: [
                        guest("Mira Klein", "mira.klein@example.com", .accepted),
                        guest("Sam Berger", "sam@example.com", .needsAction),
                        guest("Ben Fischer", "ben@example.com", .needsAction),
                        guest("Ada Lovelace", "ada@example.org", .needsAction),
                    ], partstat: .needsAction, isRecurring: true, isException: false, pending: false, syncError: nil,
                    ownReply: nil, sourceMessageId: UUID(uuidString: "ca1e0000-0000-4000-8000-000000000511")!,
                    readOnly: false, transparency: .opaque),
                EventInstance(
                    objectId: trainObjectId, recurrenceId: nil,
                    calendarId: CalendarContactsFixtureCorpus.personalCalendarId, uid: "train-utrecht@example.com",
                    summary: "Aachen Hbf → Utrecht Centraal", dtstart: at(2, 8, 12), dtend: at(2, 10, 47),
                    tz: calendar.timeZone.identifier, allDay: false,
                    location: "Aachen Hbf\nBahnhofplatz 2a, 52064 Aachen",
                    description: "Seat 54, coach 7. Change in Venlo, 9 minutes. Service: +49 30 2970",
                    status: .confirmed,
                    sequence: 0, rrule: nil, organizer: nil, partstat: nil, isRecurring: false, isException: false,
                    pending: false, syncError: nil, ownReply: nil,
                    sourceMessageId: UUID(uuidString: "ca1e0000-0000-4000-8000-000000000512")!, readOnly: false,
                    reminders: [EventReminder(offsetMinutes: -60), EventReminder(offsetMinutes: -1440)],
                    transparency: .opaque, url: "https://www.ns.nl/en/journeyplanner", reminds: true),
                EventInstance(
                    objectId: familyDinnerObjectId, recurrenceId: recurrenceId(at(5, 18)),
                    calendarId: CalendarContactsFixtureCorpus.personalCalendarId, uid: "family-dinner@example.com",
                    summary: "Family dinner", dtstart: dinnerStart, dtend: dinnerStart.addingTimeInterval(2 * 3600),
                    tz: calendar.timeZone.identifier, allDay: false, location: "Pontstraße 40, Aachen",
                    description: nil,
                    status: .confirmed, sequence: 3, rrule: "FREQ=WEEKLY", organizer: ben,
                    attendees: [
                        guest("Ben Fischer", "ben@example.com", .accepted),
                        guest("Sam Berger", "sam@example.com", .declined),
                    ], partstat: .declined, isRecurring: true, isException: true, pending: false,
                    syncError: "The calendar server kept its own version.",
                    ownReply: OwnReply(
                        partstat: .declined, outboxId: UUID(uuidString: "ca1e0000-0000-4000-8000-000000000513")!,
                        outboxStatus: "dead", error: "Connection refused", updatedAt: now.addingTimeInterval(-3600)),
                    sourceMessageId: nil, readOnly: false, transparency: .opaque),
            ]
        }

        static func recurrenceId(_ start: Date) -> String {
            let seconds = Int(start.timeIntervalSince1970)
            let day = MVCalendarDay(dayNumber: Int(floor(Double(seconds) / 86400)))
            let rest = seconds - day.dayNumber * 86400
            return String(
                format: "%04d%02d%02dT%02d%02d%02dZ", day.year, day.month, day.day, rest / 3600, rest / 60 % 60,
                rest % 60)
        }

        /// The copy a phone keeps after reading the three months from today `savedAgo` earlier.
        public static func savedCopy(now: Date, calendar: Calendar, savedAgo: TimeInterval, pageEvents: Bool = false)
            -> MVCalendarCopy
        {
            let corpus = CalendarContactsFixtureCorpus.make(now: now, calendar: calendar)
            let first = MVWallClock(now, in: calendar.timeZone).day.calendarMonth
            var cache = MVCalendarCache()
            let page = pageEvents ? Self.pageEvents(now: now, calendar: calendar) : []
            cache.apply(
                MVCalendarRangeAnswer(events: corpus.events + extras(now: now, calendar: calendar) + page),
                for: first...first.adding(months: 2), at: now.addingTimeInterval(-savedAgo),
                timeZone: calendar.timeZone)
            return MVCalendarCopy(cache: cache, calendars: corpus.calendars, links: corpus.links, invitationCount: 4)
        }

        /// Two events made on the phone while offline: one waiting for a connection tonight, one the
        /// server refused because its calendar is read-only.
        public static func queuedEvents(now: Date, calendar: Calendar) -> [MVQueuedEvent] {
            let start = calendar.startOfDay(for: now)
            func at(_ hour: Int, _ minute: Int) -> Date {
                calendar.date(bySettingHour: hour, minute: minute, second: 0, of: start)!
            }
            func queued(_ uid: String, _ summary: String, _ calendarId: UUID, _ from: Date, _ to: Date) -> MVQueuedEvent
            {
                let times = CalendarTimeRules.createTimed(
                    start: MVWallClock(from, in: calendar.timeZone), end: MVWallClock(to, in: calendar.timeZone),
                    timeZone: calendar.timeZone)
                return MVQueuedEvent(
                    uid: uid, calendarId: calendarId, summary: summary, times: times, allDay: false, start: from,
                    end: to, createdAt: now.addingTimeInterval(-15 * 60))
            }
            var refused = queued(
                "5d0b8a1e-0000-4000-8000-000000000002", "Collect the parcel",
                CalendarContactsFixtureCorpus.sharedCalendarId, at(21, 30), at(21, 45))
            // The server's own words for a write into a read-only calendar.
            refused.state = .refused(reason: "This calendar is read-only")
            return [
                queued(
                    "5d0b8a1e-0000-4000-8000-000000000001", "Call the landlord",
                    CalendarContactsFixtureCorpus.personalCalendarId, at(20, 30), at(21, 0)),
                refused,
            ]
        }
    }

#endif
