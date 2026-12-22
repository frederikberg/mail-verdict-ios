import Foundation

/// What the server answered for a run of months: every instance touching them, and which of them
/// the server could not finish (it ran out of time expanding series, so an empty day there is not
/// known to be free).
public struct MVCalendarRangeAnswer: Sendable, Equatable {
    public var events: [EventInstance]
    public var truncatedMonths: Set<MVCalendarMonth>

    public init(events: [EventInstance], truncatedMonths: Set<MVCalendarMonth> = []) {
        self.events = events
        self.truncatedMonths = truncatedMonths
    }
}

/// Every server call the calendar's main screen makes. `MVApiClient` is the one real
/// implementation; the protocol lets the range cache, the live updates, the offline copy and the
/// create queue run against a test double on Linux, and a fixture run script a slow, failing or
/// unreachable server.
public protocol MVCalendarBackend: Sendable {
    func calendars() async throws -> [MVCalendar]
    func calendarLinks() async throws -> CalendarLinksOut
    /// Every instance touching the months `from` through `through`, read in `timeZone`.
    func events(from: MVCalendarMonth, through: MVCalendarMonth, timeZone: TimeZone) async throws
        -> MVCalendarRangeAnswer
    /// One event or occurrence as the server has it now, its reminders' firing times read in
    /// `timeZone`; a 404 means it no longer exists.
    func event(objectId: UUID, recurrenceId: String?, timeZone: TimeZone) async throws -> EventInstance
    func createEvent(_ request: EventCreateRequest) async throws -> EventInstance
    /// The answer names the occurrence for `scope` `this`, else the event (a series' first
    /// occurrence as the series), with `mailed` saying who was told.
    func updateEvent(objectId: UUID, _ request: EventUpdateRequest) async throws -> EventInstance
    /// Who a cancellation was mailed to; `nil` when the server did not say.
    func deleteEvent(objectId: UUID, _ request: EventDeleteRequest?) async throws -> EventMailOut?
    /// The person's defaults for new events: length, calendar, reminder.
    func calendarSettings() async throws -> MVCalendarSettings
    /// How many invitation items wait for the person; `nil` when the server cannot say.
    func openInvitationCount() async throws -> Int?
}

extension MVApiClient: MVCalendarBackend {
    public func calendars() async throws -> [MVCalendar] {
        try await listCalendars()
    }

    public func calendarLinks() async throws -> CalendarLinksOut {
        try await getCalendarLinks()
    }

    /// One day-range request for the months, split only where they span more days than the server
    /// takes at once. The server says whether it finished a request, not which month it could not
    /// finish, so an unfinished request marks every month it covered.
    public func events(from: MVCalendarMonth, through: MVCalendarMonth, timeZone: TimeZone) async throws
        -> MVCalendarRangeAnswer
    {
        var answer = MVCalendarRangeAnswer(events: [])
        for run in Self.requestRuns(from: from, through: through) {
            let first = MVCalendarDay(year: run.lowerBound.year, month: run.lowerBound.month, day: 1)
            let next = run.upperBound.adding(months: 1)
            let page = try await listEvents(
                start: first, end: MVCalendarDay(year: next.year, month: next.month, day: 1), timeZone: timeZone)
            answer.events += page.events
            if page.truncated {
                var month = run.lowerBound
                while month <= run.upperBound {
                    answer.truncatedMonths.insert(month)
                    month = month.adding(months: 1)
                }
            }
        }
        return answer
    }

    /// Consecutive months grouped so each group spans at most `maxRangeDays` days.
    static func requestRuns(from: MVCalendarMonth, through: MVCalendarMonth) -> [ClosedRange<MVCalendarMonth>] {
        func firstDay(_ month: MVCalendarMonth) -> MVCalendarDay {
            MVCalendarDay(year: month.year, month: month.month, day: 1)
        }
        var runs: [ClosedRange<MVCalendarMonth>] = []
        var start = from
        var month = from
        while month <= through {
            let next = month.adding(months: 1)
            if month > start, firstDay(next).days(since: firstDay(start)) > maxRangeDays {
                runs.append(start...month.adding(months: -1))
                start = month
            }
            month = next
        }
        if start <= through { runs.append(start...through) }
        return runs
    }

    public func event(objectId: UUID, recurrenceId: String?, timeZone: TimeZone) async throws -> EventInstance {
        try await getEvent(objectId: objectId, recurrenceId: recurrenceId, timeZone: timeZone)
    }

    public func calendarSettings() async throws -> MVCalendarSettings {
        try await getCalendarSettings()
    }

    /// The server's own count. A server without the invitations list answers 404, and the line is
    /// then absent rather than counted on the phone, where a count of the loaded months would
    /// disagree with the server's.
    public func openInvitationCount() async throws -> Int? {
        do {
            return try await getInvitationCount()
        } catch let error as MVError where error.statusCode == 404 {
            return nil
        }
    }
}
