import Foundation

/// Times the contacts screens show, by the phone's own region: a 12- or 24-hour clock as the
/// person set it, the day named only when it is not today. One clock for the draft line and the
/// lines laid over the list, so the same minute never reads two ways on one screen.
public enum MVContactsClock {
    /// "13:52" (or "1:52 PM"), the region's clock.
    public static func time(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = calendar.locale ?? .current
        formatter.setLocalizedDateFormatFromTemplate("jmm")
        return formatter.string(from: date)
    }

    /// "13:52" today, "Tue 15 Dec, 13:52" on another day.
    public static func moment(_ date: Date, now: Date, calendar: Calendar) -> String {
        let clock = time(date, calendar: calendar)
        guard !calendar.isDate(date, inSameDayAs: now) else { return clock }
        let day = DateFormatter()
        day.calendar = calendar
        day.timeZone = calendar.timeZone
        day.locale = Locale(identifier: "en_GB")
        day.dateFormat = "EEE d MMM"
        return "\(day.string(from: date)), \(clock)"
    }
}
