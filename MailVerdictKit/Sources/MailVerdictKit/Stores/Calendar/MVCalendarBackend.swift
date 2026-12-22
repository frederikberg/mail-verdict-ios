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
    func createEvent(_ request: EventCreateRequest) async throws -> EventInstance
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

    /// The server lists one month at a time today, so a range is one request per month. When it
    /// takes a day range in one request, this is the one place that changes.
    public func events(from: MVCalendarMonth, through: MVCalendarMonth, timeZone: TimeZone) async throws
        -> MVCalendarRangeAnswer
    {
        var answer = MVCalendarRangeAnswer(events: [])
        var month = from
        while month <= through {
            let page = try await listEvents(year: month.year, month: month.month, timeZone: timeZone)
            answer.events += page.events
            if page.truncated { answer.truncatedMonths.insert(month) }
            month = month.adding(months: 1)
        }
        return answer
    }

    /// The server has no list of open invitations yet; until it does, the invitations line is
    /// absent rather than counted on the phone, where a count of the loaded months would disagree
    /// with the server's own.
    public func openInvitationCount() async throws -> Int? {
        nil
    }
}
