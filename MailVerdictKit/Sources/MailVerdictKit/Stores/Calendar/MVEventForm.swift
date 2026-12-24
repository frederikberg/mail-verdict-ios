import Foundation

/// What the event form shows and edits, in the phone's time zone: the title, all-day or the start
/// and end times, the repeat rule, the calendar, the place, the guests, the reminders, Busy or
/// Free and the notes. It is also what a draft of a new event keeps whole, so every field is plain
/// data that survives the app being closed.
public struct MVEventForm: Codable, Equatable, Sendable {

    /// A guest named on the event: an address, and the name it was picked with.
    public struct Guest: Codable, Equatable, Hashable, Sendable, Identifiable {
        public var email: String
        public var name: String?

        public init(email: String, name: String? = nil) {
            self.email = email
            self.name = name
        }

        public var id: String { email.lowercased() }
        /// The name when there is one, else the address.
        public var shown: String {
            let trimmed = name?.trimmingCharacters(in: .whitespaces) ?? ""
            return trimmed.isEmpty ? email : trimmed
        }
    }

    /// A reminder as the server stores it: minutes from the start (negative before it), or a
    /// fixed moment another client set, which the form keeps as it is.
    public struct Reminder: Codable, Equatable, Hashable, Sendable {
        public var offsetMinutes: Int?
        public var at: Date?

        public init(offsetMinutes: Int) {
            self.offsetMinutes = offsetMinutes
            at = nil
        }

        public init(at: Date) {
            offsetMinutes = nil
            self.at = at
        }

        init(_ reminder: EventReminder) {
            offsetMinutes = reminder.offsetMinutes
            at = reminder.offsetMinutes == nil ? reminder.at : nil
        }

        public var wire: EventReminder {
            at.map { EventReminder(at: $0) } ?? EventReminder(offsetMinutes: offsetMinutes ?? 0)
        }
    }

    /// The parts of the form, each changed and kept in an edit's draft as a whole.
    public enum Field: String, Codable, CaseIterable, Sendable {
        case title, when, repeatRule, calendar, place, guests, reminders, showAs, notes

        /// The field in a sentence: "the time", "the reminders".
        public var spoken: String {
            switch self {
            case .title: return "the title"
            case .when: return "the time"
            case .repeatRule: return "repeat"
            case .calendar: return "the calendar"
            case .place: return "the place"
            case .guests: return "the guests"
            case .reminders: return "the reminders"
            case .showAs: return "Busy or Free"
            case .notes: return "the notes"
            }
        }
    }

    public var title: String
    public var allDay: Bool
    public var startDay: MVCalendarDay
    /// Minutes after midnight; kept while the event is all-day, so switching back restores it.
    public var startMinute: Int
    /// The day the end falls on: for a timed event the day of its (exclusive) end time, for an
    /// all-day event its last day.
    public var endDay: MVCalendarDay
    public var endMinute: Int
    /// The rule as stored, without `RRULE:`; `nil` when the event does not repeat. A rule the
    /// form cannot show (`RepeatRule.parse` answers `nil`) is kept as it is until the person picks
    /// another.
    public var rrule: String?
    public var calendarId: UUID?
    public var place: String
    public var guests: [Guest]
    public var reminders: [Reminder]
    /// Shown as Free: the event does not block time.
    public var free: Bool
    public var notes: String
    /// The mail a new event was begun from (the quick sheet's "New event from this mail", carried
    /// on by More), which the server links the event to. Not a field of the form.
    public var sourceMessageId: UUID? = nil

    public init(
        title: String = "", allDay: Bool = true, startDay: MVCalendarDay, startMinute: Int = 9 * 60,
        endDay: MVCalendarDay? = nil, endMinute: Int? = nil, rrule: String? = nil, calendarId: UUID? = nil,
        place: String = "", guests: [Guest] = [], reminders: [Reminder] = [], free: Bool = false, notes: String = ""
    ) {
        self.title = title
        self.allDay = allDay
        self.startDay = startDay
        self.startMinute = startMinute
        let end = MVWallClock(day: startDay, minutes: startMinute + 60)
        self.endDay = endDay ?? (allDay ? startDay : end.day)
        self.endMinute = endMinute ?? end.minuteOfDay
        self.rrule = rrule
        self.calendarId = calendarId
        self.place = place
        self.guests = guests
        self.reminders = reminders
        self.free = free
        self.notes = notes
    }

