import Foundation
import Observation

/// The calendar's five ways of showing time. List is the default.
public enum MVCalendarView: String, CaseIterable, Sendable, Identifiable {
    case list
    case day
    case threeDays
    case week
    case month

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .list: return "List"
        case .day: return "Day"
        case .threeDays: return "3 Days"
        case .week: return "Week"
        case .month: return "Month"
        }
    }

    public var symbol: String {
        switch self {
        case .list: return "list.bullet"
        case .day: return "calendar.day.timeline.left"
        case .threeDays, .week, .month: return "calendar"
        }
    }

    /// How many day columns a time grid has; `nil` for the List and the month view.
    public var gridColumns: Int? {
        switch self {
        case .day: return 1
        case .threeDays: return 3
        case .week: return 7
        case .list, .month: return nil
        }
    }

    /// The first day a grid shows when `selected` is the selected day: the day itself in Day and
    /// 3 Days, the start of its week (the phone's week start) in Week.
    public func firstDay(selected: MVCalendarDay, firstWeekday: MVWeekday) -> MVCalendarDay {
        guard self == .week else { return selected }
        return selected.adding(days: -((selected.weekday.rawValue - firstWeekday.rawValue + 7) % 7))
    }
}

/// Which view the calendar shows, remembered on this phone; the List by default. The day stays
/// the calendar store's selected day whichever view shows it, so switching views never loses the
/// day. A day tapped in the month view opens in List or Day, whichever of the two was used last.
@Observable
@MainActor
public final class MVCalendarViewChoice {
    static let viewKey = "calendar.view"
    static let dayViewKey = "calendar.dayView"

    public private(set) var current: MVCalendarView
    /// List or Day: where a day tapped in the month view opens.
    public private(set) var lastDayView: MVCalendarView

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        current = defaults.string(forKey: Self.viewKey).flatMap(MVCalendarView.init(rawValue:)) ?? .list
        lastDayView = defaults.string(forKey: Self.dayViewKey).flatMap(MVCalendarView.init(rawValue:)) ?? .list
    }

    /// The person chose a view from the view menu. Coming back to the List, it opens on the day
    /// the other view was showing.
    public func select(_ view: MVCalendarView, store: MVCalendarStore) {
        guard view != current else { return }
        if view == .list { store.open(store.selectedDay) }
        show(view)
    }

    /// A day tapped in the month view, or a day header tapped in 3 Days or Week: that day becomes
    /// the selected day and opens in `view` (by default List or Day, whichever was used last).
    public func open(_ day: MVCalendarDay, in view: MVCalendarView? = nil, store: MVCalendarStore) {
        store.open(day)
        show(view ?? lastDayView)
    }

    private func show(_ view: MVCalendarView) {
        current = view
        defaults.set(view.rawValue, forKey: Self.viewKey)
        guard view == .list || view == .day else { return }
        lastDayView = view
        defaults.set(view.rawValue, forKey: Self.dayViewKey)
    }
}
