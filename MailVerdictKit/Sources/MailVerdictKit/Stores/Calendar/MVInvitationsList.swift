import Foundation

/// One line of an invitation row: a sentence, some of its words in bold.
public struct MVInvitationLine: Equatable, Sendable {
    public let text: String
    public let bold: [String]

    public init(_ text: String, bold: [String] = []) {
        self.text = text
        self.bold = bold
    }
}

/// One item of the invitations list as it is drawn: its calendar's colour, the title, when it is,
/// who it is from, what it overlaps, and the buttons that decide it in place.
public struct MVInvitationRow: Equatable, Sendable, Identifiable {
    public enum Button: Equatable, Sendable {
        case accept, tentative, decline
        case acceptChange, confirmCancellation
        case addToCalendar
        case openMail(UUID)
        case notNow
        /// A row set aside, back among the counted ones.
        case bringBack

        public var title: String {
            switch self {
            case .accept: return "Accept"
            case .tentative: return "Tentative"
            case .decline: return "Decline"
            // What it does to the person's own calendar, apart from Accept: it tells nobody.
            case .acceptChange: return "Update my calendar"
            case .confirmCancellation: return "Mark as cancelled"
            case .addToCalendar: return "Add to calendar…"
            case .openMail: return "Open mail"
            case .notNow: return "Not now"
            case .bringBack: return "Bring back"
            }
        }

        /// Whether it needs the server now; offline such a button waits, and the list's line says why.
        public var needsConnection: Bool {
            if case .openMail = self { return false }
            return true
        }
    }

    /// What a tap on the row opens.
    public enum Opens: Equatable, Sendable {
        case event(MVEventKey)
        case mail(UUID)
        case nothing
    }

    public let item: InvitationItem
    public let title: String
    /// The event's calendar's colour; `nil` for an invitation in no calendar.
    public let colorHex: String?
    public let lines: [MVInvitationLine]
    /// "Overlaps Dentist, 15:00 – 15:45 in Personal.", the overlapped events' names in bold.
    public let overlap: MVInvitationLine?
    /// The server's reason an invitation could not be filed.
    public let failure: String?
    /// "in 1 h 28 min", "Now · 28 min left": an event today, as the event's page and search say it.
    public let pill: MVEventPage.Pill?
    public let buttons: [Button]
    /// "Not now" or "Bring back", beside the title.
    public let aside: Button?
    public let opens: Opens

    public var id: String { item.item }
}

/// The list in its sections, in the order drawn: waiting for an answer, changed by the organizer,
/// not in a calendar; then the two folded rows, set aside and from mail marked as spam.
public struct MVInvitationSections: Equatable, Sendable {
    public var waiting: [MVInvitationRow] = []
    public var changed: [MVInvitationRow] = []
    public var unfiled: [MVInvitationRow] = []
    public var setAside: [MVInvitationRow] = []
    public var spam: [MVInvitationRow] = []

    /// The rows the count counts: the three open sections.
    public var count: Int { waiting.count + changed.count + unfiled.count }

    public var isEmpty: Bool { count == 0 && setAside.isEmpty && spam.isEmpty }
}

public enum MVInvitationsList {
    /// - Parameter places: Each event's place by its object id, from the calendar's copy on the
    ///   phone (`places(in:)`): the list's items do not carry one.
    public static func sections(
        _ items: [InvitationItem], calendars: [MVCalendar], places: [UUID: String], now: Date, clock: MVCalendarClock
    ) -> MVInvitationSections {
        var sections = MVInvitationSections()
        for item in items {
            let row = row(
                item, calendars: calendars, place: item.objectId.flatMap { places[$0] }, now: now, clock: clock)
            if item.fromSpam {
                sections.spam.append(row)
            } else if item.setAside {
                sections.setAside.append(row)
            } else {
                switch item.kind {
                case .needsAnswer: sections.waiting.append(row)
                case .pendingReview: sections.changed.append(row)
                case .unfiled: sections.unfiled.append(row)
                }
            }
        }
        return sections
    }

    /// Each event's place by its object id, its first line, from the instances the phone holds.
    public static func places(in events: some Collection<EventInstance>) -> [UUID: String] {
        var places: [UUID: String] = [:]
        for event in events where places[event.objectId] == nil {
            guard let place = event.location?.trimmingCharacters(in: .whitespacesAndNewlines), !place.isEmpty else {
                continue
            }
            places[event.objectId] = place.split(whereSeparator: \.isNewline).first.map(String.init) ?? place
        }
        return places
    }

    /// " · " that never starts a line: the dot stays at the end of the line it follows.
    static let separator = "\u{00A0}· "

    /// "Waiting for your answer · 2".
    public static func header(_ title: String, count: Int) -> String { "\(title) · \(count)" }

    /// The words of the line above the List and of the empty list, from the same count.
    public static func emptyText(setAside: Int) -> (title: String, detail: String?) {
        guard setAside > 0 else { return ("No open invitations", "Invitations to answer show up here.") }
        return (
            "No open invitations",
            setAside == 1 ? "1 is set aside, below." : "\(setAside) are set aside, below."
        )
    }

