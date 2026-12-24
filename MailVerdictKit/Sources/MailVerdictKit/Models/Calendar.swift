import Foundation

// Mirrors mail_verdict/api/schemas.py's calendar, event, DAV account and invitation shapes: the
// reader's invitation card, event pages and forms, the calendars sheet and the calendar servers.

public enum MVPartstat: String, Sendable, Equatable, CaseIterable, Codable {
    case needsAction = "needs-action"
    case accepted
    case declined
    case tentative
}

/// An organizer's change or cancellation of an occurrence that arrived by mail and waits in the
/// invitations list to be applied. Open: a value this build does not know says nothing.
public struct MVHeldChange: MVOpenString {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let neutral = Self(rawValue: "")
    public static let change = Self(rawValue: "change")
    public static let cancellation = Self(rawValue: "cancellation")
}

public enum MVAttendeeRole: String, Sendable, Equatable, CaseIterable, Codable {
    case chair
    case reqParticipant = "req-participant"
    case optParticipant = "opt-participant"
    case nonParticipant = "non-participant"
}

public enum MVEventStatus: String, Sendable, Equatable, CaseIterable, Codable {
    case confirmed
    case tentative
    case cancelled
}

public enum MVEventTransparency: String, Sendable, Equatable, CaseIterable, Codable {
    case opaque
    case transparent
}

/// The `Invitation.status` values the backend's `calendar/intake.py` can write. `unknown(_:)` is
/// not a value the backend sends today — it exists so a status this client has not been taught
/// about yet decodes as "nothing to show" (the card's own rule for `ignored`/`pending`, see
/// `calendar/intake.py`'s own note on `InvitationStatus`) rather than failing the whole message.
public enum MVInvitationStatus: Sendable, Equatable, Codable {
    case imported
    case updated
    case unlinked
    case cancelled
    case ignoredStale
    case failed
    case ignored
    case unauthorized
    case pending
    case pendingReview
    case unknown(String)

    private static let wireValues: [String: MVInvitationStatus] = [
        "imported": .imported, "updated": .updated, "unlinked": .unlinked,
        "cancelled": .cancelled, "ignored_stale": .ignoredStale, "failed": .failed,
        "ignored": .ignored, "unauthorized": .unauthorized, "pending": .pending,
        "pending_review": .pendingReview,
    ]

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self.wireValues[raw] ?? .unknown(raw)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        let raw =
            Self.wireValues.first(where: { $0.value == self })?.key
            ?? { if case .unknown(let value) = self { return value } else { return "unknown" } }()
        try container.encode(raw)
    }
}

public struct EventAttendee: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "EventAttendeeOut"
    public enum ContractKeys: String, CodingKey, CaseIterable { case email, cn, partstat, role }
    public typealias CodingKeys = ContractKeys

    public let email: String
    public let cn: String?
    public let partstat: MVPartstat
    public let role: MVAttendeeRole

    public init(email: String, cn: String?, partstat: MVPartstat, role: MVAttendeeRole) {
        self.email = email
        self.cn = cn
        self.partstat = partstat
        self.role = role
    }
}

public struct EventOrganizer: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "EventOrganizerOut"
    public enum ContractKeys: String, CodingKey, CaseIterable { case email, cn }
    public typealias CodingKeys = ContractKeys

    public let email: String
    public let cn: String?

    public init(email: String, cn: String?) {
        self.email = email
        self.cn = cn
    }
}

/// The last outbox row this identity's respond produced for an event — `nil` until an RSVP has
/// ever been sent.
public struct OwnReply: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "OwnReplyOut"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case partstat, outboxId = "outbox_id", outboxStatus = "outbox_status", error,
            updatedAt = "updated_at"
    }
    public typealias CodingKeys = ContractKeys

    public let partstat: MVPartstat
    public let outboxId: UUID
    public let outboxStatus: String
    public let error: String?
    public let updatedAt: Date

    public init(partstat: MVPartstat, outboxId: UUID, outboxStatus: String, error: String?, updatedAt: Date) {
        self.partstat = partstat
        self.outboxId = outboxId
        self.outboxStatus = outboxStatus
        self.error = error
        self.updatedAt = updatedAt
    }
}

/// One DISPLAY alarm — exactly one of `offsetMinutes`/`at` is set, iCalendar's own sign
/// convention kept (negative offset = before the start).
///
/// Read back, a reminder also names its firing on this instance: `id` (`mvr-<32 hex>@<UTC time>`,
/// which changes when the event moves) and `firesAt`. Both are `nil` where the reminder does not
/// fire on the instance: an absolute reminder on another occurrence of its series, or a series
/// read as a whole, which is what a create or a whole-series change of a repeating event answers
/// with, so those ids arrive with the next list read. The server ignores both on a write.
public struct EventReminder: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "EventReminder"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case offsetMinutes = "offset_minutes", at, id, firesAt = "fires_at"
    }
    public typealias CodingKeys = ContractKeys

    public let offsetMinutes: Int?
    public let at: Date?
    public let id: String?
    public let firesAt: Date?

    public init(offsetMinutes: Int? = nil, at: Date? = nil, id: String? = nil, firesAt: Date? = nil) {
        self.offsetMinutes = offsetMinutes
        self.at = at
        self.id = id
        self.firesAt = firesAt
    }
}

