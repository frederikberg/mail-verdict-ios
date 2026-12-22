import Foundation

/// Where an event search hit matched, and the text around it: the title or place itself, the notes
/// around the match, or a guest or organizer as "Name <address>".
public struct EventSearchMatch: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "EventSearchMatchOut"
    public enum ContractKeys: String, CodingKey, CaseIterable { case field, text }
    public typealias CodingKeys = ContractKeys

    /// `title`, `place`, `notes`, `guest` or `organizer`.
    public let field: String
    public let text: String

    public init(field: String, text: String) {
        self.field = field
        self.text = text
    }
}

/// One event found by `GET /calendar/events/search`: a single event itself, a series by its next
/// occurrence not yet over (its last one once it has ended).
public struct EventSearchHit: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "EventSearchHitOut"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case objectId = "object_id", recurrenceId = "recurrence_id", calendarId = "calendar_id", uid, summary,
            dtstart, dtend, tz, allDay = "all_day", location, status, rrule, isRecurring = "is_recurring",
            organizer, partstat, upcoming, calendarHidden = "calendar_hidden", match
    }
    public typealias CodingKeys = ContractKeys

    public let objectId: UUID
    public let recurrenceId: String?
    public let calendarId: UUID
    public let uid: String
    public let summary: String
    public let dtstart: Date
    public let dtend: Date
    public let tz: String?
    public let allDay: Bool
    public let location: String?
    public let status: MVEventStatus
    public let rrule: String?
    public let isRecurring: Bool
    public let organizer: EventOrganizer?
    public let partstat: MVPartstat?
    /// Not over yet; the server lists these first, nearest first.
    public let upcoming: Bool
    public let calendarHidden: Bool
    public let match: EventSearchMatch

    public init(
        objectId: UUID, recurrenceId: String?, calendarId: UUID, uid: String, summary: String, dtstart: Date,
        dtend: Date, tz: String?, allDay: Bool, location: String?, status: MVEventStatus, rrule: String?,
        isRecurring: Bool, organizer: EventOrganizer?, partstat: MVPartstat?, upcoming: Bool, calendarHidden: Bool,
        match: EventSearchMatch
    ) {
        self.objectId = objectId
        self.recurrenceId = recurrenceId
        self.calendarId = calendarId
        self.uid = uid
        self.summary = summary
        self.dtstart = dtstart
        self.dtend = dtend
        self.tz = tz
        self.allDay = allDay
        self.location = location
        self.status = status
        self.rrule = rrule
        self.isRecurring = isRecurring
        self.organizer = organizer
        self.partstat = partstat
        self.upcoming = upcoming
        self.calendarHidden = calendarHidden
        self.match = match
    }

    public var key: MVEventKey {
        MVEventKey(objectId: objectId.uuidString.lowercased(), recurrenceId: recurrenceId)
    }
}

public struct EventSearchResponse: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "EventSearchResponse"
    public enum ContractKeys: String, CodingKey, CaseIterable { case hits, nextCursor = "next_cursor", truncated }
    public typealias CodingKeys = ContractKeys

    public let hits: [EventSearchHit]
    public let nextCursor: String?
    /// The server's time ran out before every candidate was read: a hit may be missing.
    @MVDefaulted<MVDefaultFalse> public var truncated: Bool

    public init(hits: [EventSearchHit], nextCursor: String? = nil, truncated: Bool = false) {
        self.hits = hits
        self.nextCursor = nextCursor
        self.truncated = truncated
    }
}
