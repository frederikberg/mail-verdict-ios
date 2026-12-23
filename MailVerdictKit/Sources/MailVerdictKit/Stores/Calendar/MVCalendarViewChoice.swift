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

    /// One symbol per view, so the menu tells them apart.
    public var symbol: String {
        switch self {
        case .list: return "list.bullet"
        case .day: return "calendar.day.timeline.left"
        case .threeDays: return "rectangle.split.3x1"
        case .week: return "rectangle.split.3x3"
        case .month: return "calendar"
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

/// Where today lies from what a view shows: the Today pill shows while it is not in view, and its
/// arrow points to it.
public enum MVTodayDirection: Equatable, Sendable {
    case inView
    case earlier
    case later

    /// Where today lies from the days `first` through `last` on screen.
    public static func of(_ today: MVCalendarDay, first: MVCalendarDay, last: MVCalendarDay) -> Self {
        today < first ? .earlier : today > last ? .later : .inView
    }

    /// The pill's arrow: sideways in a time grid, which pages sideways; up or down in the List and
    /// Month, which scroll. `nil` while today is in view.
    public func symbol(in view: MVCalendarView) -> String? {
        let sideways = view.gridColumns != nil
        switch self {
        case .inView: return nil
        case .earlier: return sideways ? "chevron.left" : "chevron.up"
        case .later: return sideways ? "chevron.right" : "chevron.down"
        }
    }
}

/// Which view the calendar shows, remembered on this phone; the List by default. The day stays
/// the calendar store's selected day whichever view shows it, so switching views never loses the
/// day. A day tapped in the month view opens in List or Day, whichever of the two was used last.
///
/// Opening a day from Week, 3 Days or Month is a step into it, not a new choice: the view chosen
/// stays the one remembered, and the day shows one way back named by the view it returns to
/// ("‹ Week", "‹ Month"): the title beside it already names the month.
@Observable
@MainActor
public final class MVCalendarViewChoice {
    static let viewKey = "calendar.view"
    static let dayViewKey = "calendar.dayView"

    /// A day opened from another view, and the way back to it.
    public struct DrillDown: Equatable, Sendable {
        public let from: MVCalendarView
    }

    public private(set) var current: MVCalendarView
    /// List or Day: where a day tapped in the month view opens.
    public private(set) var lastDayView: MVCalendarView
    public private(set) var drillDown: DrillDown?

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        current = defaults.string(forKey: Self.viewKey).flatMap(MVCalendarView.init(rawValue:)) ?? .list
        lastDayView = defaults.string(forKey: Self.dayViewKey).flatMap(MVCalendarView.init(rawValue:)) ?? .list
    }

    /// The person chose a view from the view menu. Coming back to the List, it opens on the day
    /// the other view was showing.
    public func select(_ view: MVCalendarView, store: MVCalendarStore) {
        drillDown = nil
        guard view != current else { return }
        if view == .list { store.open(store.selectedDay) }
        current = view
        defaults.set(view.rawValue, forKey: Self.viewKey)
        guard view == .list || view == .day else { return }
        lastDayView = view
        defaults.set(view.rawValue, forKey: Self.dayViewKey)
    }

    /// A day tapped in the month view, or a day header tapped in 3 Days or Week: that day becomes
    /// the selected day and opens in `view` (by default List or Day, whichever was used last),
    /// with the way back to where it was opened from.
    public func open(_ day: MVCalendarDay, in view: MVCalendarView? = nil, store: MVCalendarStore) {
        let from = drillDown?.from ?? current
        store.open(day)
        current = view ?? lastDayView
        drillDown = current == from ? nil : DrillDown(from: from)
    }

    /// Back to the view the day was opened from, on the same day.
    public func back(store: MVCalendarStore) {
        guard let drillDown else { return }
        self.drillDown = nil
        if drillDown.from == .list { store.open(store.selectedDay) }
        current = drillDown.from
    }

    /// The view the way back returns to: "Week", "Month".
    public var backTitle: String? { drillDown?.from.title }
}