/// One event instance — the master, or one named occurrence (`recurrenceId` set).
public struct EventInstance: ContractModel, Codable, Sendable, Equatable, Identifiable {
    public static let schemaName = "EventInstanceOut"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case objectId = "object_id", recurrenceId = "recurrence_id", calendarId = "calendar_id",
            uid, summary, dtstart, dtend, tz, allDay = "all_day", location, description, status,
            sequence, rrule, organizer, attendees, partstat, isRecurring = "is_recurring",
            isException = "is_exception", pending, syncError = "sync_error",
            ownReply = "own_reply", sourceMessageId = "source_message_id", readOnly = "read_only",
            reminders, transparency, url, reminds, mailed, overlaps, heldChange = "held_change"
    }
    public typealias CodingKeys = ContractKeys

    /// The occurrence's identity: every occurrence of a series shares one `objectId`, so a list
    /// of instances (and the merge of two month windows that both return a multi-day event) is
    /// keyed by `objectId` and `recurrenceId` together.
    public var id: MVEventKey { MVEventKey(self) }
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
    public let description: String?
    public let status: MVEventStatus
    public let sequence: Int
    public let rrule: String?
    public let organizer: EventOrganizer?
    public let attendees: [EventAttendee]
    public let partstat: MVPartstat?
    public let isRecurring: Bool
    public let isException: Bool
    public let pending: Bool
    public let syncError: String?
    public let ownReply: OwnReply?
    public let sourceMessageId: UUID?
    public let readOnly: Bool
    public let reminders: [EventReminder]
    public let transparency: MVEventTransparency
    /// The event's own link, only ever http or https (the server drops any other scheme).
    public let url: String?
    /// Whether this occurrence reminds the person at all: it has reminders, is not cancelled or
    /// declined, is not an unanswered invitation from mail marked as spam, and its calendar is
    /// offered and has its reminders on.
    @MVDefaulted<MVDefaultFalse> public var reminds: Bool
    /// Who the write this instance answers mailed, by kind; `nil` on every read. The phone says
    /// what was sent from this, never from a rule of its own.
    public let mailed: EventMailOut?
    /// Up to three other events this one overlaps, worked out by the server: busy, timed, not
    /// declined or cancelled, in shown calendars. A list (possibly empty) only while the person's
    /// own answer is "no answer" or Tentative, `nil` otherwise.
    public let overlaps: [EventOverlap]?
    /// A change or cancellation by the organizer's mail that waits to be applied; the event is
    /// still shown as it was. A held cancellation already answers `reminds` false.
    public internal(set) var heldChange: MVHeldChange?

    public init(
        objectId: UUID, recurrenceId: String?, calendarId: UUID, uid: String, summary: String,
        dtstart: Date, dtend: Date, tz: String?, allDay: Bool, location: String?,
        description: String?, status: MVEventStatus, sequence: Int, rrule: String?,
        organizer: EventOrganizer?, attendees: [EventAttendee] = [], partstat: MVPartstat?,
        isRecurring: Bool, isException: Bool, pending: Bool, syncError: String?,
        ownReply: OwnReply?, sourceMessageId: UUID?, readOnly: Bool,
        reminders: [EventReminder] = [], transparency: MVEventTransparency, url: String? = nil,
        reminds: Bool = false, mailed: EventMailOut? = nil,
        overlaps: [EventOverlap]? = nil, heldChange: MVHeldChange? = nil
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
        self.description = description
        self.status = status
        self.sequence = sequence
        self.rrule = rrule
        self.organizer = organizer
        self.attendees = attendees
        self.partstat = partstat
        self.isRecurring = isRecurring
        self.isException = isException
        self.pending = pending
        self.syncError = syncError
        self.ownReply = ownReply
        self.sourceMessageId = sourceMessageId
        self.readOnly = readOnly
        self.reminders = reminders
        self.transparency = transparency
        self.url = url
        self.reminds = reminds
        self.mailed = mailed
        self.overlaps = overlaps
        self.heldChange = heldChange
    }
}

/// Another event an invitation overlaps, as the server names it.
public struct EventOverlap: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "EventOverlapOut"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case objectId = "object_id", recurrenceId = "recurrence_id", summary, start, end,
            calendarId = "calendar_id"
    }
    public typealias CodingKeys = ContractKeys

    public let objectId: UUID
    public let recurrenceId: String?
    public let summary: String
    public let start: Date
    public let end: Date
    public let calendarId: UUID

    public init(objectId: UUID, recurrenceId: String?, summary: String, start: Date, end: Date, calendarId: UUID) {
        self.objectId = objectId
        self.recurrenceId = recurrenceId
        self.summary = summary
        self.start = start
        self.end = end
        self.calendarId = calendarId
    }
}