    /// The event as it reads on this phone: times in `timeZone`, all-day days as the server names
    /// them (UTC days, the last one inclusive).
    public init(event: EventInstance, timeZone: TimeZone) {
        let start = MVWallClock(event.dtstart, in: timeZone)
        let end = MVWallClock(max(event.dtstart, event.dtend), in: timeZone)
        self.init(
            title: event.summary, allDay: event.allDay, startDay: start.day, startMinute: start.minuteOfDay,
            endDay: end.day, endMinute: end.minuteOfDay, rrule: event.rrule.flatMap { $0.isEmpty ? nil : $0 },
            calendarId: event.calendarId, place: event.location ?? "", guests: [], reminders: [],
            free: event.transparency == .transparent, notes: event.description ?? "")
        if event.allDay {
            let days = CalendarTimeRules.allDayDays(dtstart: event.dtstart, dtend: event.dtend)
            startDay = days.first
            endDay = days.last
            startMinute = 9 * 60
            endMinute = 10 * 60
        }
        reminders = event.reminders.map(Reminder.init)
    }

    // MARK: - Times

    public var start: MVWallClock { MVWallClock(day: startDay, minutes: startMinute) }
    public var end: MVWallClock { MVWallClock(day: endDay, minutes: endMinute) }

    /// The length in minutes of a timed event; days for an all-day one are `lastDay - startDay`.
    public var lengthMinutes: Int { end.day.days(since: start.day) * 1440 + end.minuteOfDay - start.minuteOfDay }

    /// "Ends before it starts": the end is refused in its field rather than saved.
    public var endsBeforeStart: Bool {
        allDay ? endDay < startDay : end <= start
    }

    /// A new start moves the end with it, so the event keeps its length.
    public mutating func setStart(day: MVCalendarDay, minute: Int) {
        let days = endDay.days(since: startDay)
        let length = lengthMinutes
        startDay = day
        startMinute = minute
        if allDay {
            endDay = day.adding(days: max(0, days))
        } else {
            let end = MVWallClock(day: day, minutes: minute + max(length, 0))
            endDay = end.day
            endMinute = end.minuteOfDay
        }
    }

    public mutating func setEnd(day: MVCalendarDay, minute: Int) {
        endDay = day
        endMinute = minute
    }

    /// Switching all-day keeps the times for switching back; a timed event that ends at midnight
    /// covers only the days before it.
    public mutating func setAllDay(_ on: Bool) {
        guard on != allDay else { return }
        allDay = on
        if on {
            if endMinute == 0, endDay > startDay { endDay = endDay.adding(days: -1) }
            if endDay < startDay { endDay = startDay }
        } else {
            let end = MVWallClock(day: startDay, minutes: startMinute + 60)
            if endDay <= startDay || end.day > endDay {
                endDay = end.day
                endMinute = end.minuteOfDay
            }
        }
    }

    /// The minute steps a time picker takes: five for a time on a five-minute step, one for a
    /// time someone set off it (08:12 stays exactly as it is).
    public static func minuteStep(for minute: Int) -> Int { minute % 5 == 0 ? 5 : 1 }

    static let utc = TimeZone(identifier: "UTC")!

    /// The instant a wall-clock reading names in `timeZone`, for a picker that works in `Date`s.
    public static func date(day: MVCalendarDay, minute: Int, timeZone: TimeZone) -> Date {
        MVWallClock(day: day, minutes: minute).instant(in: timeZone)
    }

    // MARK: - Repeat

    /// What the Repeat row says: "Never", a preset's or a rule's sentence, or the sentence of a
    /// stored rule the form keeps as it is.
    public func repeatText(timeZone: TimeZone) -> String {
        guard let rrule, !rrule.isEmpty else { return "Never" }
        let start = allDay ? startDay.utcMidnight : start.instant(in: timeZone)
        return RecurrenceSentence.describe(rrule: rrule, start: start, timeZone: allDay ? MVEventForm.utc : timeZone)
            ?? "Custom"
    }

    /// A stored rule the form cannot show part of: kept until another is picked.
    public func keepsUnknownRule(timeZone: TimeZone) -> Bool {
        guard let rrule, !rrule.isEmpty else { return false }
        return RepeatRule.parse(rrule, timeZone: timeZone) == nil
    }

    // MARK: - Saving

    /// Why Save cannot be pressed, said beside it; `nil` when it can.
    public func saveBlockReason(calendar: MVCalendar?) -> String? {
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Add a title" }
        guard calendarId != nil, let calendar else { return "Pick a calendar" }
        if calendar.readOnly { return "This calendar is read-only" }
        if endsBeforeStart { return "Ends before it starts" }
        return nil
    }

    /// The times as a create sends them: a timed event as its wall clock in `timeZone` with the
    /// zone's name, an all-day event as UTC days.
    public func createTimes(timeZone: TimeZone) -> CalendarTimeRules.WireTimes {
        allDay
            ? CalendarTimeRules.allDay(first: startDay, last: endDay)
            : CalendarTimeRules.createTimed(start: start, end: end, timeZone: timeZone)
    }

