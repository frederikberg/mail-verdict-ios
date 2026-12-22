import Foundation

/// Where a person, an event or a calendar server named on a mail screen, in the composer or in an
/// assistant chat leads: their page, pushed on top of where the tap was. Every answer is `nil`
/// while the calendar and contacts areas are not reachable, and the screen then shows exactly
/// what it showed before those areas existed: no menu line, no chip target.
public struct MVConnections: Equatable, Sendable {
    public let areasAreReachable: Bool

    public init(areasAreReachable: Bool) {
        self.areasAreReachable = areasAreReachable
    }

    @MainActor
    public init(shell: MVShell) {
        self.init(areasAreReachable: shell.areasAreReachable)
    }

    /// A person's page link as a menu line names it: "Show Lena Hofmann" for an address written
    /// with a name, "Show lena@example.com" without one.
    public struct PersonLink: Equatable, Sendable, Identifiable {
        public let title: String
        public let ref: MVPersonRef
        public var route: Route { .person(ref) }
        public var id: MVPersonRef { ref }
    }

    /// The page of the person behind an address as a header or a chip writes it
    /// ("Lena Hofmann <lena@example.com>", or the bare address). The page finds the contact
    /// carrying the address, or shows the address as someone who is not one.
    public func person(written: String) -> PersonLink? {
        guard areasAreReachable else { return nil }
        let email = extractEmail(written).trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidEmail(email) else { return nil }
        let name = Self.displayName(written, email: email)
        return PersonLink(title: "Show \(name ?? email)", ref: .address(email: email, name: name))
    }

    public func person(contactId: UUID) -> Route? {
        areasAreReachable ? .person(.contact(contactId)) : nil
    }

    public func event(objectId: UUID, recurrenceId: String?) -> Route? {
        guard areasAreReachable else { return nil }
        return .calendarEvent(MVEventKey(objectId: objectId.uuidString.lowercased(), recurrenceId: recurrenceId))
    }

    /// An assistant chip's page: an event's, a contact's, or the calendar servers for a calendar
    /// server's chip. `nil` for every other chip, and for these while the areas are not reachable,
    /// where the chat keeps its own sheets.
    public func route(for chip: AssistantChip) -> Route? {
        guard areasAreReachable, !chip.missing else { return nil }
        switch AssistantChipTarget(chip) {
        case .event(let objectId, let recurrenceId): return event(objectId: objectId, recurrenceId: recurrenceId)
        case .contact(let contactId): return person(contactId: contactId)
        default: return chip.kind == .account && chip.dav ? .calendarServers : nil
        }
    }

    /// The name a header gives an address, `nil` when it gives none or only repeats the address.
    static func displayName(_ written: String, email: String) -> String? {
        guard written.contains("<") else { return nil }
        let name = extractSenderName(written).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.lowercased() != email.lowercased() else { return nil }
        return name
    }
}

/// A new event asked for from outside the calendar: from a mail ("New Event from This Mail"), with
/// a person ("New event with Lena"), or empty (the New Event shortcut). What the quick sheet opens
/// with; the sheet itself decides how the person and the title read.
public struct MVNewEventRequest: Equatable, Sendable {
    public let title: String?
    /// The person the event is with; the sheet names them and invites them only when asked.
    public let personName: String?
    public let personEmail: String?
    /// The mail the event comes from, remembered as its source.
    public let sourceMessageId: UUID?

    public init(
        title: String? = nil, personName: String? = nil, personEmail: String? = nil, sourceMessageId: UUID? = nil
    ) {
        self.title = title
        self.personName = personName
        self.personEmail = personEmail
        self.sourceMessageId = sourceMessageId
    }

    /// From a mail: the subject without its reply and forward marks as the title. Nothing is read
    /// from the mail's text; that is the assistant's Add to Calendar.
    public static func from(subject: String?, messageId: UUID) -> MVNewEventRequest {
        MVNewEventRequest(title: strippingReplyMarks(subject ?? ""), sourceMessageId: messageId)
    }

    /// "Re: Fwd: AW: Climbing on Saturday?" is "Climbing on Saturday?"; `nil` when nothing is left.
    static func strippingReplyMarks(_ subject: String) -> String? {
        var rest = Substring(subject.trimmingCharacters(in: .whitespacesAndNewlines))
        while let colon = rest.firstIndex(of: ":"),
            replyMarks.contains(rest[..<colon].trimmingCharacters(in: .whitespaces).lowercased())
        {
            rest = rest[rest.index(after: colon)...].drop { $0.isWhitespace }
        }
        return rest.isEmpty ? nil : String(rest)
    }

    private static let replyMarks: Set<String> = ["re", "fw", "fwd", "aw", "wg", "sv", "vs", "tr", "antw"]
}