/// Who an event write mailed, as addresses: guests added got an invitation, guests removed a
/// cancellation, the rest an update. Empty lists when it mailed nobody.
public struct EventMailOut: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "EventMailOut"
    public enum ContractKeys: String, CodingKey, CaseIterable { case invited, updated, cancelled }
    public typealias CodingKeys = ContractKeys

    public let invited: [String]
    public let updated: [String]
    public let cancelled: [String]

    public init(invited: [String] = [], updated: [String] = [], cancelled: [String] = []) {
        self.invited = invited
        self.updated = updated
        self.cancelled = cancelled
    }

    /// Everyone who got a mail of any kind.
    public var count: Int { invited.count + updated.count + cancelled.count }
}

public struct RespondRequest: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "RespondRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case identityId = "identity_id", partstat, comment, recurrenceId = "recurrence_id"
        case sendReply = "send_reply", reminders
    }
    public typealias CodingKeys = ContractKeys

    /// Only these three are a legal RSVP — `.needsAction` is never sent, only ever received.
    public enum Reply: String, Sendable, Equatable, Codable {
        case accepted
        case declined
        case tentative
    }

    public let identityId: UUID
    public let partstat: Reply
    public let comment: String?
    public let recurrenceId: String?
    /// `false` records the answer without mailing the organizer.
    @MVDefaulted<MVDefaultTrue> public var sendReply: Bool
    /// The person's own reminders, written to their copy and never into the reply: `nil` leaves
    /// the event's reminders as they are, `[]` removes them. With `recurrenceId` they go on that
    /// occurrence, else on the series.
    public let reminders: [EventReminder]?

    public init(
        identityId: UUID, partstat: Reply, comment: String? = nil, recurrenceId: String? = nil, sendReply: Bool = true,
        reminders: [EventReminder]? = nil
    ) {
        self.identityId = identityId
        self.partstat = partstat
        self.comment = comment
        self.recurrenceId = recurrenceId
        self.sendReply = sendReply
        self.reminders = reminders
    }
}

public struct ImportInvitationRequest: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "ImportInvitationRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable { case calendarId = "calendar_id", link }
    public typealias CodingKeys = ContractKeys

    public let calendarId: UUID?
    @MVDefaulted<MVDefaultFalse> public var link: Bool

    public init(calendarId: UUID? = nil, link: Bool = false) {
        self.calendarId = calendarId
        self.link = link
    }
}

/// The parsed invitation, its intake status, and the calendar it ended up in (or would, or did
/// before something went wrong) — `GET /api/calendar/invitations/{messageId}`.
public struct Invitation: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "InvitationResponse"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case messageId = "message_id", method, status, uid, summary, dtstart, dtend,
            allDay = "all_day", location, organizer, attendees, ownAddress = "own_address",
            sequence, calendarId = "calendar_id", calendarName = "calendar_name",
            objectId = "object_id", error, ownReply = "own_reply", fromAddr = "from_addr"
    }
    public typealias CodingKeys = ContractKeys

    public enum Method: String, Sendable, Equatable, Codable {
        case request = "REQUEST"
        case reply = "REPLY"
        case cancel = "CANCEL"
        case counter = "COUNTER"
    }

    public let messageId: UUID
    public let method: Method
    public let status: MVInvitationStatus
    public let uid: String
    public let summary: String
    public let dtstart: Date
    public let dtend: Date
    public let allDay: Bool
    public let location: String?
    public let organizer: EventOrganizer?
    public let attendees: [EventAttendee]
    public let ownAddress: String?
    public let sequence: Int
    public let calendarId: UUID?
    public let calendarName: String?
    public let objectId: UUID?
    public let error: String?
    public let ownReply: OwnReply?
    /// The message's own envelope sender — shown next to `organizer` on a `pendingReview` card so
    /// a forged ORGANIZER line is obvious at a glance. A hint for a person to judge, not a check
    /// the backend enforces.
    public let fromAddr: String?

    public init(
        messageId: UUID, method: Method, status: MVInvitationStatus, uid: String, summary: String,
        dtstart: Date, dtend: Date, allDay: Bool, location: String?, organizer: EventOrganizer?,
        attendees: [EventAttendee] = [], ownAddress: String?, sequence: Int, calendarId: UUID?,
        calendarName: String?, objectId: UUID?, error: String?, ownReply: OwnReply?,
        fromAddr: String?
    ) {
        self.messageId = messageId
        self.method = method
        self.status = status
        self.uid = uid
        self.summary = summary
        self.dtstart = dtstart
        self.dtend = dtend
        self.allDay = allDay
        self.location = location
        self.organizer = organizer
        self.attendees = attendees
        self.ownAddress = ownAddress
        self.sequence = sequence
        self.calendarId = calendarId
        self.calendarName = calendarName
        self.objectId = objectId
        self.error = error
        self.ownReply = ownReply
        self.fromAddr = fromAddr
    }
}

