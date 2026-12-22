import Foundation

extension MVApiClient {

    public func getInvitation(messageId: UUID) async throws -> Invitation {
        try await send(path: "/api/calendar/invitations/\(messageId)")
    }

    public func importInvitation(
        messageId: UUID, _ request: ImportInvitationRequest
    ) async throws -> Invitation {
        try await send(
            path: "/api/calendar/invitations/\(messageId)/import", method: "POST",
            body: try Self.encodeBody(request)
        )
    }

    /// How many invitation items wait for an answer, the number the calendar's line and tab show.
    public func getInvitationCount() async throws -> Int {
        let answer: InvitationCountResponse = try await send(path: "/api/calendar/invitations/count")
        return answer.count
    }

    public func listCalendars() async throws -> [MVCalendar] {
        try await send(path: "/api/calendars")
    }

    /// One event, or one occurrence of a series. `timeZone` is the zone an all-day reminder's
    /// firing time is read in, so its id matches the one a list read in that zone names; without it
    /// the server reads UTC.
    public func getEvent(objectId: UUID, recurrenceId: String? = nil, timeZone: TimeZone? = nil) async throws
        -> EventInstance
    {
        var query: [URLQueryItem] = []
        if let recurrenceId { query.append(URLQueryItem(name: "recurrence_id", value: recurrenceId)) }
        if let timeZone { query.append(URLQueryItem(name: "tz", value: timeZone.identifier)) }
        return try await send(path: "/api/calendar/events/\(objectId)", query: query)
    }

    public func respondToEvent(objectId: UUID, _ request: RespondRequest) async throws -> EventInstance {
        try await send(
            path: "/api/calendar/events/\(objectId)/respond", method: "POST",
            body: try Self.encodeBody(request)
        )
    }

    /// One calendar month of events, series expanded, for the calendars named (every enabled one
    /// without `calendarIds`). `timeZone` is always sent: with it the server cuts the month at
    /// that zone's midnight, without it at UTC's, which puts an evening event in the wrong month.
    /// A multi-day event is returned for every month it touches.
    public func listEvents(
        year: Int, month: Int, calendarIds: [UUID]? = nil, timeZone: TimeZone
    ) async throws -> EventListResponse {
        var query = [URLQueryItem(name: "month", value: String(format: "%04d-%02d", year, month))]
        if let calendarIds {
            query.append(URLQueryItem(name: "calendars", value: calendarIds.map(\.uuidString).joined(separator: ",")))
        }
        query.append(URLQueryItem(name: "tz", value: timeZone.identifier))
        return try await send(path: "/api/calendar/events", query: query)
    }

    /// Every event touching the days `start` up to but not including `end`, series expanded, read
    /// in `timeZone` (the days run from that zone's midnights). The server takes at most
    /// `maxRangeDays` days in one request and answers more with 400.
    public func listEvents(
        start: MVCalendarDay, end: MVCalendarDay, calendarIds: [UUID]? = nil, timeZone: TimeZone
    ) async throws -> EventListResponse {
        var query = [
            URLQueryItem(name: "start", value: start.description), URLQueryItem(name: "end", value: end.description),
        ]
        if let calendarIds {
            query.append(URLQueryItem(name: "calendars", value: calendarIds.map(\.uuidString).joined(separator: ",")))
        }
        query.append(URLQueryItem(name: "tz", value: timeZone.identifier))
        return try await send(path: "/api/calendar/events", query: query)
    }

    /// The most days `listEvents(start:end:)` may span.
    public static let maxRangeDays = 100

    /// Events where any of `attendees` is a guest or the organizer, one hit per event, the
    /// upcoming ones first and nearest first, then the past ones newest first.
    public func searchEvents(attendees: [String], limit: Int, timeZone: TimeZone) async throws -> EventSearchResponse {
        var query = attendees.map { URLQueryItem(name: "attendee", value: $0) }
        query.append(URLQueryItem(name: "limit", value: String(limit)))
        query.append(URLQueryItem(name: "tz", value: timeZone.identifier))
        return try await send(path: "/api/calendar/events/search", query: query)
    }

