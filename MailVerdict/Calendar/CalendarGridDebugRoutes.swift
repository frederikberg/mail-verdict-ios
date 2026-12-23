#if DEBUG

    import Foundation
    import MailVerdictKit

    /// `/calendar/grid/state`: what the time grid and the month view show and where: the view,
    /// the first day of the page on screen and the selected day; per day column whether the day is
    /// known and its blocks with their minutes and side-by-side columns; the all-day items with
    /// their lanes, the lanes the page needs, the rows the area shows and a row's height; the now
    /// line's time; the vertical offset, the visible height and the bottom inset;
    /// the header's height; the month view's row height, the month in view and its first and last
    /// visible weeks; and the view menu's entries with the one ticked (a fixture cannot open a
    /// menu, so this is how the menu is read).
    enum CalendarGridDebugRoutes {
        static func register(_ router: inout DebugRouter) {
            router.register("GET", "/calendar/grid/state") { _ in
                .encoding(CalendarGridDebugState.shared.snapshot())
            }
            router.register("GET", "/calendar/fixture-clock") { _ in
                .encoding(CalendarGridDebugState.shared.clockSnapshot())
            }
        }
    }

    struct CalendarGridDebugSnapshot: Encodable, Sendable {
        struct Column: Encodable, Sendable {
            let day: String
            let known: String
            let blocks: [String]
        }

        let view: String
        let firstDay: String
        let selectedDay: String
        let columns: [Column]
        let allDay: [String]
        /// The hour column's red and moving labels: "now 14:02", "moving 16:45".
        let gutter: [String]
        let unknownRuns: [String]
        let allDayLanes: Int
        /// Rows the all-day area shows at once; past three it scrolls.
        let allDayRows: Double
        let allDayRowHeight: Double
        let nowText: String?
        let offsetY: Double
        let viewportHeight: Double
        let bottomInset: Double
        let headerHeight: Double
        let pageWidth: Double
        let pagerOffsetX: Double
    }

    struct CalendarMonthDebugSnapshot: Encodable, Sendable {
        let rowHeight: Double
        let focus: String
        let firstVisibleWeek: String
        let lastVisibleWeek: String
        let offsetY: Double
        let bottomInset: Double
    }

    /// Whether a fixture run's calendar events stand at the fixture clock: `holds` is `nil` when
    /// the screen never read the Dentist (an offline or failing fixture), false when it stands
    /// anywhere else.
    struct CalendarClockDebugSnapshot: Encodable, Sendable {
        let fixtureNow: String
        let dentistStart: String?
        let holds: Bool?
    }

    struct CalendarViewsDebugSnapshot: Encodable, Sendable {
        let menu: [String]
        let chosen: String
        let grid: CalendarGridDebugSnapshot?
        let month: CalendarMonthDebugSnapshot?
    }

    /// Written on the main thread, read by the debug bridge on its own queue.
    final class CalendarGridDebugState: @unchecked Sendable {
        static let shared = CalendarGridDebugState()

        private let lock = NSLock()
        private var grid: CalendarGridDebugSnapshot?
        private var month: CalendarMonthDebugSnapshot?
        private var chosen = MVCalendarView.list
        private var clock: CalendarClockDebugSnapshot?

        func record(_ snapshot: CalendarGridDebugSnapshot) {
            lock.lock()
            defer { lock.unlock() }
            grid = snapshot
        }

        func recordMonth(_ snapshot: CalendarMonthDebugSnapshot) {
            lock.lock()
            defer { lock.unlock() }
            month = snapshot
        }

        func recordChoice(_ view: MVCalendarView) {
            lock.lock()
            defer { lock.unlock() }
            chosen = view
        }

        func recordClock(_ snapshot: CalendarClockDebugSnapshot) {
            lock.lock()
            defer { lock.unlock() }
            clock = snapshot
        }

        func clockSnapshot() -> CalendarClockDebugSnapshot {
            lock.lock()
            defer { lock.unlock() }
            return clock ?? CalendarClockDebugSnapshot(fixtureNow: "", dentistStart: nil, holds: nil)
        }

        func snapshot() -> CalendarViewsDebugSnapshot {
            lock.lock()
            defer { lock.unlock() }
            return CalendarViewsDebugSnapshot(
                menu: MVCalendarView.allCases.map { ($0 == chosen ? "✓ " : "") + $0.title }, chosen: chosen.title,
                grid: chosen.gridColumns == nil ? nil : grid, month: chosen == .month ? month : nil)
        }
    }

#endif