public enum MVCalendarIntakeState: String, Sendable, Equatable, CaseIterable, Codable {
    case none
    case importOnly = "import"
    case importAndLink = "import_and_link"
}

/// A calendar, merged with its preferences — `GET /api/calendars`. Named `MVCalendar` rather
/// than `Calendar`: this package imports `Foundation`, whose own `Calendar` (the date-calculation
/// type) would otherwise collide with a bare `Calendar` in every file that also needs a date
/// computation.
public struct MVCalendar: ContractModel, Codable, Sendable, Equatable, Identifiable {
    public static let schemaName = "CalendarResponse"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case id, davAccountId = "dav_account_id", davAccountName = "dav_account_name",
            displayName = "display_name", color, colorOverride = "color_override",
            isVisible = "is_visible", isEnabled = "is_enabled", readOnly = "read_only",
            identityId = "identity_id", intake, supportedComponents = "supported_components",
            holdsEvents = "holds_events", syncError = "sync_error",
            initialSyncDone = "initial_sync_done", totalCount = "total_count",
            defaultReminderMinutes = "default_reminder_minutes",
            remindersEnabled = "reminders_enabled",
            resolvedDefaultReminderMinutes = "resolved_default_reminder_minutes",
            notifyReminders = "notify_reminders"
    }
    public typealias CodingKeys = ContractKeys

    public let id: UUID
    public let davAccountId: UUID
    public let davAccountName: String
    public let displayName: String
    public let color: String
    public let colorOverride: String?
    public let isVisible: Bool
    public let isEnabled: Bool
    public let readOnly: Bool
    public let identityId: UUID?
    public let intake: MVCalendarIntakeState
    public let supportedComponents: [String]
    public let holdsEvents: Bool
    public let syncError: String?
    public let initialSyncDone: Bool
    public let totalCount: Int
    public let defaultReminderMinutes: Int?
    public let remindersEnabled: Bool?
    public let resolvedDefaultReminderMinutes: Int?
    /// "Reminders from this calendar", for the person on every device, as the server resolves it.
    /// `nil` from a server that does not say, which a copy saved before it did also reads as.
    public let notifyReminders: Bool?

    public init(
        id: UUID, davAccountId: UUID, davAccountName: String, displayName: String, color: String,
        colorOverride: String?, isVisible: Bool, isEnabled: Bool, readOnly: Bool,
        identityId: UUID?, intake: MVCalendarIntakeState, supportedComponents: [String] = [],
        holdsEvents: Bool, syncError: String?, initialSyncDone: Bool, totalCount: Int,
        defaultReminderMinutes: Int?, remindersEnabled: Bool?,
        resolvedDefaultReminderMinutes: Int?, notifyReminders: Bool? = nil
    ) {
        self.id = id
        self.davAccountId = davAccountId
        self.davAccountName = davAccountName
        self.displayName = displayName
        self.color = color
        self.colorOverride = colorOverride
        self.isVisible = isVisible
        self.isEnabled = isEnabled
        self.readOnly = readOnly
        self.identityId = identityId
        self.intake = intake
        self.supportedComponents = supportedComponents
        self.holdsEvents = holdsEvents
        self.syncError = syncError
        self.initialSyncDone = initialSyncDone
        self.totalCount = totalCount
        self.defaultReminderMinutes = defaultReminderMinutes
        self.remindersEnabled = remindersEnabled
        self.resolvedDefaultReminderMinutes = resolvedDefaultReminderMinutes
        self.notifyReminders = notifyReminders
    }
}

// MARK: - Event writes and the month list

/// A guest named on a new event.
public struct EventAttendeeIn: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "EventAttendeeIn"
    public enum ContractKeys: String, CodingKey, CaseIterable { case email, cn }
    public typealias CodingKeys = ContractKeys

    public let email: String
    public let cn: String?

    public init(email: String, cn: String? = nil) {
        self.email = email
        self.cn = cn
    }
}

/// Which events of a series a change or a delete applies to. The server also knows `following`
/// and answers it with 422, so it is not offered.
public enum MVEventScope: String, Sendable, Equatable, CaseIterable, Codable {
    case this
    case all
}