    /// The times as an edit sends them: instants, which the server writes in the zone the event
    /// already has.
    public func editTimes(timeZone: TimeZone) -> CalendarTimeRules.WireTimes {
        allDay
            ? CalendarTimeRules.allDay(first: startDay, last: endDay)
            : CalendarTimeRules.editTimed(start: start, end: end, timeZone: timeZone)
    }

    /// The instants the event covers, for drawing it before the server has it.
    public func instants(timeZone: TimeZone) -> (start: Date, end: Date) {
        allDay
            ? (startDay.utcMidnight, endDay.adding(days: 1).utcMidnight)
            : (start.instant(in: timeZone), end.instant(in: timeZone))
    }

    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var trimmedPlace: String { place.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// A new event's request. `uid` is made on the phone, so sending it twice creates one event.
    /// `notify` is sent as given: `false` whenever the person was not asked about mail.
    public func createRequest(
        timeZone: TimeZone, uid: String, notify: Bool, sourceMessageId: UUID? = nil
    ) -> EventCreateRequest? {
        guard let calendarId, !trimmedTitle.isEmpty else { return nil }
        let times = createTimes(timeZone: timeZone)
        return EventCreateRequest(
            calendarId: calendarId, summary: trimmedTitle, dtstart: times.dtstart, dtend: times.dtend,
            tz: times.tz, allDay: allDay, location: trimmedPlace.isEmpty ? nil : trimmedPlace,
            description: notes.isEmpty ? nil : notes, rrule: rrule,
            attendees: guests.isEmpty ? nil : guests.map { EventAttendeeIn(email: $0.email, cn: $0.name) },
            reminders: reminders.isEmpty ? nil : reminders.map(\.wire), transparency: free ? .transparent : nil,
            uid: uid, sourceMessageId: sourceMessageId, notify: notify)
    }

    /// The fields that differ from `base`.
    public func changedFields(from base: MVEventForm) -> Set<Field> {
        var fields: Set<Field> = []
        if trimmedTitle != base.trimmedTitle { fields.insert(.title) }
        if !sameWhen(as: base) { fields.insert(.when) }
        if (rrule ?? "") != (base.rrule ?? "") { fields.insert(.repeatRule) }
        if calendarId != base.calendarId { fields.insert(.calendar) }
        if trimmedPlace != base.trimmedPlace { fields.insert(.place) }
        if Set(guests.map(\.id)) != Set(base.guests.map(\.id)) { fields.insert(.guests) }
        if reminders != base.reminders { fields.insert(.reminders) }
        if free != base.free { fields.insert(.showAs) }
        if notes != base.notes { fields.insert(.notes) }
        return fields
    }

    private func sameWhen(as other: MVEventForm) -> Bool {
        guard allDay == other.allDay, startDay == other.startDay, endDay == other.endDay else { return false }
        return allDay || (startMinute == other.startMinute && endMinute == other.endMinute)
    }

    /// Whether anything differs from `base` that the person would lose by closing the form.
    public func differs(from base: MVEventForm) -> Bool { !changedFields(from: base).isEmpty }

    /// The fields of a change that are only the person's own: no guest sees them, so saving them
    /// mails nobody and asks nothing.
    public static let ownSideFields: Set<Field> = [.reminders, .showAs, .calendar]

    // MARK: - An edit's draft

    /// The fields the person changed in an edit, each whole: what an edit's draft keeps.
    public struct Changes: Codable, Equatable, Sendable {
        public struct When: Codable, Equatable, Sendable {
            public var allDay: Bool
            public var startDay: MVCalendarDay
            public var startMinute: Int
            public var endDay: MVCalendarDay
            public var endMinute: Int
        }

        /// A repeat rule set, or taken away (`nil` inside).
        public struct RuleValue: Codable, Equatable, Sendable {
            public var rrule: String?
        }

        public var title: String?
        public var when: When?
        public var repeatRule: RuleValue?
        public var calendarId: UUID?
        public var place: String?
        public var guests: [Guest]?
        public var reminders: [Reminder]?
        public var free: Bool?
        public var notes: String?

        public init() {}

        public var isEmpty: Bool { self == Changes() }
    }

    public func changes(from base: MVEventForm) -> Changes {
        var changes = Changes()
        let fields = changedFields(from: base)
        if fields.contains(.title) { changes.title = title }
        if fields.contains(.when) {
            changes.when = Changes.When(
                allDay: allDay, startDay: startDay, startMinute: startMinute, endDay: endDay, endMinute: endMinute)
        }
        if fields.contains(.repeatRule) { changes.repeatRule = Changes.RuleValue(rrule: rrule) }
        if fields.contains(.calendar) { changes.calendarId = calendarId }
        if fields.contains(.place) { changes.place = place }
        if fields.contains(.guests) { changes.guests = guests }
        if fields.contains(.reminders) { changes.reminders = reminders }
        if fields.contains(.showAs) { changes.free = free }
        if fields.contains(.notes) { changes.notes = notes }
        return changes
    }

    /// This form with `changes` laid over it: a field changed in the draft takes the draft's value
    /// whole; nothing is merged inside a field.
    public func applying(_ changes: Changes) -> MVEventForm {
        var form = self
        if let title = changes.title { form.title = title }
        if let when = changes.when {
            form.allDay = when.allDay
            form.startDay = when.startDay
            form.startMinute = when.startMinute
            form.endDay = when.endDay
            form.endMinute = when.endMinute
        }
        if let rule = changes.repeatRule { form.rrule = rule.rrule }
        if let calendarId = changes.calendarId { form.calendarId = calendarId }
        if let place = changes.place { form.place = place }
        if let guests = changes.guests { form.guests = guests }
        if let reminders = changes.reminders { form.reminders = reminders }
        if let free = changes.free { form.free = free }
        if let notes = changes.notes { form.notes = notes }
        return form
    }

    /// A short, stable digest of every field the form shows: an edit's draft keeps the one of the
    /// event as it was when the draft began, so reopening can tell whether the event changed
    /// since. Stable across launches (FNV-1a over sorted-key JSON), never a security measure.
    public var fingerprint: String {
        var shown = self
        shown.sourceMessageId = nil
        shown.guests = guests.map { Guest(email: $0.email.lowercased()) }.sorted { $0.email < $1.email }
        shown.place = trimmedPlace
        shown.title = trimmedTitle
        if allDay {
            shown.startMinute = 0
            shown.endMinute = 0
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(shown)) ?? Data()
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}

extension MVEventForm {
    /// The guests of `event` other than the person, as the form lists them: who a change would
    /// tell.
    public static func guests(of event: EventInstance, ownAddress: String?) -> [Guest] {
        let organizer = event.organizer?.email.lowercased()
        return event.attendees
            .filter { $0.email.lowercased() != ownAddress && $0.email.lowercased() != organizer }
            .map { Guest(email: $0.email, name: $0.cn) }
    }

    /// The form for `event`, the guests filled as `guests(of:ownAddress:)` names them.
    public init(event: EventInstance, timeZone: TimeZone, ownAddress: String?) {
        self.init(event: event, timeZone: timeZone)
        guests = Self.guests(of: event, ownAddress: ownAddress)
    }
}

extension MVReminderPresets {
    /// One reminder of the form in words.
    public static func text(
        _ reminder: MVEventForm.Reminder, allDay: Bool, clock: MVCalendarClock, today: MVCalendarDay
    ) -> String {
        text(reminder.wire, allDay: allDay, clock: clock, today: today)
    }

    /// A preset in words: "15 min before", "On the day at 09:00".
    public static func text(offsetMinutes: Int, allDay: Bool, clock: MVCalendarClock) -> String {
        // A day only matters for a reminder at a fixed moment, which an offset is not.
        text(
            EventReminder(offsetMinutes: offsetMinutes), allDay: allDay, clock: clock,
            today: MVCalendarDay(dayNumber: 0))
    }

    /// A custom reminder: `amount` units before the start.
    public static func custom(amount: Int, unitMinutes: Int) -> Int { -abs(amount) * unitMinutes }

    /// A custom reminder of an all-day event: `daysBefore` days before, at `minute` on that day.
    public static func customAllDay(daysBefore: Int, minute: Int) -> Int { -abs(daysBefore) * 1440 + minute }
}

extension CalendarTimeRules {
    /// An instant from the text a create or an edit sends: a UTC instant ending in `Z`, or a
    /// wall-clock reading in `timeZone`.
    public static func instant(wire: String, timeZone: TimeZone) -> Date? {
        let text = wire.hasSuffix("Z") ? String(wire.dropLast()) : wire
        let parts = text.split(separator: "T")
        guard parts.count == 2, let day = MVCalendarDay(isoString: String(parts[0])) else { return nil }
        let time = parts[1].split(separator: ":").compactMap { Int($0) }
        guard time.count >= 2 else { return nil }
        let wall = MVWallClock(day: day, hour: time[0], minute: time[1])
        let seconds = TimeInterval(time.count > 2 ? time[2] : 0)
        return wall.instant(in: wire.hasSuffix("Z") ? MVEventForm.utc : timeZone).addingTimeInterval(seconds)
    }
}
