import Foundation

extension MVCalendarMonth {
    /// Whole months from `other` to this month.
    public func months(since other: MVCalendarMonth) -> Int {
        (year * 12 + month) - (other.year * 12 + other.month)
    }
}

/// The List's extent: 24 months each way of a centre month (today's, unless a day beyond the edge
/// was opened from a strip), read in ranges of three months.
public struct MVCalendarListSpan: Equatable, Sendable {
    public static let monthsEachWay = 24
    public static let rangeMonths = 3

    public let centre: MVCalendarMonth

    public init(centre: MVCalendarMonth) {
        self.centre = centre
    }

    public var first: MVCalendarMonth { centre.adding(months: -Self.monthsEachWay) }
    public var last: MVCalendarMonth { centre.adding(months: Self.monthsEachWay) }

    public func contains(_ month: MVCalendarMonth) -> Bool { first <= month && month <= last }

    public func contains(_ day: MVCalendarDay) -> Bool { contains(day.calendarMonth) }

    /// The range of three months holding `month`. Ranges are aligned so one starts at the centre
    /// month: the centre month and the two after it are the first range read, and stay saved for
    /// offline reading.
    public func range(containing month: MVCalendarMonth) -> ClosedRange<MVCalendarMonth>? {
        guard contains(month) else { return nil }
        let offset = month.months(since: centre)
        let start = Int(floor(Double(offset) / Double(Self.rangeMonths))) * Self.rangeMonths
        let lower = max(centre.adding(months: start), first)
        let upper = min(centre.adding(months: start + Self.rangeMonths - 1), last)
        return lower...upper
    }

    /// Every month of the span, in order.
    public var months: [MVCalendarMonth] {
        (0...(2 * Self.monthsEachWay)).map { first.adding(months: $0) }
    }
}

/// One month the phone knows: when the server last confirmed it, whether the server could finish
/// it, and the instances that touch it.
public struct MVCalendarMonthRecord: Codable, Equatable, Sendable {
    public var savedAt: Date
    public var truncated: Bool
    public var keys: Set<MVEventKey>

    public init(savedAt: Date, truncated: Bool, keys: Set<MVEventKey>) {
        self.savedAt = savedAt
        self.truncated = truncated
        self.keys = keys
    }
}

/// What a day is known as. A day is never shown free unless its month was read.
public enum MVCalendarDayState: Equatable, Sendable {
    case events
    case free
    case notKnown
}

/// The events the phone holds, by month: which months are known, which instances touch each, and
/// every instance once by its composite key (object and recurrence), so a multi-day event that two
/// months both return is one event, and the same event read again replaces itself.
public struct MVCalendarCache: Equatable, Sendable {
    public private(set) var events: [MVEventKey: EventInstance] = [:]
    public private(set) var months: [MVCalendarMonth: MVCalendarMonthRecord] = [:]

    public init() {}

    public init(events: [EventInstance], months: [MVCalendarMonth: MVCalendarMonthRecord]) {
        self.months = months
        let held = Set(months.values.flatMap(\.keys))
        for event in events where held.contains(event.id) { self.events[event.id] = event }
    }

    public func isKnown(_ month: MVCalendarMonth) -> Bool { months[month] != nil }

    /// The months an instance touches where the person is: a timed event by its wall-clock days in
    /// `timeZone`, an all-day event by its UTC days (the one rule `MVCalendarDays.bucket` holds).
    public static func touchedMonths(_ event: EventInstance, timeZone: TimeZone) -> Set<MVCalendarMonth> {
        let days = MVCalendarDays.bucket([MVCalendarOccurrence(event)], timeZone: timeZone).keys
        return Set(days.map(\.calendarMonth))
    }