/// `POST /api/calendar/events`. `dtstart` and `dtend` are wire text, never a `Date`:
/// `MVDateFormatting` writes an instant with an offset, which is right for none of the three
/// forms the server reads. A timed event created with `tz` is sent as the wall-clock reading in
/// that zone without an offset (`2026-12-24T15:00:00`); an all-day event, without `tz`, as UTC
/// midnight of its first day with `dtend` the exclusive end; an edit (`EventUpdateRequest`)
/// sends UTC instants and never `tz`. A `uid` makes the create idempotent per calendar.
/// `sourceMessageId` names the mail the event was made from; a message the person cannot reach is
/// answered 404 or 403 before anything is written.
public struct EventCreateRequest: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "EventCreateRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case calendarId = "calendar_id", summary, dtstart, dtend, tz, allDay = "all_day", location,
            description, rrule, attendees, reminders, transparency, uid, url,
            sourceMessageId = "source_message_id", notify
    }
    public typealias CodingKeys = ContractKeys

    public let calendarId: UUID
    public let summary: String
    public let dtstart: String
    public let dtend: String
    public let tz: String?
    @MVDefaulted<MVDefaultFalse> public var allDay: Bool
    public let location: String?
    public let description: String?
    /// The raw RRULE value, without the `RRULE:` prefix.
    public let rrule: String?
    /// Guests are mailed an invitation at once, so the calendar needs a linked identity.
    public let attendees: [EventAttendeeIn]?
    public let reminders: [EventReminder]?
    public let transparency: MVEventTransparency?
    public let uid: String?
    /// http or https only, at most 2048 characters.
    public let url: String?
    public let sourceMessageId: UUID?
    /// `false` stores the event with its guests and mails nobody; `nil` leaves the server's default
    /// (mail them).
    public let notify: Bool?

    public init(
        calendarId: UUID, summary: String, dtstart: String, dtend: String, tz: String? = nil,
        allDay: Bool = false, location: String? = nil, description: String? = nil, rrule: String? = nil,
        attendees: [EventAttendeeIn]? = nil, reminders: [EventReminder]? = nil,
        transparency: MVEventTransparency? = nil, uid: String? = nil, url: String? = nil,
        sourceMessageId: UUID? = nil, notify: Bool? = nil
    ) {
        self.calendarId = calendarId
        self.summary = summary
        self.dtstart = dtstart
        self.dtend = dtend
        self.tz = tz
        self.allDay = allDay
        self.location = location
        self.description = description
        self.rrule = rrule
        self.attendees = attendees
        self.reminders = reminders
        self.transparency = transparency
        self.uid = uid
        self.url = url
        self.sourceMessageId = sourceMessageId
        self.notify = notify
    }
}

/// `PATCH /api/calendar/events/{id}`. The server leaves a `nil` field alone, so a text field is
/// cleared with `""` (`rrule` and `url` included: `""` makes the event stop repeating, or drops its
/// link) and `reminders` with
/// `[]`. `scope` `this` needs `recurrenceId`; the other way round the server answers 400. The
/// server refuses `tz` here (422), so this type does not carry it. `attendees` replaces the whole
/// series' guest list (422 with `scope` `this`); whether the change mails anyone is the server's
/// to decide and `notify` `false` stops it.
public struct EventUpdateRequest: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "EventUpdateRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case calendarId = "calendar_id", summary, dtstart, dtend, allDay = "all_day", location,
            description, rrule, scope, recurrenceId = "recurrence_id", reminders, transparency, url,
            attendees, notify
    }
    public typealias CodingKeys = ContractKeys

    /// Moves the event to this calendar.
    public let calendarId: UUID?
    public let summary: String?
    public let dtstart: String?
    public let dtend: String?
    public let allDay: Bool?
    public let location: String?
    public let description: String?
    public let rrule: String?
    public let scope: MVEventScope?
    public let recurrenceId: String?
    public let reminders: [EventReminder]?
    public let transparency: MVEventTransparency?
    public let url: String?
    public let attendees: [EventAttendeeIn]?
    public let notify: Bool?

    public init(
        calendarId: UUID? = nil, summary: String? = nil, dtstart: String? = nil, dtend: String? = nil,
        allDay: Bool? = nil, location: String? = nil, description: String? = nil, rrule: String? = nil,
        scope: MVEventScope? = nil, recurrenceId: String? = nil, reminders: [EventReminder]? = nil,
        transparency: MVEventTransparency? = nil, url: String? = nil, attendees: [EventAttendeeIn]? = nil,
        notify: Bool? = nil
    ) {
        self.calendarId = calendarId
        self.summary = summary
        self.dtstart = dtstart
        self.dtend = dtend
        self.allDay = allDay
        self.location = location
        self.description = description
        self.rrule = rrule
        self.scope = scope
        self.recurrenceId = recurrenceId
        self.reminders = reminders
        self.transparency = transparency
        self.url = url
        self.attendees = attendees
        self.notify = notify
    }
}

/// `GET /api/calendar/invitations/count`: how many invitation items wait for the person, set-aside
/// and spam ones not counted.
public struct InvitationCountResponse: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "InvitationCountResponse"
    public enum ContractKeys: String, CodingKey, CaseIterable { case count }
    public typealias CodingKeys = ContractKeys

    public let count: Int

    public init(count: Int) {
        self.count = count
    }
}

