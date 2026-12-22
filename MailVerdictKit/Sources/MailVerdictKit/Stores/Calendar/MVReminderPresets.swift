import Foundation

/// The reminders a person picks from, and the words for one. A timed event offers the web's ten
/// offsets before its start. An all-day event has no time of its own, so its reminders are a time
/// on a day: on the day at 09:00, the day before at 18:00, two days or a week before at 09:00. An
/// offset counts from the event's start, which for an all-day event is midnight of its day, so
/// "the day before at 18:00" is six hours before.
public enum MVReminderPresets {
    /// Minutes before the start, as the web offers them.
    static let timedMinutesBefore = [0, 5, 10, 15, 30, 60, 120, 1440, 2880, 10080]

    /// Offsets from an all-day event's midnight: 09:00 on the day, 18:00 the day before, 09:00 two
    /// days and a week before.
    static let allDayOffsets = [9 * 60, -6 * 60, -2 * 1440 + 9 * 60, -7 * 1440 + 9 * 60]

    /// The offsets (negative = before) a person picks from for an event of this kind.
    public static func offsets(allDay: Bool) -> [Int] {
        allDay ? allDayOffsets : timedMinutesBefore.map { -$0 }
    }

    /// The presets as reminders.
    public static func reminders(allDay: Bool) -> [EventReminder] {
        offsets(allDay: allDay).map { EventReminder(offsetMinutes: $0) }
    }

    /// "15 min before", "1 day before", "At the start"; for an all-day event "On the day at 09:00",
    /// "The day before at 18:00", "2 days before at 09:00", "1 week before at 09:00"; an absolute
    /// reminder "At 20 Dec, 18:00".
    public static func text(_ reminder: EventReminder, allDay: Bool, clock: MVCalendarClock, today: MVCalendarDay)
        -> String
    {
        if let at = reminder.at {
            let day = MVWallClock(at, in: clock.timeZone).day
            let date = "\(day.day) \(MVCalendarClock.monthNames[day.month - 1].prefix(3))"
            return "At \(day.year == today.year ? date : "\(date) \(day.year)"), \(clock.time(at))"
        }
        let offset = reminder.offsetMinutes ?? 0
        if allDay { return allDayText(offset: offset, clock: clock) }
        if let text = MVCalendarClock.reminderText(offsetMinutes: offset) { return text }
        return "\(MVCalendarRelativeText.duration(minutes: offset)) after the start"
    }

    /// An offset from an all-day event's midnight as a day and a time on it.
    static func allDayText(offset: Int, clock: MVCalendarClock) -> String {
        let daysBefore = offset >= 0 ? -(offset / 1440) : (-offset + 1439) / 1440
        let minute = offset + daysBefore * 1440
        let time = clock.time(minuteOfDay: minute)
        switch daysBefore {
        case ..<0: return "\(-daysBefore) \(-daysBefore == 1 ? "day" : "days") after, at \(time)"
        case 0: return "On the day at \(time)"
        case 1: return "The day before at \(time)"
        case 7: return "1 week before at \(time)"
        default: return "\(daysBefore) days before at \(time)"
        }
    }
}
