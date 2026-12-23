import Foundation

/// One thing that waits for the person, as `GET /api/calendar/invitations` lists it: an event
/// whose own answer is still open (a series once, at its next occurrence still needing one), a
/// change or cancellation the organizer mailed that is not applied yet, or an invitation that
/// reached no calendar.
public struct InvitationItem: ContractModel, Codable, Sendable, Equatable, Identifiable {
    public static let schemaName = "InvitationItemOut"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case item, kind, status, messageId = "message_id", method, uid, summary, start, end, allDay = "all_day",
            oldStart = "old_start", oldEnd = "old_end", organizer, fromAddr = "from_addr", objectId = "object_id",
            recurrenceId = "recurrence_id", calendarId = "calendar_id", rrule, error, overlaps,
            setAside = "set_aside", fromSpam = "from_spam"
    }
    public typealias CodingKeys = ContractKeys

    public enum Kind: String, Sendable, Equatable, Codable {
        case needsAnswer = "needs_answer"
        case pendingReview = "pending_review"
        case unfiled
    }

    /// The key "Not now" is stored under: `event:<object id>` or `mail:<account id>:<message key>`.
    public let item: String
    public let kind: Kind
    /// `pending_review`, `unlinked` or `failed` on a mail item; `nil` on an answer owed.
    public let status: String?
    public let messageId: UUID?
    /// `REQUEST` or `CANCEL` on a mail item.
    public let method: String?
    public let uid: String
    public let summary: String
    /// An answer owed: the occurrence to answer. A change: the time the mail proposes. A
    /// cancellation: the time being cancelled.
    public let start: Date
    public let end: Date
    public let allDay: Bool
    /// A change: the time the calendar holds now.
    public let oldStart: Date?
    public let oldEnd: Date?
    public let organizer: EventOrganizer?
    /// The mail's sender, beside the organizer it names.
    public let fromAddr: String?
    public let objectId: UUID?
    public let recurrenceId: String?
    public let calendarId: UUID?
    public let rrule: String?
    /// The server's reason for an invitation it could not file.
    public let error: String?
    public let overlaps: [EventOverlap]
    public let setAside: Bool
    public let fromSpam: Bool

    public var id: String { item }

    public init(
        item: String, kind: Kind, status: String? = nil, messageId: UUID? = nil, method: String? = nil, uid: String,
        summary: String, start: Date, end: Date, allDay: Bool = false, oldStart: Date? = nil, oldEnd: Date? = nil,
        organizer: EventOrganizer? = nil, fromAddr: String? = nil, objectId: UUID? = nil, recurrenceId: String? = nil,
        calendarId: UUID? = nil, rrule: String? = nil, error: String? = nil, overlaps: [EventOverlap] = [],
        setAside: Bool = false, fromSpam: Bool = false
    ) {
        self.item = item
        self.kind = kind
        self.status = status
        self.messageId = messageId
        self.method = method
        self.uid = uid
        self.summary = summary
        self.start = start
        self.end = end
        self.allDay = allDay
        self.oldStart = oldStart
        self.oldEnd = oldEnd
        self.organizer = organizer
        self.fromAddr = fromAddr
        self.objectId = objectId
        self.recurrenceId = recurrenceId
        self.calendarId = calendarId
        self.rrule = rrule
        self.error = error
        self.overlaps = overlaps
        self.setAside = setAside
        self.fromSpam = fromSpam
    }
}

/// `GET /api/calendar/invitations`: every item, the ones set aside and the ones from mail marked as
/// spam included and flagged; `count` is the items that are neither.
public struct InvitationListResponse: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "InvitationListResponse"
    public enum ContractKeys: String, CodingKey, CaseIterable { case items, count }
    public typealias CodingKeys = ContractKeys

    public let items: [InvitationItem]
    public let count: Int

    public init(items: [InvitationItem], count: Int) {
        self.items = items
        self.count = count
    }
}

/// The body of `POST /api/calendar/invitations/set-aside`: "Not now" for the items named, or its
/// Undo. Answered with the new count (`InvitationCountResponse`).
public struct InvitationSetAsideRequest: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "InvitationSetAsideRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable { case items, setAside = "set_aside" }
    public typealias CodingKeys = ContractKeys

    public let items: [String]
    public let setAside: Bool

    public init(items: [String], setAside: Bool) {
        self.items = items
        self.setAside = setAside
    }
}