/// The optional body of `DELETE /api/calendar/events/{id}`: without it the whole object goes.
public struct EventDeleteRequest: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "EventDeleteRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable { case scope, recurrenceId = "recurrence_id", notify }
    public typealias CodingKeys = ContractKeys

    public let scope: MVEventScope?
    public let recurrenceId: String?
    /// `false` deletes without mailing the guests a cancellation.
    public let notify: Bool?

    public init(scope: MVEventScope? = nil, recurrenceId: String? = nil, notify: Bool? = nil) {
        self.scope = scope
        self.recurrenceId = recurrenceId
        self.notify = notify
    }
}

/// One calendar month of events — `GET /api/calendar/events`. A multi-day event comes back in
/// every month it touches, so two months are merged by `EventInstance.id`.
public struct EventListResponse: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "EventListResponse"
    public enum ContractKeys: String, CodingKey, CaseIterable { case events, truncated }
    public typealias CodingKeys = ContractKeys

    public let events: [EventInstance]
    /// The server ran out of time expanding series: `events` may be missing some, and an empty
    /// list is not a free month.
    @MVDefaulted<MVDefaultFalse> public var truncated: Bool

    public init(events: [EventInstance], truncated: Bool = false) {
        self.events = events
        self.truncated = truncated
    }
}

// MARK: - Calendars

private extension KeyedEncodingContainer {
    /// A `PATCH` field with three states: `nil` is left out (leave it), `.some(nil)` is written as
    /// `null` (clear it) and `.some(.some(value))` sets it — see `AccountUpdateRequest`.
    mutating func encodeClearable<T: Encodable>(_ value: T??, forKey key: Key) throws {
        guard let value else { return }
        if let value {
            try encode(value, forKey: key)
        } else {
            try encodeNil(forKey: key)
        }
    }
}

public struct CalendarCreateRequest: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "CalendarCreateRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case davAccountId = "dav_account_id", displayName = "display_name", color
    }
    public typealias CodingKeys = ContractKeys

    public let davAccountId: UUID
    public let displayName: String
    public let color: String?

    public init(davAccountId: UUID, displayName: String, color: String? = nil) {
        self.davAccountId = davAccountId
        self.displayName = displayName
        self.color = color
    }
}

/// `PATCH /api/calendars/{id}`, read with `exclude_unset`: an absent key leaves the field and
/// `null` clears it. `colorOverride` `null` falls back to the server's colour, `identityId`
/// unlinks the answering address, `defaultReminderMinutes` and `remindersEnabled` `null`
/// inherit the person's general reminder setting, and `notifyReminders` `null` puts "Reminders
/// from this calendar" back on its default (on, off for a read-only calendar).
public struct CalendarUpdateRequest: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "CalendarUpdateRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case displayName = "display_name", colorOverride = "color_override", isVisible = "is_visible",
            isEnabled = "is_enabled", identityId = "identity_id", intake,
            defaultReminderMinutes = "default_reminder_minutes", remindersEnabled = "reminders_enabled",
            notifyReminders = "notify_reminders"
    }
    public typealias CodingKeys = ContractKeys

    /// A rename on the calendar server itself.
    public let displayName: String?
    public let colorOverride: String??
    public let isVisible: Bool?
    public let isEnabled: Bool?
    public let identityId: UUID??
    public let intake: MVCalendarIntakeState?
    public let defaultReminderMinutes: Int??
    public let remindersEnabled: Bool??
    public let notifyReminders: Bool??

    public init(
        displayName: String? = nil, colorOverride: String?? = nil, isVisible: Bool? = nil,
        isEnabled: Bool? = nil, identityId: UUID?? = nil, intake: MVCalendarIntakeState? = nil,
        defaultReminderMinutes: Int?? = nil, remindersEnabled: Bool?? = nil, notifyReminders: Bool?? = nil
    ) {
        self.displayName = displayName
        self.colorOverride = colorOverride
        self.isVisible = isVisible
        self.isEnabled = isEnabled
        self.identityId = identityId
        self.intake = intake
        self.defaultReminderMinutes = defaultReminderMinutes
        self.remindersEnabled = remindersEnabled
        self.notifyReminders = notifyReminders
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(displayName, forKey: .displayName)
        try container.encodeClearable(colorOverride, forKey: .colorOverride)
        try container.encodeIfPresent(isVisible, forKey: .isVisible)
        try container.encodeIfPresent(isEnabled, forKey: .isEnabled)
        try container.encodeClearable(identityId, forKey: .identityId)
        try container.encodeIfPresent(intake, forKey: .intake)
        try container.encodeClearable(defaultReminderMinutes, forKey: .defaultReminderMinutes)
        try container.encodeClearable(remindersEnabled, forKey: .remindersEnabled)
        try container.encodeClearable(notifyReminders, forKey: .notifyReminders)
    }
}

