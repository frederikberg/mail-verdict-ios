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

#endif
