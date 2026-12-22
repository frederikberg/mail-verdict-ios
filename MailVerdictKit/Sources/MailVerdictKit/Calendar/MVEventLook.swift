import Foundation

/// How one event is drawn wherever it appears (a List row, a grid block, a strip dot, the event's
/// page), worked out once from the instance so no two places disagree: the port of the web's
/// `deriveEventLook` (`ui/src/components/calendar/layout.ts`), plus the phone's Free mark.
public struct MVEventLook: Equatable, Sendable {
    /// The bar or block: solid (yours, or accepted), outlined (not answered yet), striped
    /// (Tentative), declined (struck through and faded).
    public enum Presence: Equatable, Sendable {
        case solid
        case hollow
        case hatched
        case declined
    }

    public let presence: Presence
    public let cancelled: Bool
    /// The server has not confirmed the last write yet.
    public let pending: Bool
    /// The calendar server kept a different version than the one last written.
    public let failed: Bool
    public let recurring: Bool
    public let isException: Bool
    /// The person answered, and the answer's mail could not be sent.
    public let replyNotSent: Bool
    public let readOnly: Bool
    /// Marked Free: drawn thin and in regular weight, and never counted as taking time.
    public let free: Bool

    public init(_ event: EventInstance) {
        // As on the web: an event with no organizer is the person's own; an invitation the person
        // has not answered is outlined only when someone else organizes it.
        let isOrganizer = event.organizer == nil
        switch event.partstat {
        case .declined: presence = .declined
        case .tentative: presence = .hatched
        case .needsAction where !isOrganizer: presence = .hollow
        default: presence = .solid
        }
        cancelled = event.status == .cancelled
        pending = event.pending
        failed = event.syncError != nil
        recurring = event.isRecurring
        isException = event.isException
        replyNotSent =
            event.partstat != nil && event.partstat != .needsAction && event.ownReply?.outboxStatus == "dead"
        readOnly = event.readOnly
        free = event.transparency == .transparent
    }

    /// Struck through and faded: cancelled, or declined.
    public var isStruck: Bool { cancelled || presence == .declined }

    /// The person still owes an answer.
    public var waitsForAnswer: Bool { presence == .hollow && !cancelled }
}

/// Which events the calendar draws at all. Only calendars that are shown, enabled and hold events
/// contribute. Of those, a cancelled occurrence the person organizes (or of an event without an
/// organizer) is left out, since it is what "delete this event" leaves behind and reads as a bug;
/// one cancelled by someone else stays, struck through. A declined event is hidden unless the
/// person asked to see declined events, or declined it while the calendar is open (`keptObjectIds`).
public struct MVCalendarDrawRules: Sendable {
    /// The calendars whose events are drawn.
    public let drawnCalendarIds: Set<UUID>
    /// The address each calendar answers invitations as, lower-cased, when it has one.
    public let addressByCalendar: [UUID: String]
    public let showsDeclined: Bool
    /// Objects (lower-cased ids) declined while the calendar is open, still drawn.
    public let keptObjectIds: Set<String>

    public init(
        drawnCalendarIds: Set<UUID>, addressByCalendar: [UUID: String], showsDeclined: Bool,
        keptObjectIds: Set<String> = []
    ) {
        self.drawnCalendarIds = drawnCalendarIds
        self.addressByCalendar = addressByCalendar
        self.showsDeclined = showsDeclined
        self.keptObjectIds = keptObjectIds
    }

    /// From the calendars and the address-to-calendar links as the server lists them.
    public init(calendars: [MVCalendar], links: CalendarLinksOut?, showsDeclined: Bool, kept: Set<String> = []) {
        let addressByIdentity = Dictionary(
            (links?.rows ?? []).map { ($0.identityId, $0.identityAddress.lowercased()) },
            uniquingKeysWith: { first, _ in first })
        var addresses: [UUID: String] = [:]
        for calendar in calendars {
            if let identity = calendar.identityId, let address = addressByIdentity[identity] {
                addresses[calendar.id] = address
            }
        }
        for row in links?.rows ?? [] {
            for id in row.calendarIds where addresses[id] == nil { addresses[id] = row.identityAddress.lowercased() }
        }
        self.init(
            drawnCalendarIds: Set(calendars.filter { $0.isVisible && $0.isEnabled && $0.holdsEvents }.map(\.id)),
            addressByCalendar: addresses, showsDeclined: showsDeclined, keptObjectIds: kept)
    }

    public func draws(_ event: EventInstance) -> Bool {
        guard drawnCalendarIds.contains(event.calendarId) else { return false }
        if event.status == .cancelled, organizedBySelf(event) { return false }
        if event.partstat == .declined, !showsDeclined, !keptObjectIds.contains(MVEventKey(event).objectId) {
            return false
        }
        return true
    }

    /// No organizer at all, or the organizer is the address the event's calendar answers as.
    public func organizedBySelf(_ event: EventInstance) -> Bool {
        guard let organizer = event.organizer else { return true }
        guard let address = addressByCalendar[event.calendarId] else { return false }
        return organizer.email.lowercased() == address
    }
}