/// One identity's row of the address-to-calendar mapping.
public struct CalendarLinkRowOut: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "CalendarLinkRowOut"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case identityId = "identity_id", identityAddress = "identity_address", accountId = "account_id",
            calendarIds = "calendar_ids", receivesInvitationsCalendarId = "receives_invitations_calendar_id"
    }
    public typealias CodingKeys = ContractKeys

    public let identityId: UUID
    public let identityAddress: String
    public let accountId: UUID
    public let calendarIds: [UUID]
    public let receivesInvitationsCalendarId: UUID?

    public init(
        identityId: UUID, identityAddress: String, accountId: UUID, calendarIds: [UUID],
        receivesInvitationsCalendarId: UUID?
    ) {
        self.identityId = identityId
        self.identityAddress = identityAddress
        self.accountId = accountId
        self.calendarIds = calendarIds
        self.receivesInvitationsCalendarId = receivesInvitationsCalendarId
    }
}

/// `GET /api/calendar/links`: the whole mapping and the revision a replacement must name.
public struct CalendarLinksOut: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "CalendarLinksOut"
    public enum ContractKeys: String, CodingKey, CaseIterable { case baseRevision = "base_revision", rows }
    public typealias CodingKeys = ContractKeys

    public let baseRevision: Int
    public let rows: [CalendarLinkRowOut]

    public init(baseRevision: Int, rows: [CalendarLinkRowOut]) {
        self.baseRevision = baseRevision
        self.rows = rows
    }
}

public struct CalendarLinkRowIn: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "CalendarLinkRowIn"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case identityId = "identity_id", calendarIds = "calendar_ids",
            receivesInvitationsCalendarId = "receives_invitations_calendar_id"
    }
    public typealias CodingKeys = ContractKeys

    public let identityId: UUID
    public let calendarIds: [UUID]
    /// Required for an identity with linked calendars: exactly one of `calendarIds`.
    public let receivesInvitationsCalendarId: UUID?

    public init(identityId: UUID, calendarIds: [UUID], receivesInvitationsCalendarId: UUID?) {
        self.identityId = identityId
        self.calendarIds = calendarIds
        self.receivesInvitationsCalendarId = receivesInvitationsCalendarId
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(identityId, forKey: .identityId)
        try container.encode(calendarIds, forKey: .calendarIds)
        try container.encode(receivesInvitationsCalendarId, forKey: .receivesInvitationsCalendarId)
    }
}

/// `PUT /api/calendar/links` replaces the whole mapping; a `baseRevision` older than the
/// server's is answered 409.
public struct CalendarLinksUpdateRequest: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "CalendarLinksUpdateRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable { case baseRevision = "base_revision", rows }
    public typealias CodingKeys = ContractKeys

    public let baseRevision: Int
    public let rows: [CalendarLinkRowIn]

    public init(baseRevision: Int, rows: [CalendarLinkRowIn]) {
        self.baseRevision = baseRevision
        self.rows = rows
    }
}

// MARK: - Calendar servers

/// One calendar or address book of a calendar server, as `DavAccountResponse` nests it.
public struct DavCollectionSummary: ContractModel, Codable, Sendable, Equatable, Identifiable {
    public static let schemaName = "DavCollectionSummary"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case id, kind, displayName = "display_name", syncTier = "sync_tier",
            initialSyncDone = "initial_sync_done", totalCount = "total_count",
            backfillTotal = "backfill_total", lastSyncedAt = "last_synced_at"
    }
    public typealias CodingKeys = ContractKeys

    public let id: UUID
    /// `"calendar"` or `"addressbook"`.
    public let kind: String
    public let displayName: String?
    public let syncTier: String?
    public let initialSyncDone: Bool
    public let totalCount: Int
    /// How many objects the first sync expects; `nil` until it knows.
    public let backfillTotal: Int?
    public let lastSyncedAt: Date?

    public init(
        id: UUID, kind: String, displayName: String?, syncTier: String?, initialSyncDone: Bool,
        totalCount: Int, backfillTotal: Int?, lastSyncedAt: Date?
    ) {
        self.id = id
        self.kind = kind
        self.displayName = displayName
        self.syncTier = syncTier
        self.initialSyncDone = initialSyncDone
        self.totalCount = totalCount
        self.backfillTotal = backfillTotal
        self.lastSyncedAt = lastSyncedAt
    }
}

