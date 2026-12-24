import Foundation

/// Where the reader is in the List: the row at the top of the viewport, how far past its top the
/// viewport sits, and the day that row belongs to (for when the row itself is gone).
public struct MVCalendarAnchor: Equatable, Sendable {
    public let id: MVCalendarRowID
    public let place: MVCalendarDay
    public let delta: Double

    public init(id: MVCalendarRowID, place: MVCalendarDay, delta: Double) {
        self.id = id
        self.place = place
        self.delta = delta
    }
}

/// The List's layout as arithmetic: every kind of row has one height, measured once per text size
/// from the real view, so the position of every row is known before anything is drawn and nothing
/// is ever estimated. A range arriving above the reader, the now line moving, a live change: each
/// is a new row array, and the reader is put back on the row they were reading, by its identity.
public struct MVCalendarListGeometry: Equatable, Sendable {
    public var heights: [MVCalendarRowKind: Double]
    public var topInset: Double
    public var bottomInset: Double
    public var viewportHeight: Double

    public init(
        heights: [MVCalendarRowKind: Double], topInset: Double = 0, bottomInset: Double = 0, viewportHeight: Double
    ) {
        self.heights = heights
        self.topInset = topInset
        self.bottomInset = bottomInset
        self.viewportHeight = viewportHeight
    }

    public func height(_ kind: MVCalendarRowKind) -> Double { heights[kind] ?? 0 }

    /// Each row's top, in content coordinates, and the content's height as the last value.
    public func tops(_ rows: [MVCalendarRow]) -> [Double] {
        var result: [Double] = []
        result.reserveCapacity(rows.count + 1)
        var y = 0.0
        for row in rows {
            result.append(y)
            y += height(row.kind)
        }
        result.append(y)
        return result
    }

    public func minOffsetY() -> Double { -topInset }

    public func maxOffsetY(contentHeight: Double) -> Double {
        max(minOffsetY(), contentHeight + bottomInset - viewportHeight)
    }

    public func clamped(_ offsetY: Double, contentHeight: Double) -> Double {
        min(max(offsetY, minOffsetY()), maxOffsetY(contentHeight: contentHeight))
    }

    /// The index of the row under the top edge of the viewport.
    public func topIndex(offsetY: Double, tops: [Double]) -> Int? {
        let top = offsetY + topInset
        guard tops.count > 1 else { return nil }
        // The last row whose top is at or above the viewport's top edge.
        var low = 0
        var high = tops.count - 2
        while low < high {
            let middle = (low + high + 1) / 2
            if tops[middle] <= top { low = middle } else { high = middle - 1 }
        }
        return low
    }

    public func anchor(offsetY: Double, in rows: [MVCalendarRow]) -> MVCalendarAnchor? {
        let tops = tops(rows)
        guard let index = topIndex(offsetY: offsetY, tops: tops) else { return nil }
        return MVCalendarAnchor(
            id: rows[index].id, place: Self.place(of: rows[index], in: rows, at: index),
            delta: offsetY + topInset - tops[index])
    }

    /// The offset that puts the anchor's row back where it was. A row no longer in the List (a
    /// "Loading" row replaced by its month, an empty day that filled) gives way to the first row of
    /// the same day or later, placed where it was.
    public func offsetY(restoring anchor: MVCalendarAnchor, in rows: [MVCalendarRow]) -> Double? {
        let tops = tops(rows)
        if let index = rows.firstIndex(where: { $0.id == anchor.id }) {
            return clamped(tops[index] + anchor.delta - topInset, contentHeight: tops[rows.count])
        }
        guard let index = Self.firstIndex(atOrAfter: anchor.place, in: rows) else { return nil }
        let delta = min(max(anchor.delta, 0), max(height(rows[index].kind) - 1, 0))
        return clamped(tops[index] + delta - topInset, contentHeight: tops[rows.count])
    }

    /// The offset a jump to `day` writes: that day's first row at the top of the viewport; its
    /// month's row while the month is not known; the first later row when the day has none. In a
    /// month the server could not finish, the month's name and its line go at the top instead
    /// while the day still lands in the upper half of the screen, so a day opened there is not
    /// read as free without the line that says it may not be.
    public func offsetY(jumpingTo day: MVCalendarDay, in rows: [MVCalendarRow]) -> Double? {
        let tops = tops(rows)
        let found =
            rows.firstIndex { Self.stands(for: day.calendarMonth, $0) }
            ?? Self.firstIndex(atOrAfter: day, in: rows)
        guard var index = found else { return nil }
        if rows.contains(where: { $0.id == .truncated(day.calendarMonth) }),
            let monthRow = rows.firstIndex(where: { $0.id == .month(day.calendarMonth) }), monthRow < index,
            tops[index] - tops[monthRow] <= (viewportHeight - topInset - bottomInset) / 2
        {
            index = monthRow
        }
        return clamped(tops[index] - topInset, contentHeight: tops[rows.count])
    }

