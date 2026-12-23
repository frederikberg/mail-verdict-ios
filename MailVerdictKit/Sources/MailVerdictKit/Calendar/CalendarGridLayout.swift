import Foundation

/// Where events sit in the time grids and the month view — the phone's port of the web's
/// `components/calendar/layout.ts` (`packColumns`, `assignLanes`), with ties broken by key so both
/// phones place equal events alike.
public enum MVCalendarGridLayout {
    public struct TimedItem: Equatable, Sendable {
        public let key: MVEventKey
        /// Wall-clock minutes from the column's midnight, 0 to 1440.
        public let startMinute: Int
        public let endMinute: Int

        public init(key: MVEventKey, startMinute: Int, endMinute: Int) {
            self.key = key
            self.startMinute = startMinute
            self.endMinute = endMinute
        }

        public init(_ entry: MVCalendarDayEntry) {
            self.init(key: entry.occurrence.key, startMinute: entry.startMinute, endMinute: entry.endMinute)
        }
    }

    public struct Placement: Equatable, Sendable {
        /// The column within its group of overlapping events; the width is `1 / columns`.
        public let column: Int
        public let columns: Int
        /// Nothing in a column to its right overlaps it, so it may widen into that space.
        public let expandable: Bool
    }

    /// Side-by-side columns for one day's timed events. Events that only touch do not overlap; an
    /// event shorter than `minimumMinutes` is drawn that long and overlaps what it then covers.
    public static func columns(_ items: [TimedItem], minimumMinutes: Int = 0) -> [MVEventKey: Placement] {
        struct Span {
            let key: MVEventKey
            let start: Int
            let end: Int
        }
        let sorted = items.map {
            Span(key: $0.key, start: $0.startMinute, end: max($0.endMinute, $0.startMinute + minimumMinutes))
        }
        .sorted { ($0.start, $0.end, $0.key) < ($1.start, $1.end, $1.key) }

        var clusters: [[Span]] = []
        var clusterEnd = Int.min
        for span in sorted {
            if let last = clusters.indices.last, span.start < clusterEnd {
                clusters[last].append(span)
                clusterEnd = max(clusterEnd, span.end)
            } else {
                clusters.append([span])
                clusterEnd = span.end
            }
        }

        var placements: [MVEventKey: Placement] = [:]
        for cluster in clusters {
            var openUntil: [Int] = []
            var assigned: [(span: Span, column: Int)] = []
            for span in cluster {
                if let free = openUntil.firstIndex(where: { $0 <= span.start }) {
                    openUntil[free] = span.end
                    assigned.append((span, free))
                } else {
                    openUntil.append(span.end)
                    assigned.append((span, openUntil.count - 1))
                }
            }
            for (span, column) in assigned {
                let blocked = assigned.contains {
                    $0.column > column && $0.span.start < span.end && span.start < $0.span.end
                }
                placements[span.key] = Placement(column: column, columns: openUntil.count, expandable: !blocked)
            }
        }
        return placements
    }

    public struct SpanItem: Equatable, Sendable {
        public let key: MVEventKey
        public let firstDay: MVCalendarDay
        public let lastDay: MVCalendarDay
        public let allDay: Bool
        /// Minutes from the first day's midnight; orders timed events of one day.
        public let startMinute: Int
        /// Orders items that start on the same day with the same length, lower first: the caller's
        /// own order (the grids' all-day row: by calendar, birthdays last). Equal by default.
        public let rank: Int

        public init(
            key: MVEventKey, firstDay: MVCalendarDay, lastDay: MVCalendarDay, allDay: Bool, startMinute: Int,
            rank: Int = 0
        ) {
            self.key = key
            self.firstDay = firstDay
            self.lastDay = lastDay
            self.allDay = allDay
            self.startMinute = startMinute
            self.rank = rank
        }
    }

    public struct Lanes: Equatable, Sendable {
        /// The row of each event that is drawn.
        public let lanes: [MVEventKey: Int]
        /// Events whose row is `maxRows` or beyond.
        public let hidden: Set<MVEventKey>
        /// Per day, how many events are not drawn there: the "+3".
        public let hiddenPerDay: [MVCalendarDay: Int]
    }

    /// Rows for events over the days `from` to `through` (a week of the month view, the all-day row
    /// above a grid). Each event takes the lowest row free on every visible day it covers, placed by
    /// its visible part; earlier starts first, then longer spans, all-day before timed, then rank,
    /// start time and key.
    public static func lanes(
        _ items: [SpanItem], from: MVCalendarDay, through: MVCalendarDay, maxRows: Int
    ) -> Lanes {
        struct Visible {
            let item: SpanItem
            let startColumn: Int
            let endColumn: Int
        }
        let visible = items.compactMap { item -> Visible? in
            guard item.lastDay >= from, item.firstDay <= through else { return nil }
            return Visible(
                item: item, startColumn: max(item.firstDay, from).days(since: from),
                endColumn: min(item.lastDay, through).days(since: from))
        }
        .sorted {
            let a = (
                $0.startColumn, $1.endColumn - $1.startColumn, $0.item.allDay ? 0 : 1, $0.item.rank, $0.item.startMinute
            )
            let b = (
                $1.startColumn, $0.endColumn - $0.startColumn, $1.item.allDay ? 0 : 1, $1.item.rank, $1.item.startMinute
            )
            return a != b ? a < b : $0.item.key < $1.item.key
        }

        var laneEnd: [Int] = []
        var lanes: [MVEventKey: Int] = [:]
        var hidden: Set<MVEventKey> = []
        var hiddenPerDay: [MVCalendarDay: Int] = [:]
        for span in visible {
            let lane: Int
            if let free = laneEnd.firstIndex(where: { $0 < span.startColumn }) {
                lane = free
                laneEnd[free] = span.endColumn
            } else {
                lane = laneEnd.count
                laneEnd.append(span.endColumn)
            }
            if lane < maxRows {
                lanes[span.item.key] = lane
            } else {
                hidden.insert(span.item.key)
                for column in span.startColumn...span.endColumn {
                    hiddenPerDay[from.adding(days: column), default: 0] += 1
                }
            }
        }
        return Lanes(lanes: lanes, hidden: hidden, hiddenPerDay: hiddenPerDay)
    }
}
