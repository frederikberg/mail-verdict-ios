#if DEBUG

    import Foundation
    import MailVerdictKit

    /// `/calendar/state`: what the calendar List holds and where it is: the row count, each kind's
    /// height, the content height and offset, the row at the top of the viewport and how far past
    /// it, the first visible rows, the largest difference between a visible row's own height and
    /// its kind's height (anything above a point is a row drawn past its cell), the selected day,
    /// a jump still owed, and which months are known, loading or failed. The measurement behind
    /// "the List never jumps" without a screenshot.
    enum CalendarDebugRoutes {
        static func register(_ router: inout DebugRouter) {
            router.register("GET", "/calendar/state") { _ in
                .encoding(CalendarDebugState.shared.snapshot() ?? CalendarDebugSnapshot.empty)
            }
            router.register("GET", "/calendar/event/state") { _ in
                .encoding(CalendarEventDebugState.shared.snapshot())
            }
        }
    }

    struct CalendarDebugSnapshot: Encodable, Sendable {
        let rowCount: Int
        let heights: [String: Double]
        let contentHeight: Double
        let offsetY: Double
        let anchorRow: String?
        let anchorDelta: Double?
        let firstVisibleRows: [String]
        let worstHeightDifference: Double?
        let selectedDay: String
        let pendingJump: String?
        let knownMonths: [String]
        let loadingMonths: [String]
        let failedMonths: [String]
        let queued: Int
        let savedCopyAt: Date?

        static let empty = CalendarDebugSnapshot(
            rowCount: 0, heights: [:], contentHeight: 0, offsetY: 0, anchorRow: nil, anchorDelta: nil,
            firstVisibleRows: [], worstHeightDifference: nil, selectedDay: "", pendingJump: nil, knownMonths: [],
            loadingMonths: [], failedMonths: [], queued: 0, savedCopyAt: nil)
    }

    /// Written on the main thread, read by the debug bridge on its own queue.
    final class CalendarDebugState: @unchecked Sendable {
        static let shared = CalendarDebugState()

        private let lock = NSLock()
        private var latest: CalendarDebugSnapshot?

        func record(_ snapshot: CalendarDebugSnapshot) {
            lock.lock()
            defer { lock.unlock() }
            latest = snapshot
        }

        func snapshot() -> CalendarDebugSnapshot? {
            lock.lock()
            defer { lock.unlock() }
            return latest
        }
    }

    /// `/calendar/event/state`: the open event page's state, its status lines in order, the buttons
    /// it offers, its menu with each entry's availability, and whether it has an answer bar: what
    /// a screenshot of the page cannot show, the menu above all.
    struct CalendarEventDebugSnapshot: Encodable, Sendable {
        struct Entry: Encodable, Sendable {
            let title: String
            let enabled: Bool
        }

        let phase: String
        let title: String?
        let statusLines: [String]
        let actions: [String]
        let menu: [Entry]
        let reminders: [String]
        let reminderObstacle: String?
        let guests: [String]
        let answerBar: String?
    }

    final class CalendarEventDebugState: @unchecked Sendable {
        static let shared = CalendarEventDebugState()

        private let lock = NSLock()
        private var latest = CalendarEventDebugSnapshot(
            phase: "none", title: nil, statusLines: [], actions: [], menu: [], reminders: [], reminderObstacle: nil,
            guests: [], answerBar: nil)

        func record(_ phase: MVEventPageStore.Phase) {
            let snapshot: CalendarEventDebugSnapshot
            switch phase {
            case .shown(let page):
                snapshot = CalendarEventDebugSnapshot(
                    phase: "shown", title: page.title,
                    statusLines: page.statusLines.map { [$0.lead, $0.text].compactMap { $0 }.joined(separator: " ") },
                    actions: page.actions.map(\.title),
                    menu: page.menu.map { .init(title: $0.title, enabled: $0.isEnabled) },
                    reminders: page.reminders?.lines ?? [],
                    reminderObstacle: page.reminders?.obstacle.map {
                        [$0.lead, $0.text].compactMap { $0 }.joined(separator: " ")
                    },
                    guests: (page.invitedBy.map { [$0] } ?? []).map { "\($0.name) (organizer)" }
                        + page.guests.map { "\($0.name): \($0.answer?.title ?? "-")" },
                    answerBar: page.answerBar.map { "\($0.address), current \($0.current?.rawValue ?? "none")" })
            case .loading, .deleted, .unavailable:
                snapshot = CalendarEventDebugSnapshot(
                    phase: "\(phase)", title: nil, statusLines: [], actions: [], menu: [], reminders: [],
                    reminderObstacle: nil, guests: [], answerBar: nil)
            }
            lock.lock()
            defer { lock.unlock() }
            latest = snapshot
        }

        func snapshot() -> CalendarEventDebugSnapshot {
            lock.lock()
            defer { lock.unlock() }
            return latest
        }
    }

#endif