    public func createEvent(_ request: EventCreateRequest) async throws -> EventInstance {
        try await send(path: "/api/calendar/events", method: "POST", body: try Self.encodeBody(request))
    }

    public func updateEvent(objectId: UUID, _ request: EventUpdateRequest) async throws -> EventInstance {
        try await send(
            path: "/api/calendar/events/\(objectId)", method: "PATCH", body: try Self.encodeBody(request))
    }

    /// Without a `request` the whole object goes; `this` marks one occurrence cancelled instead.
    /// Answers who a cancellation was mailed to; `nil` from a server that answers without a body.
    @discardableResult
    public func deleteEvent(objectId: UUID, _ request: EventDeleteRequest? = nil) async throws -> EventMailOut? {
        let (data, response) = try await rawSend(
            path: "/api/calendar/events/\(objectId)", method: "DELETE", query: [],
            body: try request.map { try Self.encodeBody($0) }, contentType: "application/json")
        try checkStatus(response: response, data: data)
        guard !data.isEmpty else { return nil }
        do {
            return try JSONDecoder.mvDefault.decode(EventDeleteResponse.self, from: data).mailed
        } catch {
            throw MVError.decoding("\(error)")
        }
    }

    public func createCalendar(_ request: CalendarCreateRequest) async throws -> MVCalendar {
        try await send(path: "/api/calendars", method: "POST", body: try Self.encodeBody(request))
    }

    public func updateCalendar(id: UUID, _ request: CalendarUpdateRequest) async throws -> MVCalendar {
        try await send(path: "/api/calendars/\(id)", method: "PATCH", body: try Self.encodeBody(request))
    }

    /// Destroys every event of the calendar on the server. `confirmEventCount` must be the
    /// calendar's `totalCount`; a different number is answered 409 naming the real one.
    public func deleteCalendar(id: UUID, confirmEventCount: Int) async throws {
        try await sendNoContent(
            path: "/api/calendars/\(id)", method: "DELETE",
            query: [URLQueryItem(name: "confirm_event_count", value: String(confirmEventCount))])
    }

    public func getCalendarLinks() async throws -> CalendarLinksOut {
        try await send(path: "/api/calendar/links")
    }

    public func putCalendarLinks(_ request: CalendarLinksUpdateRequest) async throws -> CalendarLinksOut {
        try await send(path: "/api/calendar/links", method: "PUT", body: try Self.encodeBody(request))
    }

    public func listDavAccounts() async throws -> [DavAccountResponse] {
        try await send(path: "/api/dav-accounts")
    }

    public func getDavAccount(id: UUID) async throws -> DavAccountResponse {
        try await send(path: "/api/dav-accounts/\(id)")
    }

    public func createDavAccount(_ request: DavAccountCreateRequest) async throws -> DavAccountResponse {
        try await send(path: "/api/dav-accounts", method: "POST", body: try Self.encodeBody(request))
    }

    public func updateDavAccount(id: UUID, _ request: DavAccountUpdateRequest) async throws -> DavAccountResponse {
        try await send(path: "/api/dav-accounts/\(id)", method: "PATCH", body: try Self.encodeBody(request))
    }

    /// Removes the server's mirror only; nothing on the remote calendar server is touched.
    public func deleteDavAccount(id: UUID) async throws {
        try await sendNoContent(path: "/api/dav-accounts/\(id)", method: "DELETE")
    }

    /// Asks for a sync now rather than at the next poll.
    public func syncDavAccount(id: UUID) async throws -> DavSyncRequested {
        try await send(path: "/api/dav-accounts/\(id)/sync", method: "POST")
    }

    public func getCalendarSettings() async throws -> MVCalendarSettings {
        try await send(path: "/api/settings/calendar")
    }

    public func updateCalendarSettings(_ update: MVCalendarSettingsUpdate) async throws -> MVCalendarSettings {
        try await send(path: "/api/settings/calendar", method: "PUT", body: try Self.encodeBody(update))
    }
}