    /// The offset that brings the row of event `key` (its first row) into view: its day's heading
    /// at the top of the viewport when the heading and every row down to the event's end fit what
    /// the viewport shows between its insets, else the event's row itself at the top; unchanged
    /// when the List stands there already. An open quick sheet leaves only the List's upper strip
    /// in sight, and a keyboard inset reaching past the List's whole height leaves no room for the
    /// heading, so the row itself is what stays in sight then. `nil` while the row is not in the
    /// List.
    public func offsetY(revealing key: MVEventKey, in rows: [MVCalendarRow], from offsetY: Double) -> Double? {
        guard
            let index = rows.firstIndex(where: { row in
                if case .event(let event) = row { return event.key == key }
                return false
            }),
            case .event(let event) = rows[index]
        else { return nil }
        let tops = tops(rows)
        var landing = index
        if let heading = rows[..<index].lastIndex(where: { row in
            if case .dayHeader(let header) = row { return header.day == event.day }
            return false
        }), tops[index + 1] - tops[heading] <= viewportHeight - topInset - bottomInset {
            landing = heading
        }
        let target = clamped(tops[landing] - topInset, contentHeight: tops[rows.count])
        return abs(target - offsetY) < 0.5 ? offsetY : target
    }

    /// Whether the jump to `day` has landed for good: the day's month is known, so no row above it
    /// can still change height because it arrived.
    public static func jumpIsFinal(_ day: MVCalendarDay, in rows: [MVCalendarRow]) -> Bool {
        !rows.contains { stands(for: day.calendarMonth, $0) }
    }

    /// A row of months not known that holds `month`.
    static func stands(for month: MVCalendarMonth, _ row: MVCalendarRow) -> Bool {
        if case .notLoaded(let notLoaded) = row { return notLoaded.covers(month) }
        return false
    }

    /// The months a row stands for: every month of a run of months not known, else the month of
    /// its day. What the List asks the store to read around the reader.
    public static func months(of row: MVCalendarRow) -> [MVCalendarMonth] {
        if case .notLoaded(let notLoaded) = row {
            var months: [MVCalendarMonth] = []
            var month = notLoaded.month
            while month <= notLoaded.through {
                months.append(month)
                month = month.adding(months: 1)
            }
            return months
        }
        return ownPlace(of: row).map { [$0.calendarMonth] } ?? []
    }

    static func firstIndex(atOrAfter day: MVCalendarDay, in rows: [MVCalendarRow]) -> Int? {
        if let index = rows.firstIndex(where: { row in Self.ownPlace(of: row).map { $0 >= day } ?? false }) {
            return index
        }
        return rows.isEmpty ? nil : rows.count - 1
    }

    /// The day a row stands for; `nil` for the now line and the edges, which take their
    /// neighbour's.
    public static func ownPlace(of row: MVCalendarRow) -> MVCalendarDay? {
        switch row {
        case .month(let month, _): return month.firstDay
        case .dayHeader(let header): return header.day
        case .event(let event): return event.day
        case .emptyDay(let day, _): return day
        case .notLoaded(let row): return row.month.firstDay
        case .truncated(let month, _): return month.firstDay
        case .nowLine, .edge: return nil
        }
    }

    /// Whether the row stands for `today` when it is on screen, for the Today pill: one of today's
    /// own rows, or the row of today's month while that month is not known (today's rows cannot
    /// exist yet, and that row is where the List shows today).
    public static func standsForToday(_ row: MVCalendarRow, today: MVCalendarDay) -> Bool {
        if case .notLoaded(let notLoaded) = row { return notLoaded.covers(today.calendarMonth) }
        return ownPlace(of: row) == today
    }

    static func place(of row: MVCalendarRow, in rows: [MVCalendarRow], at index: Int) -> MVCalendarDay {
        if let own = ownPlace(of: row) { return own }
        if let before = rows[..<index].reversed().lazy.compactMap(ownPlace).first { return before }
        return rows[index...].lazy.compactMap(ownPlace).first ?? MVCalendarDay(year: 1970, month: 1, day: 1)
    }

    /// The day of the row at the top of the viewport, for the strip to follow while the reader
    /// scrolls: a month or "Loading" row names its first day.
    public func topDay(offsetY: Double, in rows: [MVCalendarRow]) -> MVCalendarDay? {
        let tops = tops(rows)
        guard let index = topIndex(offsetY: offsetY, tops: tops) else { return nil }
        // The edge row sits before the first day; the strip follows the first real row instead.
        if case .edge(.start, _) = rows[index], rows.count > 1 {
            return Self.place(of: rows[1], in: rows, at: 1)
        }
        return Self.place(of: rows[index], in: rows, at: index)
    }
}
