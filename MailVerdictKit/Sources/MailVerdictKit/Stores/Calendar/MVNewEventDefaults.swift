import Foundation

/// The calendar a new event went to last on this phone, with the default calendar setting as it
/// stood then: a later change of that setting, here, on the web or on another phone, is the newer
/// statement of where new events go and outranks the pick.
public struct MVLastCalendar: Codable, Equatable, Sendable {
    public let id: UUID
    /// The setting's calendar when this one was picked; `nil` when the setting was not known then.
    public let defaultWhenPicked: UUID?

    public init(id: UUID, defaultWhenPicked: UUID?) {
        self.id = id
        self.defaultWhenPicked = defaultWhenPicked
    }
}

/// What a new event starts with when the person has not said otherwise, each shown before saving:
/// the calendar used last on this phone while the default calendar setting has not changed since,
/// else the person's default calendar, else the first writable one; the person's default length;
/// for a timed event the calendar's own default reminder, for an all-day event none.
public struct MVNewEventDefaults: Equatable, Sendable {
    /// The server's own default length, used only while the phone has never read the person's
    /// setting (a first sheet opened offline).
    public static let unreadLengthMinutes = 30

    public let writable: [MVCalendar]
    public let last: MVLastCalendar?
    public let settings: MVCalendarSettings?

    public init(writable: [MVCalendar], last: MVLastCalendar?, settings: MVCalendarSettings?) {
        self.writable = writable
        self.last = last
        self.settings = settings
    }

    public var lengthMinutes: Int { settings?.defaultEventDurationMinutes ?? Self.unreadLengthMinutes }

    public var calendar: MVCalendar? {
        writable.first { $0.id == lastCalendarId }
            ?? writable.first { $0.id == settings?.defaultCalendarId }
            ?? writable.first
    }

    /// The pick, while the default calendar setting is the one it was made against.
    private var lastCalendarId: UUID? {
        guard let last, last.defaultWhenPicked == nil || last.defaultWhenPicked == settings?.defaultCalendarId
        else { return nil }
        return last.id
    }

    public func calendar(_ id: UUID?) -> MVCalendar? { writable.first { $0.id == id } }

    /// The reminder a new event in `calendar` gets: its resolved default for a timed event (minutes
    /// before the start), none for an all-day one, whose start is midnight.
    public func reminders(calendar: MVCalendar?, allDay: Bool) -> [MVEventForm.Reminder] {
        guard !allDay, let minutes = calendar?.resolvedDefaultReminderMinutes else { return [] }
        return [MVEventForm.Reminder(offsetMinutes: -minutes)]
    }

    /// An empty new event on `day`, all-day, or at `minute` for the default length.
    public func form(day: MVCalendarDay, minute: Int?) -> MVEventForm {
        let calendar = self.calendar
        var form = MVEventForm(startDay: day, calendarId: calendar?.id)
        if let minute {
            form.allDay = false
            form.setStart(day: day, minute: minute)
            let end = MVWallClock(day: day, minutes: minute + lengthMinutes)
            form.setEnd(day: end.day, minute: end.minuteOfDay)
        }
        form.reminders = reminders(calendar: calendar, allDay: form.allDay)
        return form
    }
}