    /// Takes the server's answer for `requested` months: each month is replaced whole by the
    /// instances that touch it; an instance no known month holds any more is dropped.
    public mutating func apply(
        _ answer: MVCalendarRangeAnswer, for requested: ClosedRange<MVCalendarMonth>, at time: Date,
        timeZone: TimeZone
    ) {
        var keysByMonth: [MVCalendarMonth: Set<MVEventKey>] = [:]
        var incoming: [MVEventKey: EventInstance] = [:]
        for event in answer.events {
            let touched = Self.touchedMonths(event, timeZone: timeZone).filter { requested.contains($0) }
            guard !touched.isEmpty else { continue }
            incoming[event.id] = event
            for month in touched { keysByMonth[month, default: []].insert(event.id) }
        }
        var dropped: Set<MVEventKey> = []
        var month = requested.lowerBound
        while month <= requested.upperBound {
            let keys = keysByMonth[month] ?? []
            dropped.formUnion((months[month]?.keys ?? []).subtracting(keys))
            months[month] = MVCalendarMonthRecord(
                savedAt: time, truncated: answer.truncatedMonths.contains(month), keys: keys)
            month = month.adding(months: 1)
        }
        for (key, event) in incoming { events[key] = event }
        let held = Set(months.values.flatMap(\.keys))
        for key in dropped where !held.contains(key) { events[key] = nil }
    }

    /// An instance the server just created or answered with: placed in every known month it
    /// touches, replacing what that month held under the same key.
    public mutating func upsert(_ event: EventInstance, timeZone: TimeZone) {
        let touched = Self.touchedMonths(event, timeZone: timeZone).filter { months[$0] != nil }
        for month in months.keys where months[month]?.keys.contains(event.id) == true && !touched.contains(month) {
            months[month]?.keys.remove(event.id)
        }
        guard !touched.isEmpty else {
            events[event.id] = nil
            return
        }
        for month in touched { months[month]?.keys.insert(event.id) }
        events[event.id] = event
    }

    /// Every instance of an object, gone at once: what a removal announced by the live stream
    /// means before the months are read again.
    public mutating func removeObject(_ objectId: UUID) {
        let id = objectId.uuidString.lowercased()
        let keys = events.keys.filter { $0.objectId == id }
        for key in keys { events[key] = nil }
        for month in months.keys { months[month]?.keys.subtract(keys) }
    }

    /// One instance, gone from every month.
    public mutating func remove(_ key: MVEventKey) {
        events[key] = nil
        for month in months.keys { months[month]?.keys.remove(key) }
    }

    /// Keeps only these months, for the copy saved on the phone.
    public func keeping(_ kept: Set<MVCalendarMonth>) -> MVCalendarCache {
        var copy = MVCalendarCache()
        copy.months = months.filter { kept.contains($0.key) }
        let held = Set(copy.months.values.flatMap(\.keys))
        copy.events = events.filter { held.contains($0.key) }
        return copy
    }

    /// The loaded months a `calendar.object` change can have touched, as the web decides it: a
    /// series, or a change that does not say its span, may have moved any occurrence, so every
    /// known month; otherwise the months the object sits in now plus those its new span covers.
    /// A span wider than five years is treated as unknown.
    public func monthsTouched(by change: MVCalendarObjectChange, timeZone: TimeZone) -> Set<MVCalendarMonth> {
        let known = Set(months.keys)
        guard change.isRecurring == false, let start = change.dtstart, let end = change.dtend, end >= start else {
            return known
        }
        let first = MVWallClock(start, in: timeZone).day.calendarMonth
        let last = MVWallClock(max(start, end.addingTimeInterval(-1)), in: timeZone).day.calendarMonth
        guard last.months(since: first) <= 60 else { return known }
        var span: Set<MVCalendarMonth> = []
        var month = first
        while month <= last {
            span.insert(month)
            month = month.adding(months: 1)
        }
        // An all-day event names UTC days, which can fall in a month the zone's reading misses.
        span.insert(MVCalendarDay(utcDayOf: start).calendarMonth)
        if let objectId = change.objectId?.uuidString.lowercased() {
            for (month, record) in months where record.keys.contains(where: { $0.objectId == objectId }) {
                span.insert(month)
            }
        }
        return span.intersection(known)
    }
}