    static func row(
        _ item: InvitationItem, calendars: [MVCalendar], place: String? = nil, now: Date, clock: MVCalendarClock
    ) -> MVInvitationRow {
        let calendar = item.calendarId.flatMap { id in calendars.first { $0.id == id } }
        let title = MVCalendarListBuilder.title(item.summary)
        let when = MVEventPage.when(start: item.start, end: item.end, allDay: item.allDay, now: now, clock: clock)
        let from = sender(item)
        var lines: [MVInvitationLine] = []
        var buttons: [MVInvitationRow.Button] = []
        var opens = MVInvitationRow.Opens.nothing
        var failure: String?
        switch item.kind {
        case .needsAnswer:
            lines.append(MVInvitationLine(when))
            let repeats = RecurrenceSentence.describe(rrule: item.rrule, start: item.start, timeZone: clock.timeZone)
            let second = [repeats, place].compactMap { $0 }.joined(separator: separator)
            if !second.isEmpty { lines.append(MVInvitationLine(second)) }
            if let from { lines.append(MVInvitationLine("from \(from)")) }
            buttons = [.accept, .tentative, .decline]
            if let key = item.eventKey { opens = .event(key) }
        case .pendingReview:
            if item.method == "CANCEL" {
                let cancelled = "Cancelled: \(when)."
                lines.append(MVInvitationLine(cancelled, bold: ["Cancelled:"]))
                lines.append(MVInvitationLine(sentences(organizerLine(item), "Your calendar still shows it.")))
                buttons = [.confirmCancellation]
            } else {
                let was = item.oldStart.map { start in
                    "Was \(MVEventPage.when(start: start, end: item.oldEnd ?? start, allDay: item.allDay, now: now, clock: clock))."
                }
                let new = "Now \(when)."
                lines.append(MVInvitationLine([was, new].compactMap { $0 }.joined(separator: " "), bold: [new]))
                lines.append(
                    MVInvitationLine(sentences(organizerLine(item), "Your calendar still shows the old time.")))
                buttons = [.acceptChange]
            }
            if let messageId = item.messageId { buttons.append(.openMail(messageId)) }
            if let key = item.eventKey { opens = .event(key) } else if let id = item.messageId { opens = .mail(id) }
        case .unfiled:
            lines.append(MVInvitationLine(when))
            if let from { lines.append(MVInvitationLine("from \(from)")) }
            if let forwarded = forwardedBy(item) { lines.append(MVInvitationLine("Forwarded by \(forwarded)")) }
            if item.status == "failed" {
                failure = item.error.map { "Could not be filed: \($0)" } ?? "Could not be filed."
            }
            buttons = [.addToCalendar]
            if let messageId = item.messageId {
                buttons.append(.openMail(messageId))
                opens = .mail(messageId)
            }
        }
        var overlap: MVInvitationLine?
        if let sentence = MVOverlapSentence.text(item.overlaps, calendars: calendars, now: now, clock: clock) {
            overlap = MVInvitationLine(sentence, bold: item.overlaps.map { MVCalendarListBuilder.title($0.summary) })
        }
        // Spam is never counted, so there is nothing to set it aside from.
        let aside: MVInvitationRow.Button? = item.fromSpam ? nil : item.setAside ? .bringBack : .notNow
        // Only what decides the order of work: running now, or later today.
        let pill = MVEventPage.pill(start: item.start, end: item.end, allDay: item.allDay, now: now, clock: clock)
            .flatMap { $0.tone == .plain ? nil : $0 }
        return MVInvitationRow(
            item: item, title: title, colorHex: calendar.map(CalendarColor.resolve), lines: lines, overlap: overlap,
            failure: failure, pill: pill, buttons: buttons, aside: aside, opens: opens)
    }

    private static func sentences(_ parts: String...) -> String {
        parts.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The organizer's name, else the name or address the mail came from.
    private static func sender(_ item: InvitationItem) -> String? {
        if let organizer = item.organizer { return MVReplyConfirmationModel.name(organizer) }
        return item.fromAddr.map(participantShown)
    }

    /// The mail's sender, by name, where it is not the organizer the invitation names. The
    /// addresses are compared bare: the sender comes as a header (`"Dana" <dana@…>`).
    private static func forwardedBy(_ item: InvitationItem) -> String? {
        guard let from = item.fromAddr, let organizer = item.organizer, !sameAddress(from, organizer.email)
        else { return nil }
        return participantShown(from)
    }

    /// "Sent by ada@example.org, the organizer." A change sent by someone else than the organizer
    /// it names says both, so a forged one is seen before it is applied.
    private static func organizerLine(_ item: InvitationItem) -> String {
        guard let from = item.fromAddr else {
            return item.organizer.map { "Sent by \(MVReplyConfirmationModel.name($0)), the organizer." } ?? ""
        }
        guard let organizer = item.organizer, !sameAddress(from, organizer.email) else {
            return
                "Sent by \(item.organizer.map(MVReplyConfirmationModel.name) ?? participantShown(from)), the organizer."
        }
        // Bare addresses on both sides: a display name is what a forged sender would copy.
        return "Sent by \(extractEmail(from)); the organizer it names is \(organizer.email)."
    }
}
