import Foundation

/// A short window: a phone on its side, or any window lower than `height`. There the calendar's
/// chrome gives its height to the content, and the shell's bar becomes a rail at the leading edge.
/// Decided by the window's size alone, never by scrolling, so nothing appears or leaves while the
/// reader reads.
public enum MVShortWindow {
    /// Below this height (points) a window is short.
    public static let height = 480.0

    public static func isShort(height: Double, verticalSizeClassIsCompact: Bool) -> Bool {
        verticalSizeClassIsCompact || (height > 0 && height < Self.height)
    }
}

/// What the calendar draws above its content in one view, portrait or on its side. In a short
/// window: no week strip and no month strip (the List's day headings, the title and Today say
/// where it is), no invitations line (the Calendar tab's badge and the menu's Invitations entry
/// carry the count), the title small in the bar's row instead of large under it, Day's title
/// naming its day since it then has neither strip nor header, 3 Days and Week keeping their column
/// headers on one line, and Month showing as many lanes as let three weeks stand in sight. The
/// all-day area above Day, 3 Days and Week is never cut.
public struct MVCalendarChrome: Equatable, Sendable {
    public let view: MVCalendarView
    public let isShort: Bool

    public init(view: MVCalendarView, isShort: Bool) {
        self.view = view
        self.isShort = isShort
    }

    /// The week strip, or open, the month strip: over the List and Day, and over 3 Days and Week
    /// only while opened from the title; Month is a month itself.
    public func showsStrip(monthOpen: Bool) -> Bool {
        guard !isShort else { return false }
        return view == .list || view == .day || (monthOpen && view != .month)
    }

    /// Whether the title opens and closes the month strip.
    public var titleOpensStrip: Bool { !isShort && view != .month }

    public var showsInvitationsLine: Bool { !isShort }

    /// The title stands small in the bar's row, not large under it.
    public var titleInBar: Bool { isShort }

    /// The day headers of 3 Days and Week as one line (weekday and number), without the dots
    /// their grid already shows.
    public var compactDayHeaders: Bool { isShort }

    /// Whether a birthday stands as the cake beside its day's number above a time grid instead of
    /// as a pill in its all-day area, where it is the last item and the first a full day hides:
    /// 3 Days and Week always (their column headers), Day while the week strip heads it. Day on a
    /// short window has neither, and keeps the pill. The List and Month keep their rows.
    public var birthdaysInDayHeaders: Bool { view == .threeDays || view == .week || (view == .day && !isShort) }

    /// The title in the bar's row: Day names its day ("Thu 24 Dec", the year when it is not this
    /// one); every other view its month ("December", "January 2027").
    public func barTitle(month: MVCalendarMonth, selectedDay: MVCalendarDay, today: MVCalendarDay) -> String {
        if view == .day {
            let base =
                "\(String(selectedDay.weekday.name.prefix(3))) \(selectedDay.day) "
                + String(MVCalendarClock.monthNames[selectedDay.month - 1].prefix(3))
            return selectedDay.year == today.year ? base : "\(base) \(selectedDay.year)"
        }
        let name = MVCalendarClock.monthNames[month.month - 1]
        return month.year == today.year ? name : "\(name) \(month.year)"
    }

    /// The lanes a week row of the month view shows. Upright every row has all of them; on a short
    /// window the most that still let `weeks` whole rows stand in `visible` points, a row being
    /// `fixed` points plus `lane` points a lane, at least one.
    public func monthLanes(visible: Double, fixed: Double, lane: Double, weeks: Int = 3) -> Int {
        guard isShort, visible > 0, lane > 0 else { return MVCalendarMonthWeek.lanes }
        let fitting = Int(((visible / Double(weeks)) - fixed) / lane)
        return min(max(fitting, 1), MVCalendarMonthWeek.lanes)
    }

    /// The Invitations entry of the calendar's menu, with the count when anything waits: on a
    /// short window it is the only place on the calendar screen that says it.
    public static func invitationsMenuTitle(count: Int?) -> String {
        guard let count, count > 0 else { return "Invitations" }
        return "Invitations · \(count)"
    }
}
