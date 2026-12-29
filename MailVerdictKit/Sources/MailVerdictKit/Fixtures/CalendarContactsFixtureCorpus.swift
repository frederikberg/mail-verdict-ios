import Foundation

#if DEBUG

    /// Invented calendars, events, contacts and the servers behind them for a fixture-mode run to
    /// draw. Every date is relative to the moment of the run (`now`), so today is always in the
    /// middle of it: one event is running, one starts within the hour, one waits for an answer,
    /// and the week around holds series, an all-day span, an event across midnight, a cancelled
    /// event of a read-only calendar in another time zone, free time, a write the server has not
    /// confirmed and one it replaced. The contacts cover a full card, a birthday today and one this
    /// week, a read-only address book, a name starting with a digit, a contact with a photo, one
    /// with a very long name and one with no name at all.
    ///
    /// The fixture table matches method and path only, so every month request answers with the
    /// whole set; a store that keeps months apart merges by `EventInstance.id` as it must for the
    /// real server, which returns a multi-day event in every month it touches. Write routes answer
    /// with a canned record and change nothing.
    public enum CalendarContactsFixtureCorpus {

        public struct Corpus: Sendable {
            public let davAccounts: [DavAccountResponse]
            public let calendars: [MVCalendar]
            public let events: [EventInstance]
            public let links: CalendarLinksOut
            public let settings: MVCalendarSettings
            public let addressbooks: [AddressbookSummaryResponse]
            public let contacts: [ContactResponse]
            public let groups: [ContactGroupOut]
        }

        private static func id(_ n: Int) -> UUID {
            UUID(uuidString: String(format: "ca1e0000-0000-4000-8000-%012x", n))!
        }

        public static let homeServerId = id(0x01)
        public static let studioServerId = id(0x02)
        public static let identityId = id(0x10)
        public static let personalCalendarId = id(0x11)
        public static let workCalendarId = id(0x12)
        public static let climbingCalendarId = id(0x13)
        public static let todosCalendarId = id(0x14)
        /// Shared by a colleague: read-only.
        public static let sharedCalendarId = id(0x15)
        /// A to-do list: holds no events and is not shown.
        public static let shoppingListId = id(0x16)
        public static let personalAddressbookId = id(0x20)
        public static let sharedAddressbookId = id(0x21)

        /// The event the design's detail screen is drawn for: four guests, a video-call link, a
        /// place, a reminder and notes with a link, in a series.
        public static let designReviewObjectId = id(0x101)
        /// Waits for an answer from the person.
        public static let invitationObjectId = id(0x102)
        /// Cancelled, in the read-only calendar, created in another time zone.
        public static let cancelledObjectId = id(0x103)
        public static let todoObjectId = id(0x104)
        public static let standupObjectId = id(0x105)
        public static let runningObjectId = id(0x106)
        public static let nextObjectId = id(0x107)
        public static let allDaySpanObjectId = id(0x108)
        public static let pendingObjectId = id(0x109)
        public static let replacedObjectId = id(0x10a)
        public static let overnightObjectId = id(0x10b)
        /// Ada's lunch the person answered Tentative.
        public static let teamLunchObjectId = id(0x10f)

        /// The full card of the person page: two numbers, two addresses, a postal address, a
        /// birthday with its year.
        public static let lenaContactId = id(0x201)
        /// Her birthday is today.
        public static let claraContactId = id(0x202)
        /// His birthday is within the week; the year is not known.
        public static let felixContactId = id(0x203)
        /// In the read-only address book.
        public static let sharedContactId = id(0x204)
        /// Carries a photo of her own, which `contactPhotoPath` serves.
        public static let photoContactId = id(0x211)
        /// A name of sixty characters, a long company and a long mail address.
        public static let longNameContactId = id(0x212)
        /// No name, no company, no mail: a phone number is all there is.
        public static let namelessContactId = id(0x213)
        public static var contactPhotoPath: String { "/api/contacts/\(photoContactId)/photo" }

        // MARK: - Building

        /// `allDayStack` adds the three days of `allDayStackDay`, which hold many all-day events: on for
        /// the screens that picture them (`c3-allday…`), off for every other, whose pictures stay as
        /// they are.
        public static func make(
            now: Date = Date(), calendar: Calendar = .current, allDayStack: Bool = showsAllDayStack()
        ) -> Corpus {
            let builder = Builder(now: now, calendar: calendar, allDayStack: allDayStack)
            return Corpus(
                davAccounts: builder.davAccounts, calendars: builder.calendars, events: builder.events,
                links: builder.links, settings: builder.settings, addressbooks: builder.addressbooks,
                contacts: builder.contacts, groups: builder.groups)
        }

        /// Whether this launch pictures the days full of all-day events.
        public static func showsAllDayStack(screen: String? = MVFixtureLaunch.targetScreenId()) -> Bool {
            screen?.hasPrefix("c3-allday") == true
        }

        /// How many days after today the first of the three all-day days is: the third day of the
        /// week after next, so the three share one week whichever day it starts on, and none is a
        /// Sunday (the free Sunday of c9-5) or near the corpus' other all-day events. The days hold
        /// 2, 4 and 6 all-day events: a vacation over all three, a stand-in over the last two, an
        /// invitation not answered, a monthly payday, a holiday of a read-only calendar, a to-do and
        /// Jonas Albrecht's birthday.
        public static func allDayStackDay(now: Date, calendar: Calendar = .current) -> Int {
            let weekday = calendar.component(.weekday, from: now)
            let toNextWeek = (calendar.firstWeekday - weekday + 7) % 7
            return (toNextWeek == 0 ? 7 : toNextWeek) + 7 + 2
        }

        private struct Builder {
            let now: Date
            let calendar: Calendar
            let allDayStack: Bool

            private let sam = EventOrganizer(email: "sam@example.com", cn: "Sam Berger")

            // MARK: Time

            private func day(_ offset: Int) -> Date {
                calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
            }

            private func at(_ dayOffset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
                calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day(dayOffset))!
            }

            private func minutes(_ n: Int) -> Date { now.addingTimeInterval(TimeInterval(n * 60)) }

            /// Midnight UTC of the calendar day that is `offset` days from today where the person is.
            private func utcDay(_ offset: Int) -> Date {
                let parts = calendar.dateComponents([.year, .month, .day], from: day(offset))
                var utc = Calendar(identifier: .gregorian)
                utc.timeZone = TimeZone(identifier: "UTC")!
                return utc.date(from: parts)!
            }

            private func recurrenceId(_ start: Date, allDay: Bool) -> String {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = TimeZone(identifier: "UTC")
                formatter.dateFormat = allDay ? "yyyyMMdd" : "yyyyMMdd'T'HHmmss'Z'"
                return formatter.string(from: start)
            }

            private var weekdayCode: String {
                ["SU", "MO", "TU", "WE", "TH", "FR", "SA"][calendar.component(.weekday, from: now) - 1]
            }

            // MARK: Servers and calendars

            var davAccounts: [DavAccountResponse] {
                let synced = now.addingTimeInterval(-90)
                return [
                    DavAccountResponse(
                        id: homeServerId, name: "Home server",
                        discoveryUrl: "https://cloud.example.com/remote.php/dav/",
                        username: "sam", isActive: true, state: "active", stateError: nil, lastPolledAt: synced,
                        collections: [
                            collection(personalCalendarId, "Personal", "calendar", 212, synced),
                            collection(workCalendarId, "Work", "calendar", 640, synced),
                            collection(climbingCalendarId, "Climbing", "calendar", 96, synced),
                            collection(todosCalendarId, "Todos", "calendar", 41, synced),
                            collection(shoppingListId, "Shopping", "calendar", 0, synced),
                            collection(personalAddressbookId, "Personal", "addressbook", 14, synced),
                        ], createdAt: now.addingTimeInterval(-86_400 * 200), updatedAt: synced),
                    DavAccountResponse(
                        id: studioServerId, name: "Studio Kaltwasser", discoveryUrl: "https://dav.studio.example.org/",
                        username: "sam@studio.example.org", isActive: true, state: "active", stateError: nil,
                        lastPolledAt: synced,
                        collections: [
                            collection(sharedCalendarId, "Work (shared)", "calendar", 58, synced),
                            collection(sharedAddressbookId, "Studio", "addressbook", 2, synced),
                        ], createdAt: now.addingTimeInterval(-86_400 * 90), updatedAt: synced),
                ]
            }

            private func collection(_ id: UUID, _ name: String, _ kind: String, _ count: Int, _ synced: Date)
                -> DavCollectionSummary
            {
                DavCollectionSummary(
                    id: id, kind: kind, displayName: name, syncTier: "hot", initialSyncDone: true, totalCount: count,
                    backfillTotal: count, lastSyncedAt: synced)
            }

            var calendars: [MVCalendar] {
                [
                    cal(personalCalendarId, homeServerId, "Home server", "Personal", "#0d9488", identity: true),
                    cal(workCalendarId, homeServerId, "Home server", "Work", "#2563eb", identity: true),
                    cal(climbingCalendarId, homeServerId, "Home server", "Climbing", "#65a30d"),
                    cal(todosCalendarId, homeServerId, "Home server", "Todos", "#a78bfa"),
                    cal(
                        sharedCalendarId, studioServerId, "Studio Kaltwasser", "Work (shared)", "#2563eb",
                        readOnly: true),
                    cal(
                        shoppingListId, homeServerId, "Home server", "Shopping", "", enabled: false,
                        holdsEvents: false),
                ]
            }

            private func cal(
                _ id: UUID, _ server: UUID, _ serverName: String, _ name: String, _ color: String,
                identity: Bool = false, readOnly: Bool = false, enabled: Bool = true, holdsEvents: Bool = true
            ) -> MVCalendar {
                MVCalendar(
                    id: id, davAccountId: server, davAccountName: serverName, displayName: name, color: color,
                    colorOverride: nil, isVisible: true, isEnabled: enabled, readOnly: readOnly,
                    identityId: identity ? identityId : nil, intake: identity ? .importAndLink : .none,
                    supportedComponents: holdsEvents ? ["VEVENT"] : ["VTODO"], holdsEvents: holdsEvents,
                    syncError: nil, initialSyncDone: true, totalCount: 0, defaultReminderMinutes: nil,
                    remindersEnabled: nil, resolvedDefaultReminderMinutes: readOnly ? nil : 15)
            }

            var links: CalendarLinksOut {
                CalendarLinksOut(
                    baseRevision: 3,
                    rows: [
                        CalendarLinkRowOut(
                            identityId: identityId, identityAddress: "sam@example.com", accountId: id(0x30),
                            calendarIds: [personalCalendarId, workCalendarId],
                            receivesInvitationsCalendarId: personalCalendarId)
                    ])
            }

            var settings: MVCalendarSettings {
                MVCalendarSettings(
                    defaultEventDurationMinutes: 30, defaultCalendarId: personalCalendarId, defaultReminderMinutes: 15)
            }

            // MARK: Events

            private func attendee(_ name: String, _ email: String, _ partstat: MVPartstat) -> EventAttendee {
                EventAttendee(email: email, cn: name, partstat: partstat, role: .reqParticipant)
            }

            private func event(
                _ objectId: UUID, _ summary: String, calendar calendarId: UUID, start: Date, end: Date,
                allDay: Bool = false, tz: String? = nil, location: String? = nil, description: String? = nil,
                status: MVEventStatus = .confirmed, rrule: String? = nil, recurrence: String? = nil,
                organizer: EventOrganizer? = nil, attendees: [EventAttendee] = [], partstat: MVPartstat? = nil,
                pending: Bool = false, syncError: String? = nil, readOnly: Bool = false,
                reminders: [EventReminder] = [], transparency: MVEventTransparency = .opaque
            ) -> EventInstance {
                EventInstance(
                    objectId: objectId, recurrenceId: recurrence, calendarId: calendarId,
                    uid: "\(objectId.uuidString.lowercased())@example.com", summary: summary, dtstart: start,
                    dtend: end, tz: allDay ? nil : (tz ?? calendar.timeZone.identifier), allDay: allDay,
                    location: location, description: description, status: status, sequence: 0, rrule: rrule,
                    organizer: organizer, attendees: attendees, partstat: partstat, isRecurring: rrule != nil,
                    isException: false, pending: pending, syncError: syncError, ownReply: nil, sourceMessageId: nil,
                    readOnly: readOnly, reminders: reminders, transparency: transparency)
            }

            /// One instance per day in `days` that satisfies `include`, sharing one object id.
            private func series(
                _ objectId: UUID, _ summary: String, calendar calendarId: UUID, days: ClosedRange<Int>,
                include: (Int) -> Bool, hour: Int, minute: Int = 0, lasting: Int, rrule: String,
                location: String? = nil, organizer: EventOrganizer? = nil, attendees: [EventAttendee] = [],
                partstat: MVPartstat? = nil, description: String? = nil, reminders: [EventReminder] = []
            ) -> [EventInstance] {
                days.filter(include).map { offset in
                    let start = at(offset, hour, minute)
                    return event(
                        objectId, summary, calendar: calendarId, start: start,
                        end: start.addingTimeInterval(TimeInterval(lasting * 60)), location: location,
                        description: description, rrule: rrule, recurrence: recurrenceId(start, allDay: false),
                        organizer: organizer, attendees: attendees, partstat: partstat, reminders: reminders)
                }
            }

            private func isWeekday(_ offset: Int) -> Bool {
                let weekday = calendar.component(.weekday, from: day(offset))
                return weekday != 1 && weekday != 7
            }

            var events: [EventInstance] {
                var all: [EventInstance] = []
                all += series(
                    standupObjectId, "Standup", calendar: workCalendarId, days: -7...21, include: isWeekday,
                    hour: 9, lasting: 15, rrule: "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR",
                    location: "https://meet.example.com/standup")
                // On today's weekday, so today always has an evening still to come, as drawn.
                all += series(
                    id(0x10c), "Bouldering", calendar: climbingCalendarId, days: -7...21,
                    include: { $0 % 7 == 0 }, hour: 18, lasting: 120,
                    rrule: "FREQ=WEEKLY;BYDAY=\(weekdayCode)", location: "Kletterhalle Aachen")

                let designStart = at(0, 11)
                let guests = [
                    attendee("Sam Berger", "sam@example.com", .accepted),
                    attendee("Mira Klein", "mira.klein@example.com", .accepted),
                    attendee("Ben Fischer", "ben@example.com", .tentative),
                    attendee("Ada Lovelace", "ada@example.org", .needsAction),
                ]
                all.append(
                    event(
                        designReviewObjectId,
                        "Design review: navigation for calendar and contacts on the phone, round two",
                        calendar: workCalendarId, start: designStart, end: designStart.addingTimeInterval(90 * 60),
                        location: "Room Kopenhagen, 3rd floor\nBüchel 12, 52062 Aachen",
                        description:
                            "Second pass over the bottom bar. Mockups: https://docs.example.com/design/nav-2\n\nJoin: https://zoom.us/j/99887766554",
                        rrule: "FREQ=WEEKLY;INTERVAL=2;BYDAY=\(weekdayCode)",
                        recurrence: recurrenceId(designStart, allDay: false), organizer: sam, attendees: guests,
                        partstat: .accepted, reminders: [EventReminder(offsetMinutes: -15)]))

                let runningStart = minutes(-32)
                all.append(
                    event(
                        runningObjectId, "1:1 with Mira", calendar: workCalendarId, start: runningStart,
                        end: runningStart.addingTimeInterval(60 * 60), location: "https://meet.example.com/mira",
                        organizer: sam,
                        attendees: [
                            attendee("Sam Berger", "sam@example.com", .accepted),
                            attendee("Mira Klein", "mira.klein@example.com", .accepted),
                        ], partstat: .accepted))
                let nextStart = minutes(58)
                all.append(
                    event(
                        nextObjectId, "Dentist", calendar: personalCalendarId, start: nextStart,
                        end: nextStart.addingTimeInterval(45 * 60), location: "Praxis Dr. Weber, Theaterstr. 12",
                        reminders: [EventReminder(offsetMinutes: -30)]))

                let planningStart = minutes(88)
                all.append(
                    event(
                        invitationObjectId, "Quarterly planning Q1", calendar: workCalendarId, start: planningStart,
                        end: planningStart.addingTimeInterval(60 * 60), location: "Room Oslo",
                        organizer: EventOrganizer(email: "mira.klein@example.com", cn: "Mira Klein"),
                        attendees: [
                            attendee("Mira Klein", "mira.klein@example.com", .accepted),
                            attendee("Sam Berger", "sam@example.com", .needsAction),
                        ], partstat: .needsAction))

                all.append(
                    event(
                        id(0x10d), "Haircut", calendar: personalCalendarId, start: at(2, 17, 30), end: at(2, 18, 15),
                        location: "Salon Nord"))
                all.append(
                    event(
                        id(0x10e), "Sprint review", calendar: workCalendarId, start: at(1, 14), end: at(1, 15),
                        organizer: EventOrganizer(email: "ben@example.com", cn: "Ben Fischer"),
                        attendees: [attendee("Sam Berger", "sam@example.com", .declined)], partstat: .declined))
                all.append(
                    event(
                        teamLunchObjectId, "Team lunch", calendar: workCalendarId, start: at(3, 12), end: at(3, 13, 30),
                        location: "Mensa",
                        organizer: EventOrganizer(email: "ada@example.org", cn: "Ada Lovelace"),
                        attendees: [attendee("Sam Berger", "sam@example.com", .tentative)], partstat: .tentative))

                all.append(
                    event(
                        allDaySpanObjectId, "Conference in Lisbon", calendar: personalCalendarId, start: utcDay(2),
                        end: utcDay(5), allDay: true, location: "Lisbon"))
                all.append(
                    event(
                        overnightObjectId, "Night train to Vienna", calendar: personalCalendarId, start: at(4, 22, 30),
                        end: at(5, 6), location: "Aachen Hbf"))

                let cancelledStart = at(3, 16)
                // Made in another zone than the phone's: Lisbon, or New York on a phone whose zone
                // has Lisbon's offset (a test runner on UTC), so the page always has a second time.
                let lisbon = TimeZone(identifier: "Europe/Lisbon")!
                let otherZone =
                    lisbon.secondsFromGMT(for: cancelledStart) == calendar.timeZone.secondsFromGMT(for: cancelledStart)
                    ? "America/New_York" : "Europe/Lisbon"
                all.append(
                    event(
                        cancelledObjectId, "Team wrap-up", calendar: sharedCalendarId, start: cancelledStart,
                        end: cancelledStart.addingTimeInterval(30 * 60), tz: otherZone, status: .cancelled,
                        organizer: EventOrganizer(email: "ada@example.org", cn: "Ada Lovelace"),
                        attendees: [attendee("Ada Lovelace", "ada@example.org", .accepted)], readOnly: true))

                all.append(
                    event(
                        todoObjectId, "Renew passport", calendar: todosCalendarId, start: at(3, 10), end: at(3, 10, 30),
                        transparency: .transparent))
                all.append(
                    event(
                        id(0x110), "Book train to Utrecht", calendar: todosCalendarId, start: utcDay(3),
                        end: utcDay(4), allDay: true, transparency: .transparent))

                all.append(
                    event(
                        pendingObjectId, "Call plumber", calendar: personalCalendarId, start: at(1, 17),
                        end: at(1, 17, 30), pending: true))
                all.append(
                    event(
                        replacedObjectId, "Parents' visit", calendar: personalCalendarId, start: at(2, 11),
                        end: at(2, 13),
                        syncError: "Your last change to this event was replaced by the server's own version."))

                if allDayStack { all += allDayStackEvents }
                return all.sorted { ($0.dtstart, $0.summary) < ($1.dtstart, $1.summary) }
            }

            private var stackDay: Int { CalendarContactsFixtureCorpus.allDayStackDay(now: now, calendar: calendar) }

            /// The three days full of all-day events (`allDayStackDay`).
            private var allDayStackEvents: [EventInstance] {
                let first = stackDay
                func allDay(_ n: Int, _ summary: String, _ calendarId: UUID, from: Int, days: Int = 1) -> EventInstance
                {
                    event(
                        id(0x120 + n), summary, calendar: calendarId, start: utcDay(first + from),
                        end: utcDay(first + from + days), allDay: true)
                }
                let payday = utcDay(first + 2)
                return [
                    allDay(0, "Vacation", personalCalendarId, from: 0, days: 3),
                    allDay(1, "No meetings", workCalendarId, from: 0),
                    allDay(2, "Stand-in for Mira", workCalendarId, from: 1, days: 2),
                    allDay(3, "Recycling pickup", personalCalendarId, from: 1),
                    event(
                        id(0x124), "Ada's farewell", calendar: workCalendarId, start: utcDay(first + 1),
                        end: utcDay(first + 2), allDay: true,
                        organizer: EventOrganizer(email: "ada@example.org", cn: "Ada Lovelace"),
                        attendees: [attendee("Sam Berger", "sam@example.com", .needsAction)], partstat: .needsAction),
                    event(
                        id(0x125), "Payday", calendar: personalCalendarId, start: payday,
                        end: payday.addingTimeInterval(86_400), allDay: true, rrule: "FREQ=MONTHLY",
                        recurrence: recurrenceId(payday, allDay: true)),
                    event(
                        id(0x126), "Public holiday", calendar: sharedCalendarId, start: utcDay(first + 2),
                        end: utcDay(first + 3), allDay: true, readOnly: true),
                    event(
                        id(0x127), "Pick up the bike", calendar: todosCalendarId, start: utcDay(first + 2),
                        end: utcDay(first + 3), allDay: true, transparency: .transparent),
                ]
            }

            // MARK: Contacts

            var addressbooks: [AddressbookSummaryResponse] {
                [
                    AddressbookSummaryResponse(
                        id: personalAddressbookId, davAccountId: homeServerId, davAccountName: "Home server",
                        displayName: "Personal", readOnly: false, totalCount: contacts.count - 1),
                    AddressbookSummaryResponse(
                        id: sharedAddressbookId, davAccountId: studioServerId, davAccountName: "Studio Kaltwasser",
                        displayName: "Studio", readOnly: true, totalCount: 1),
                ]
            }

            private func birthday(daysFromToday offset: Int, year: Int?) -> String {
                let parts = calendar.dateComponents([.year, .month, .day], from: day(offset))
                let monthDay = String(format: "%02d-%02d", parts.month!, parts.day!)
                return year.map { "\($0)-\(monthDay)" } ?? "--\(monthDay)"
            }

            private func contact(
                _ id: UUID, _ name: String, organization: String? = nil, title: String? = nil,
                emails: [(String, String?)] = [], phones: [(String, String?)] = [], address: String? = nil,
                birthday: String? = nil, categories: [String] = [], urls: [String] = [], notes: String? = nil,
                book: UUID = personalAddressbookId, nameParts: ContactNameIO? = nil,
                addressParts: ContactAddressIO? = nil, photo: ContactPhotoOut? = nil
            ) -> ContactResponse {
                let shared = book == sharedAddressbookId
                return ContactResponse(
                    id: id, addressbookId: book, addressbookName: shared ? "Studio" : "Personal", readOnly: shared,
                    summary: name, emails: emails.map { ContactEmailIO(email: $0.0, type: $0.1) },
                    organization: organization, title: title,
                    phones: phones.map { ContactPhoneIO(number: $0.0, type: $0.1) },
                    addresses: addressParts.map { [$0] } ?? address.map { [ContactAddressIO(label: "home", text: $0)] }
                        ?? [],
                    birthday: birthday, urls: urls, notes: notes, categories: categories, photo: photo,
                    name: nameParts ?? ContactNameIO(family: name))
            }

            var contacts: [ContactResponse] {
                let thisYear = calendar.component(.year, from: now)
                return [
                    contact(
                        id(0x205), "Ada Lovelace", organization: "Analytical Engines Ltd",
                        emails: [("ada@example.org", "work")], categories: ["Work"]),
                    contact(id(0x206), "Anna Schmitz", emails: [("anna.schmitz@example.com", nil)]),
                    contact(
                        id(0x207), "Ben Fischer", organization: "Fischer Immobilien",
                        emails: [("ben@example.com", "work")], categories: ["Work"]),
                    contact(id(0x208), "Bikeshop Example", emails: [("service@bikeshop.example.com", "work")]),
                    contact(
                        claraContactId, "Clara Neumann", emails: [("clara.neumann@example.com", "private")],
                        birthday: birthday(daysFromToday: 0, year: thisYear - 34), categories: ["Family"]),
                    contact(
                        id(0x209), "Dr. Petra Weber", organization: "Zahnarztpraxis Dr. Weber",
                        phones: [("+49 241 555 0188", "work")]),
                    contact(
                        felixContactId, "Felix Brandt", organization: "Brandt & Söhne",
                        emails: [("felix@example.com", "private")],
                        birthday: birthday(daysFromToday: 4, year: nil), categories: ["Climbing"]),
                    contact(
                        id(0x20a), "Jonas Krause", organization: "Heizung Krause",
                        emails: [("jonas@heizung-krause.example", "work")], phones: [("+49 241 555 0100", "work")]),
                    contact(
                        lenaContactId, "Lena Hofmann", organization: "Studio Kaltwasser", title: "Product designer",
                        emails: [
                            ("lena.hofmann@example.com", "private"), ("lena@studio-kaltwasser.example.org", "work"),
                        ],
                        phones: [("+49 171 555 0142", "mobile"), ("+49 241 555 0100", "work")],
                        birthday: "1992-03-12", categories: ["Family", "Work"],
                        urls: ["https://lena-hofmann.example.com"],
                        notes: "Vegetarian. Has the key to the climbing hall locker (no. 214).",
                        nameParts: ContactNameIO(given: "Lena", family: "Hofmann"),
                        addressParts: ContactAddressIO(
                            label: "home", text: "Lothringerstraße 61, Aachen, 52070, Germany",
                            street: "Lothringerstraße 61", postalCode: "52070", city: "Aachen", country: "Germany")),
                    contact(
                        id(0x20b), "Mira Klein", organization: "Studio Kaltwasser",
                        emails: [("mira.klein@example.com", "work")], phones: [("+49 171 555 0177", "mobile")],
                        categories: ["Work"], urls: ["mira-klein.example.com/weblog"]),
                    contact(
                        id(0x210), "Jonas Albrecht", organization: "Webwerk GmbH",
                        emails: [("jonas.albrecht@webwerk.example", "work")],
                        birthday: allDayStack ? birthday(daysFromToday: stackDay + 2, year: 1988) : nil),
                    contact(id(0x20c), "Opa Heinz", phones: [("+49 2402 555 011", "home")], categories: ["Family"]),
                    contact(
                        id(0x20d), "Rosa Lindqvist", emails: [("rosa@example.com", "private")],
                        categories: ["Climbing"]),
                    contact(
                        id(0x20e), "Tom Okafor", emails: [("tom.okafor@example.com", nil)], categories: ["Climbing"]),
                    contact(id(0x20f), "42 Taxi Aachen", phones: [("+49 241 555 4242", "work")]),
                    contact(
                        sharedContactId, "Studio front desk", organization: "Studio Kaltwasser",
                        emails: [("desk@studio.example.org", "work")], book: sharedAddressbookId),
                    contact(
                        photoContactId, "Amara Osei", organization: "Kulturhaus Aachen", title: "Programme lead",
                        emails: [("amara.osei@example.org", "work")], phones: [("+49 171 555 0163", "mobile")],
                        categories: ["Family"],
                        nameParts: ContactNameIO(given: "Amara", family: "Osei"),
                        photo: ContactPhotoOut(kind: "embedded", url: contactPhotoPath, version: "1")),
                    contact(
                        longNameContactId, "Maximiliane Alexandra Freifrau von Hohenstein-Wittgenstein",
                        organization: "Stiftung für Denkmalpflege und Kulturlandschaft im Rheinland",
                        title: "Leiterin der Abteilung Baudenkmäler und historische Gärten",
                        emails: [
                            ("maximiliane.von-hohenstein-wittgenstein@denkmalstiftung-rheinland.example.org", "work")
                        ],
                        phones: [("+49 221 555 0170 4412", "work")], birthday: birthday(daysFromToday: 6, year: nil),
                        nameParts: ContactNameIO(
                            given: "Maximiliane Alexandra", family: "Hohenstein-Wittgenstein", prefix: "Freifrau von")),
                    contact(namelessContactId, "", phones: [("+49 160 555 0123", "cell")]),
                ]
            }

            var groups: [ContactGroupOut] {
                let all = contacts
                func count(_ category: String) -> Int { all.filter { $0.categories.contains(category) }.count }
                return [
                    ContactGroupOut(
                        id: "category:Climbing", name: "Climbing", kind: "category", count: count("Climbing")),
                    ContactGroupOut(id: "category:Family", name: "Family", kind: "category", count: count("Family")),
                    ContactGroupOut(id: "category:Work", name: "Work", kind: "category", count: count("Work")),
                    ContactGroupOut(
                        id: "group_card:\(id(0x300).uuidString)", name: "Book club", kind: "group_card", count: 4),
                ]
            }
        }

        // MARK: - Routes

        /// Answers every route the calendar and contacts models call in a fixture run. `now` is
        /// the run's one fixture clock, never the device's: the table is shared, the last
        /// registration wins, and every calendar screen reads its events from it.
        public static func register(now: Date, calendar: Calendar = .current) {
            let corpus = make(now: now, calendar: calendar)
            let encoder = JSONEncoder.mvDefault

            func answer<T: Encodable>(_ method: String, _ path: String, _ value: T) {
                let data = (try? encoder.encode(value)) ?? Data()
                MVFixtureURLProtocol.register(method: method, path: path) { data }
            }
            func noContent(_ path: String) {
                MVFixtureURLProtocol.register(method: "DELETE", path: path, status: 204) { Data() }
            }

            answer("GET", "/api/dav-accounts", corpus.davAccounts)
            answer("POST", "/api/dav-accounts", corpus.davAccounts[0])
            for account in corpus.davAccounts {
                let path = "/api/dav-accounts/\(account.id)"
                answer("GET", path, account)
                answer("PATCH", path, account)
                noContent(path)
                answer("POST", "\(path)/sync", DavSyncRequested(status: "sync_requested", davAccountId: account.id))
            }

            answer("GET", "/api/calendars", corpus.calendars)
            answer("POST", "/api/calendars", corpus.calendars[0])
            for item in corpus.calendars {
                answer("PATCH", "/api/calendars/\(item.id)", item)
                noContent("/api/calendars/\(item.id)")
            }
            answer("GET", "/api/calendar/links", corpus.links)
            answer("PUT", "/api/calendar/links", corpus.links)
            answer("GET", "/api/settings/calendar", corpus.settings)
            answer("PUT", "/api/settings/calendar", corpus.settings)

            answer("GET", "/api/calendar/events", EventListResponse(events: corpus.events))
            answer("POST", "/api/calendar/events", corpus.events[0])
            var seen: Set<UUID> = []
            for event in corpus.events where seen.insert(event.objectId).inserted {
                let page = corpus.events.first { $0.objectId == event.objectId && !$0.isRecurring } ?? event
                let path = "/api/calendar/events/\(event.objectId)"
                answer("GET", path, page)
                answer("PATCH", path, page)
                noContent(path)
                answer("POST", "\(path)/respond", page)
            }

            answer("GET", "/api/addressbooks", corpus.addressbooks)
            answer("POST", "/api/addressbooks", corpus.addressbooks[0])
            answer(
                "POST", "/api/contacts/list",
                ContactListResponse(contacts: corpus.contacts, hasMore: false, nextCursor: nil))
            answer("POST", "/api/contacts", corpus.contacts[0])
            answer("GET", "/api/contacts/groups", ContactGroupsResponse(groups: corpus.groups))
            MVFixtureURLProtocol.register(method: "POST", path: "/api/contacts/resolve") { Data("null".utf8) }
            for contact in corpus.contacts {
                let path = "/api/contacts/\(contact.id)"
                answer("GET", path, contact)
                answer("PATCH", path, contact)
                noContent(path)
            }
        }
    }

#endif
