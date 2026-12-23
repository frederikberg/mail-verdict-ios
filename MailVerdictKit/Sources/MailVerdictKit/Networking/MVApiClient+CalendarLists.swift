import Foundation

extension MVApiClient {

    /// Everything that waits for the person: answers owed, changes not applied, invitations in no
    /// calendar, the ones set aside and the ones from spam included and flagged.
    public func listInvitations() async throws -> InvitationListResponse {
        try await send(path: "/api/calendar/invitations")
    }

    /// "Not now" for `items`, or with `setAside` false its Undo. Answers the new count.
    public func setInvitationsAside(_ items: [String], setAside: Bool) async throws -> Int {
        let answer: InvitationCountResponse = try await send(
            path: "/api/calendar/invitations/set-aside", method: "POST",
            body: try Self.encodeBody(InvitationSetAsideRequest(items: items, setAside: setAside)))
        return answer.count
    }

    /// Events whose title, place, notes, guests or organizer hold `query`, in every calendar and
    /// every year: the upcoming ones first and nearest first, then the past ones newest first, one
    /// hit per event. `cursor` reads on from a page's `nextCursor`.
    public func searchEvents(query: String, cursor: String?, limit: Int, timeZone: TimeZone) async throws
        -> EventSearchResponse
    {
        var items = [
            URLQueryItem(name: "q", value: query), URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "tz", value: timeZone.identifier),
        ]
        if let cursor { items.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await send(path: "/api/calendar/events/search", query: items)
    }
}