/// A calendar server (a DAV account) — `GET /api/dav-accounts`.
public struct DavAccountResponse: ContractModel, Codable, Sendable, Equatable, Identifiable {
    public static let schemaName = "DavAccountResponse"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case id, name, discoveryUrl = "discovery_url", username, isActive = "is_active", state,
            stateError = "state_error", stateProblem = "state_problem", lastPolledAt = "last_polled_at", collections,
            createdAt = "created_at", updatedAt = "updated_at"
    }
    public typealias CodingKeys = ContractKeys

    public let id: UUID
    public let name: String
    public let discoveryUrl: String
    public let username: String
    public let isActive: Bool
    /// `created`, `syncing`, `active`, `error` or `disabled`.
    public let state: String
    public let stateError: String?
    /// What `stateError` says went wrong, as the server reads its words: `sign_in_refused`,
    /// `account_not_found`, `unreachable` or `unknown`; `nil` while the state is no error, and
    /// from a server too old to say (`MVCalendarServerError.kind` then reads the words itself).
    public let stateProblem: String?
    public let lastPolledAt: Date?
    public let collections: [DavCollectionSummary]
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        id: UUID, name: String, discoveryUrl: String, username: String, isActive: Bool, state: String,
        stateError: String?, stateProblem: String? = nil, lastPolledAt: Date?,
        collections: [DavCollectionSummary] = [], createdAt: Date, updatedAt: Date
    ) {
        self.id = id
        self.name = name
        self.discoveryUrl = discoveryUrl
        self.username = username
        self.isActive = isActive
        self.state = state
        self.stateError = stateError
        self.stateProblem = stateProblem
        self.lastPolledAt = lastPolledAt
        self.collections = collections
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct DavAccountCreateRequest: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "DavAccountCreateRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case name, discoveryUrl = "discovery_url", username, password
    }
    public typealias CodingKeys = ContractKeys

    public let name: String
    public let discoveryUrl: String
    public let username: String
    public let password: String

    public init(name: String, discoveryUrl: String, username: String, password: String) {
        self.name = name
        self.discoveryUrl = discoveryUrl
        self.username = username
        self.password = password
    }
}

/// `PATCH /api/dav-accounts/{id}`; an empty body is answered 400. A new `password` makes a
/// running account reconnect.
public struct DavAccountUpdateRequest: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "DavAccountUpdateRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable { case name, password, isActive = "is_active" }
    public typealias CodingKeys = ContractKeys

    public let name: String?
    public let password: String?
    public let isActive: Bool?

    public init(name: String? = nil, password: String? = nil, isActive: Bool? = nil) {
        self.name = name
        self.password = password
        self.isActive = isActive
    }
}

/// The answer to `POST /api/dav-accounts/{id}/sync`. Not a named schema of its own.
public struct DavSyncRequested: Codable, Sendable, Equatable {
    public let status: String
    public let davAccountId: UUID

    enum CodingKeys: String, CodingKey { case status, davAccountId = "dav_account_id" }
}

// MARK: - Calendar settings

/// The person's own `calendar` settings — `GET` and `PUT /api/settings/calendar`. Not a
/// `ContractModel`: the settings route answers an untyped object, and the category is left out of
/// `MVSettingsCategory` so the generic settings form never offers it.
public struct MVCalendarSettings: Codable, Sendable, Equatable {
    public let defaultEventDurationMinutes: Int
    /// `nil` until a person picks one.
    public let defaultCalendarId: UUID?
    /// Minutes before the start a new event reminds at, on a calendar with no setting of its own;
    /// `nil` is no default reminder.
    public let defaultReminderMinutes: Int?

    enum CodingKeys: String, CodingKey {
        case defaultEventDurationMinutes = "default_event_duration_minutes"
        case defaultCalendarId = "default_calendar_id"
        case defaultReminderMinutes = "default_reminder_minutes"
    }

    public init(defaultEventDurationMinutes: Int, defaultCalendarId: UUID?, defaultReminderMinutes: Int?) {
        self.defaultEventDurationMinutes = defaultEventDurationMinutes
        self.defaultCalendarId = defaultCalendarId
        self.defaultReminderMinutes = defaultReminderMinutes
    }
}

/// The body of `PUT /api/settings/calendar`: the server merges the keys it is given. `nil` leaves
/// a setting, `.some(nil)` writes `null` (no default calendar, no default reminder).
public struct MVCalendarSettingsUpdate: Encodable, Sendable, Equatable {
    public let defaultEventDurationMinutes: Int?
    public let defaultCalendarId: UUID??
    public let defaultReminderMinutes: Int??

    enum CodingKeys: String, CodingKey {
        case data
    }

    enum DataKeys: String, CodingKey {
        case defaultEventDurationMinutes = "default_event_duration_minutes"
        case defaultCalendarId = "default_calendar_id"
        case defaultReminderMinutes = "default_reminder_minutes"
    }

    public init(
        defaultEventDurationMinutes: Int? = nil, defaultCalendarId: UUID?? = nil,
        defaultReminderMinutes: Int?? = nil
    ) {
        self.defaultEventDurationMinutes = defaultEventDurationMinutes
        self.defaultCalendarId = defaultCalendarId
        self.defaultReminderMinutes = defaultReminderMinutes
    }

    public func encode(to encoder: Encoder) throws {
        var outer = encoder.container(keyedBy: CodingKeys.self)
        var container = outer.nestedContainer(keyedBy: DataKeys.self, forKey: .data)
        try container.encodeIfPresent(defaultEventDurationMinutes, forKey: .defaultEventDurationMinutes)
        try container.encodeClearable(defaultCalendarId, forKey: .defaultCalendarId)
        try container.encodeClearable(defaultReminderMinutes, forKey: .defaultReminderMinutes)
    }
}
