import Foundation

/// Why this phone will not show an event's reminders, as the phone's own check answers it. The
/// check itself (notification permission, the per-phone switch, push) belongs to the phone's
/// reminder delivery; the page only says what it is told.
public enum MVReminderObstacle: Equatable, Sendable {
    /// Notifications are denied for the app in the system settings.
    case notificationsOff
    /// The person switched reminders off on this phone.
    case offOnThisPhone
    /// No working push: only what the phone already knows reminds.
    case noPush
}

/// What the event's page shows: worked out once from the event, its calendar and the moment, so
/// the screen only draws it. Everything a person cannot do here is left out rather than drawn
/// and inert.
public struct MVEventPage: Equatable, Sendable {

    /// A line about the event's state, at the top. `kind` fixes the order lines appear in.
    public struct StatusLine: Equatable, Sendable {
        public enum Kind: Int, Comparable, Sendable {
            case offline
            case cancelled
            /// The organizer changed or cancelled it by mail, and that waits to be applied.
            case heldByMail
            case onThisPhoneOnly
            case couldNotBeSaved
            case changeNotKept
            case answerNotSent
            /// An invitation in a calendar no address is linked to: nothing here can answer it.
            case cannotAnswer
            case overlap
            case declined
            case exception
            case readOnly

            public static func < (lhs: Kind, rhs: Kind) -> Bool { lhs.rawValue < rhs.rawValue }
        }

        public enum Tone: Equatable, Sendable {
            case plain
            case warning
            case failure
        }

        public enum Action: Equatable, Sendable {
            /// Let a refused event made on this phone go.
            case discardQueued(uid: String)
            /// Open a refused event made on this phone in the form, as it was entered, to put it
            /// in another calendar.
            case editQueued(uid: String)
            case showDeclined
            case hideDeclined
            /// The reply to the organizer once more, through its confirmation.
            case sendAgain
            /// The invitations list, where a change or cancellation by mail is applied.
            case openInvitations
        }

        public let kind: Kind
        public let symbol: String
        public let lead: String
        public let text: String?
        public let tone: Tone
        public let action: Action?
        public let actionTitle: String?
        /// A second action after the first, as its own link: "Edit · Discard".
        public var secondAction: Action? = nil
        public var secondActionTitle: String? = nil
        /// The words of `lead` set in bold, where the lead is a sentence rather than a heading: the
        /// names of the events an invitation overlaps.
        public var emphasized: [String] = []
        /// The one card that speaks for the person's answer: the line under the bar then says
        /// nothing more about the reply.
        public var isAnswerCard = false

        init(
            _ kind: Kind, symbol: String, lead: String, text: String? = nil, tone: Tone = .plain,
            action: Action? = nil, actionTitle: String? = nil
        ) {
            self.kind = kind
            self.symbol = symbol
            self.lead = lead
            self.text = text
            self.tone = tone
            self.action = action
            self.actionTitle = actionTitle
        }
    }

    public struct CalendarChip: Equatable, Sendable {
        public let name: String
        public let colorHex: String
        public let readOnly: Bool
    }

    public struct Pill: Equatable, Sendable {
        public enum Tone: Equatable, Sendable {
            /// Running now: red.
            case now
            /// Later today: blue.
            case soon
            /// Plain information: how far off, or how long ago it ended.
            case plain
        }

        public let text: String
        public let tone: Tone
    }

    /// A button that hands the event to something else: a meeting, the maps app, the composer, the
    /// mail it came from, its own link.
    public enum Action: Equatable, Sendable {
        case join(url: String, label: String)
        case directions(mapsURL: String)
        case mailGuests(addresses: [String], subject: String)
        case sourceMail(messageId: UUID, label: String)
        case openLink(url: String, label: String)

        public var title: String {
            switch self {
            case .join(_, let label): return label
            case .directions: return "Directions"
            case .mailGuests: return "Mail guests"
            case .sourceMail(_, let label): return label
            case .openLink(_, let label): return label
            }
        }

        public var symbol: String {
            switch self {
            case .join: return "video"
            case .directions: return "location"
            case .mailGuests, .sourceMail: return "envelope"
            case .openLink: return "link"
            }
        }
    }

    public struct Place: Equatable, Sendable {
        public let title: String
        public let detail: String?
        /// The place looked up in the maps app.
        public let mapsURL: String
        /// A route to it, offered only for something that reads as somewhere to go: a second line, a
        /// house number such as "12" or "2a", or a part after a comma that names no room ("Haus
        /// Overbach, Jülich"). A room alone ("Room Oslo", "Room Kopenhagen, 3rd floor") has
        /// nowhere to route to, so its row opens nothing either.
        public var directionsURL: String? = nil
    }

    /// The reminders, one line each, and what keeps them from showing on this phone.
    public struct Reminders: Equatable, Sendable {
        public let lines: [String]
        /// Under the lines: "You choose one when you answer", "from the invitation".
        public let note: String?
        public let obstacle: ObstacleLine?
        /// "Change", or "Add" while there is none: the one button for the group, on an event the
        /// person may write. `nil` where nothing can be changed.
        public var changeTitle: String? = nil
        /// A series' reminders are changed for the whole series, and the list says so.
        public var changesWholeSeries = false
    }

    public struct ObstacleLine: Equatable, Sendable {
        /// What "Turn on" at the end of the line does.
        public enum TurnOn: Equatable, Sendable {
            /// Opens the system's settings for the app.
            case systemSettings
            /// Turns this phone's Event reminders on.
            case thisPhone
            /// Turns "Reminders from this calendar" on, for the person on every device.
            case calendar(UUID)
            /// Opens this phone's notification settings, which say why the server cannot reach it.
            case pushSettings

            /// The words of the link at the line's end.
            public var title: String { self == .pushSettings ? "Details" : "Turn on" }
        }

        public let lead: String
        public let text: String?
        /// Amber when something is wrong, grey for a choice the person made.
        public let isWarning: Bool
        public let turnOn: TurnOn?

        public init(lead: String, text: String?, isWarning: Bool, turnOn: TurnOn?) {
            self.lead = lead
            self.text = text
            self.isWarning = isWarning
            self.turnOn = turnOn
        }

        public var opensSystemSettings: Bool { turnOn == .systemSettings }
    }

    public struct Person: Equatable, Sendable {
        public enum Answer: Equatable, Sendable {
            case accepted
            case tentative
            case declined
            case none

            public var title: String {
                switch self {
                case .accepted: return "Accepted"
                case .tentative: return "Tentative"
                case .declined: return "Declined"
                case .none: return "No answer"
                }
            }

            public init(_ partstat: MVPartstat) {
                switch partstat {
                case .accepted: self = .accepted
                case .tentative: self = .tentative
                case .declined: self = .declined
                case .needsAction: self = .none
                }
            }
        }

        public let name: String
        public let subtitle: String?
        public let email: String
        /// What the avatar's initials come from: the address where the row says "You" for a name.
        public var avatarName: String { name == "You" && isSelf ? email : name }
        /// `nil` for an organizer the guest list does not name.
        public let answer: Answer?
        /// The person reading the page.
        public var isSelf = false
        /// Beside the person's own answer: what became of their reply ("not sent", "sending").
        public var replyNote: String? = nil
        /// The note waits for the person: amber.
        public var replyNoteWarns = false

        /// The person's page.
        public var route: Route { .person(.address(email: email, name: name == email ? nil : name)) }
    }

    public struct MenuEntry: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            case duplicate
            case showInCalendar
            case shareAsText
            case delete
            case moveToCalendar
            case showAsFree
            case showAsBusy
            case removeFromCalendar
        }

        public let kind: Kind
        public let title: String
        public let symbol: String
        public let isDestructive: Bool
        /// Entries whose action is not on the phone yet are listed, disabled.
        public let isEnabled: Bool
    }

    public struct AnswerBar: Equatable, Sendable {
        /// The address the answer goes out as.
        public let address: String
        /// Who the answer tells: the organizer's name, else their address.
        public var organizer: String? = nil
        /// The answer given so far; `nil` while none is.
        public let current: RespondRequest.Reply?

        /// "Answer Mira Klein as sam@example.com": whom a tap tells, and as whom. Once an answer is
        /// on record, "Change your answer to Mira Klein". Which events an answer covers is chosen
        /// in the reply confirmation only (its "Applies to", starting at
        /// `answersWholeSeriesFirst`), so the bar holds no second switch for it.
        public var header: String {
            guard current == nil else {
                return organizer.map { "Change your answer to \($0)" } ?? "Change your answer as \(address)"
            }
            return organizer.map { "Answer \($0) as \(address)" } ?? "Answer as \(address)"
        }
    }

    public let statusLines: [StatusLine]
    public let calendar: CalendarChip?
    public let title: String
    public let isStruck: Bool
    /// "Today · 15:30 – 16:30", "Thu 24 – Sat 26 Dec".
    public let when: String
    public let pill: Pill?
    /// "15:00 – 15:30 in Lisbon": the event's own zone, when its clock reads differently.
    public let otherZone: String?
    public let repeatSentence: String?
    public let actions: [Action]
    public let place: Place?
    public let reminders: Reminders?
    /// The organizer of an invitation, under "Invited by".
    public let invitedBy: Person?
    /// The organizer of the person's own meeting, under "Organized by", apart from the guests the
    /// count heads.
    public var organizedBy: Person? = nil
    /// "4 guests · 2 accepted, 1 tentative, 1 no answer".
    public let guestsLine: String?
    public var guests: [Person]
    public let notes: [MVEventNotes.Part]
    public let showsAsFree: Bool
    public let menu: [MenuEntry]
    public let answerBar: AnswerBar?
    /// The event as text, for sharing.
    public let shareText: String
    /// The day the event starts on where the person is: what "Show in calendar" opens.
    public let firstDay: MVCalendarDay
    /// Edit in the top bar: an event the person owns or organizes, in a calendar they can write.
    public let canEdit: Bool
    /// Join is the filled button while the meeting is ahead or running, a plain one once it is over.
    public var joinIsProminent = true
    /// This event or the whole series, before the person picks: the series an invitation came
    /// for, this one when the page shows an occurrence that differs from it.
    public var answersWholeSeriesFirst = true

    /// The line under the answer bar: nothing once a status card says what became of the reply,
    /// except while an answer is on its way.
    public func barStatus(_ status: MVAnswerStatus?) -> MVAnswerStatus? {
        guard statusLines.contains(where: \.isAnswerCard) else { return status }
        return status?.rowNote == "sending" ? status : nil
    }
}

extension MVEventPage {
    /// The page with the person's own row saying what became of their reply, as the line under
    /// the answer bar does: "Accepted · not sent" rather than a bare "Accepted" while the
    /// organizer has not been told.
    public func withReply(_ status: MVAnswerStatus?) -> MVEventPage {
        guard let note = status?.rowNote else { return self }
        var page = self
        page.guests = guests.map { guest in
            guard guest.isSelf, guest.answer != nil, guest.answer != Person.Answer.none else { return guest }
            var marked = guest
            marked.replyNote = note
            marked.replyNoteWarns = status?.tone == .waits
            return marked
        }
        return page
    }
}

/// What the page is about: an event the server has, or one made on this phone still waiting.
public enum MVEventPageSubject: Equatable, Sendable {
    case event(EventInstance)
    case queued(MVQueuedEvent)
}

/// Everything a page is built from.
public struct MVEventPageInput: Sendable {
    public var subject: MVEventPageSubject
    public var calendar: MVCalendar?
    /// The address the event's calendar answers invitations as, lower-cased.
    public var ownAddress: String?
    public var now: Date
    public var clock: MVCalendarClock
    public var showsDeclined: Bool
    /// When the copy shown was saved, set while the server cannot be reached.
    public var offlineCopySavedAt: Date?
    public var reminderObstacle: MVReminderObstacle?
    /// Every calendar, to name the one an overlapping event sits in.
    public var calendars: [MVCalendar]
    /// When the copy shown was saved, set while a read of the event failed for another reason than
    /// the server being unreachable.
    public var refreshFailedOverCopyAt: Date?

    public init(
        subject: MVEventPageSubject, calendar: MVCalendar?, ownAddress: String?, now: Date, clock: MVCalendarClock,
        showsDeclined: Bool = false, offlineCopySavedAt: Date? = nil, reminderObstacle: MVReminderObstacle? = nil,
        calendars: [MVCalendar] = [], refreshFailedOverCopyAt: Date? = nil
    ) {
        self.subject = subject
        self.calendar = calendar
        self.ownAddress = ownAddress
        self.now = now
        self.clock = clock
        self.showsDeclined = showsDeclined
        self.offlineCopySavedAt = offlineCopySavedAt
        self.reminderObstacle = reminderObstacle
        self.calendars = calendars
        self.refreshFailedOverCopyAt = refreshFailedOverCopyAt
    }
}

extension MVEventPage {
    public static func build(_ input: MVEventPageInput) -> MVEventPage {
        switch input.subject {
        case .event(let event): return build(event, input: input)
        case .queued(let queued): return build(queued, input: input)
        }
    }

    /// "You declined." with where declined events are drawn, and the way to change that. A cross
    /// in a circle: a bare cross at a card's edge reads as its close button.
    /// "Mira Klein changed this by mail." What the page shows is the event as it was; the change
    /// waits in the invitations list.
    private static func heldLine(_ held: MVHeldChange?, organizer: EventOrganizer?) -> StatusLine? {
        let who = organizer.map { name($0.cn, $0.email) } ?? "The organizer"
        let lead: String
        let text: String
        if held == .change {
            lead = "\(who) changed this by mail."
            text = "The change is not applied yet; this is the event as it was."
        } else if held == .cancellation {
            lead = "\(who) cancelled this by mail."
            text = "The cancellation is not applied yet, and the event does not remind."
        } else {
            return nil
        }
        return StatusLine(
            .heldByMail, symbol: "envelope.badge", lead: lead, text: text, tone: .warning, action: .openInvitations,
            actionTitle: "Invitations")
    }

    private static func declinedLine(showsDeclined: Bool) -> StatusLine {
        StatusLine(
            .declined, symbol: "xmark.circle", lead: "You declined.",
            text: showsDeclined
                ? "Declined events are shown in the calendar." : "Declined events are hidden in the calendar.",
            action: showsDeclined ? .hideDeclined : .showDeclined,
            actionTitle: showsDeclined ? "Hide declined events" : "Show declined events")
    }

    /// "You declined, but Ben Fischer has not been told." — the person's answer in one card when
    /// both are true of it: the reply was not sent, and the server did not keep a later change.
    /// The lead already says the reply did not go, so the card adds only what to do offline and
    /// what was not kept. `nil` when fewer than both apply or there is no answer bar: each then has
    /// its own line. That a declined event is hidden is information, not something that waits,
    /// and always has its own grey line.
    static func answerCard(_ event: EventInstance, look: MVEventLook, hasBar: Bool, input: MVEventPageInput)
        -> StatusLine?
    {
        guard hasBar, let partstat = event.partstat, partstat != .needsAction else { return nil }
        guard look.replyNotSent, event.syncError != nil else { return nil }
        let offline = input.offlineCopySavedAt != nil
        let answered: String
        switch partstat {
        case .declined: answered = "You declined"
        case .accepted: answered = "You accepted"
        default: answered = "You answered Tentative"
        }
        let organizer = event.organizer.map(MVReplyConfirmationModel.name) ?? "the organizer"
        var sentences: [String] = []
        if offline { sentences.append("Send it again once you are online.") }
        sentences.append("A change you made after answering was not kept; this page shows the server's version.")
        var card = StatusLine(
            .answerNotSent, symbol: "exclamationmark.triangle",
            lead: "\(answered), but \(organizer) has not been told.",
            text: sentences.joined(separator: "\n"), tone: .warning, action: offline ? nil : .sendAgain,
            actionTitle: offline ? nil : "Send again")
        card.isAnswerCard = true
        return card
    }

    // MARK: - An event the server has

    private static func build(_ event: EventInstance, input: MVEventPageInput) -> MVEventPage {
        let look = MVEventLook(event)
        let clock = input.clock
        let writable = !event.readOnly && input.calendar?.readOnly != true
        let address = input.ownAddress
        let organizedBySelf: Bool = {
            guard let organizer = event.organizer else { return true }
            return address != nil && organizer.email.lowercased() == address
        }()
        let title = MVCalendarListBuilder.title(event.summary)
        let firstDay = firstDay(start: event.dtstart, allDay: event.allDay, timeZone: clock.timeZone)

        var lines: [StatusLine] = []
        if let saved = input.offlineCopySavedAt { lines.append(offlineLine(saved, input: input)) }
        if let saved = input.refreshFailedOverCopyAt { lines.append(refreshFailedLine(saved, input: input)) }
        if look.cancelled {
            let by = event.organizer.map { "Cancelled by \(name($0.cn, $0.email))." } ?? "Cancelled."
            let rest =
                writable
                ? "It stays in your calendar, crossed out, until you remove it."
                : "It stays in this read-only calendar, crossed out."
            lines.append(StatusLine(.cancelled, symbol: "nosign", lead: by, text: rest, tone: .failure))
        }
        if !look.cancelled, let held = heldLine(event.heldChange, organizer: event.organizer) { lines.append(held) }
        let bar = answerBar(event, organizedBySelf: organizedBySelf, writable: writable, address: address)
        // "Not told" and "not kept" about one answer are said as one card; alone, each keeps its
        // own place.
        let answerCard = Self.answerCard(event, look: look, hasBar: bar != nil, input: input)
        if let answerCard { lines.append(answerCard) }
        if event.syncError != nil, answerCard == nil {
            lines.append(
                StatusLine(
                    .changeNotKept, symbol: "exclamationmark.triangle", lead: "Your last change was not kept.",
                    text:
                        "The calendar server kept another version, shown here; the change itself is not kept anywhere.",
                    tone: .failure))
        }
        // Under an answer bar, the line beneath it says that the reply was not sent, with Send again.
        if look.replyNotSent, bar == nil, let answer = event.partstat.flatMap(answerWord) {
            lines.append(
                StatusLine(
                    .answerNotSent, symbol: "exclamationmark.triangle",
                    lead: "Your answer was not sent to the organizer.", text: "It is recorded here as \(answer).",
                    tone: .warning))
        }
        // Someone else's invitation the server holds an answer state for, in a calendar no address
        // answers for: the bar cannot be offered, and the page says why instead of leaving it out.
        if bar == nil, address == nil, writable, !look.cancelled, event.partstat != nil, event.organizer != nil {
            lines.append(
                StatusLine(
                    .cannotAnswer, symbol: "envelope.badge",
                    lead: "No address is linked to this calendar:",
                    text: "invitations in it cannot be answered here. Links are set on the web, in Settings, Calendar.")
            )
        }
        if !look.cancelled,
            let overlap = MVOverlapSentence.text(
                event.overlaps ?? [], calendars: input.calendars, now: input.now, clock: clock)
        {
            var line = StatusLine(.overlap, symbol: "exclamationmark.triangle", lead: overlap, tone: .warning)
            line.emphasized = (event.overlaps ?? []).map { MVCalendarListBuilder.title($0.summary) }
            lines.append(line)
        }
        if look.presence == .declined {
            lines.append(declinedLine(showsDeclined: input.showsDeclined))
        }
        // The phone cannot say how one occurrence differs; for a guest that is the organizer's
        // business, so only the person's own series says it.
        if event.isException, organizedBySelf {
            lines.append(
                StatusLine(.exception, symbol: "repeat", lead: "This one differs from the rest of the series."))
        }
        // A cancelled event's card already says the calendar is read-only, and the chip has the lock.
        if !writable, !look.cancelled {
            lines.append(
                StatusLine(
                    .readOnly, symbol: "lock",
                    lead: "This calendar is read-only: nothing in it can be changed from here."))
        }

        let meeting = look.cancelled ? nil : EventLinks.meetingLink(in: [event.location, event.description, event.url])
        let place = place(event.location)
        var actions: [MVEventPage.Action] = []
        if let meeting {
            actions.append(.join(url: meeting.url, label: meeting.label))
        } else if !look.cancelled, let link = linkOnlyPlace(event.location) {
            // A place that is only a link of a service nobody names is still the way in.
            actions.append(.join(url: link, label: "Join video call"))
        }
        if let route = place?.directionsURL, !look.cancelled { actions.append(.directions(mapsURL: route)) }
        let others = event.attendees.map(\.email).filter { $0.lowercased() != address }
        if organizedBySelf, !others.isEmpty {
            actions.append(.mailGuests(addresses: others, subject: title))
        }
        if let messageId = event.sourceMessageId {
            actions.append(
                .sourceMail(messageId: messageId, label: organizedBySelf ? "Original mail" : "Invitation mail"))
        }
        if let link = openLink(event.url) { actions.append(link) }

        let (organizer, guests) = people(event, address: address, organizedBySelf: organizedBySelf)
        // Waiting for the person's answer, which the bar can give.
        let isInvitation = bar != nil && event.partstat == .needsAction

        var page = MVEventPage(
            statusLines: lines.sorted { $0.kind < $1.kind },
            calendar: input.calendar.map {
                CalendarChip(name: $0.displayName, colorHex: CalendarColor.resolve($0), readOnly: !writable)
            },
            title: title, isStruck: look.isStruck,
            when: when(start: event.dtstart, end: event.dtend, allDay: event.allDay, now: input.now, clock: clock),
            pill: look.isStruck
                ? nil
                : pill(start: event.dtstart, end: event.dtend, allDay: event.allDay, now: input.now, clock: clock),
            otherZone: otherZone(event, clock: clock),
            repeatSentence: event.isRecurring
                ? RecurrenceSentence.describe(rrule: event.rrule, start: event.dtstart, timeZone: clock.timeZone) : nil,
            actions: actions, place: place,
            reminders: reminders(event, isInvitation: isInvitation, writable: writable, input: input),
            invitedBy: organizedBySelf ? nil : organizer, organizedBy: organizedBySelf ? organizer : nil,
            guestsLine: guestsLine(guests), guests: guests,
            notes: MVEventNotes.parts(event.description),
            showsAsFree: look.free,
            menu: menu(
                organizedBySelf: organizedBySelf, writable: writable, free: look.free, cancelled: look.cancelled),
            answerBar: bar,
            shareText: shareText(
                title: title,
                when: when(start: event.dtstart, end: event.dtend, allDay: event.allDay, now: input.now, clock: clock),
                place: event.location, link: event.url),
            firstDay: firstDay, canEdit: organizedBySelf && writable)
        page.joinIsProminent = event.dtend > input.now
        page.answersWholeSeriesFirst = !event.isException
        return page
    }

    // MARK: - An event made on this phone

    private static func build(_ queued: MVQueuedEvent, input: MVEventPageInput) -> MVEventPage {
        let clock = input.clock
        let title = MVCalendarListBuilder.title(queued.summary)
        var lines: [StatusLine] = []
        switch queued.state {
        case .waiting:
            lines.append(
                StatusLine(
                    .onThisPhoneOnly, symbol: "hourglass", lead: "On this phone only.",
                    text: "It is sent as soon as there is a connection."))
        case .refused(let reason):
            // The server's reason as its own sentence: it may start with a calendar's name, which
            // must keep its capital.
            var line = StatusLine(
                .couldNotBeSaved, symbol: "exclamationmark.triangle", lead: "Could not be saved.",
                text:
                    "\(sentence(reason)) It stays on this phone, as you entered it. Edit it to pick another calendar, or discard it.",
                tone: .failure, action: .editQueued(uid: queued.uid), actionTitle: "Edit")
            line.secondAction = .discardQueued(uid: queued.uid)
            line.secondActionTitle = "Discard"
            lines.append(line)
        }
        let place = place(queued.location)
        let reminderLines = queued.reminderOffsets.sorted(by: >).map {
            reminderText(
                EventReminder(offsetMinutes: $0), allDay: queued.allDay, clock: clock,
                today: MVWallClock(input.now, in: clock.timeZone).day)
        }
        let when = when(start: queued.start, end: queued.end, allDay: queued.allDay, now: input.now, clock: clock)
        return MVEventPage(
            statusLines: lines,
            calendar: input.calendar.map {
                CalendarChip(name: $0.displayName, colorHex: CalendarColor.resolve($0), readOnly: $0.readOnly)
            },
            title: title, isStruck: false, when: when,
            pill: pill(start: queued.start, end: queued.end, allDay: queued.allDay, now: input.now, clock: clock),
            otherZone: nil,
            repeatSentence: RecurrenceSentence.describe(
                rrule: queued.rrule, start: queued.start, timeZone: clock.timeZone),
            actions: place?.directionsURL.map { [.directions(mapsURL: $0)] } ?? [], place: place,
            reminders: reminderLines.isEmpty ? nil : Reminders(lines: reminderLines, note: nil, obstacle: nil),
            invitedBy: nil, guestsLine: nil, guests: [], notes: MVEventNotes.parts(queued.notes),
            showsAsFree: queued.free,
            menu: [
                MenuEntry(
                    kind: .showInCalendar, title: "Show in calendar", symbol: "calendar", isDestructive: false,
                    isEnabled: true),
                MenuEntry(
                    kind: .shareAsText, title: "Share as text", symbol: "square.and.arrow.up", isDestructive: false,
                    isEnabled: true),
            ],
            answerBar: nil,
            shareText: shareText(title: title, when: when, place: queued.location, link: nil),
            firstDay: firstDay(start: queued.start, allDay: queued.allDay, timeZone: clock.timeZone), canEdit: false)
    }

    // MARK: - Parts

    /// The List's words for the same state ("Offline · saved 13:48"), from the one function both
    /// read.
    private static func offlineLine(_ saved: Date, input: MVEventPageInput) -> StatusLine {
        let today = MVWallClock(input.now, in: input.clock.timeZone).day
        let text =
            MVCalendarCapsule.text(
                reachability: .offline, serverUnreachable: false, savedAt: saved, waiting: 0, besideToday: false,
                clock: input.clock, today: today) ?? "Offline"
        return StatusLine(.offline, symbol: "wifi.slash", lead: text)
    }

    private static func refreshFailedLine(_ saved: Date, input: MVEventPageInput) -> StatusLine {
        let today = MVWallClock(input.now, in: input.clock.timeZone).day
        return StatusLine(
            .offline, symbol: "exclamationmark.arrow.triangle.2.circlepath",
            lead: MVCalendarCapsule.refreshFailed(savedAt: saved, clock: input.clock, today: today))
    }

    /// "This calendar is read-only." from the server's words, with or without their full stop.
    static func sentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed.hasSuffix(".") ? trimmed : "\(trimmed)."
    }

    static func firstDay(start: Date, allDay: Bool, timeZone: TimeZone) -> MVCalendarDay {
        allDay ? MVCalendarDay(utcDayOf: start) : MVWallClock(start, in: timeZone).day
    }

    /// "Tue 22 Dec", the year added when it is not today's.
    static func shortDay(_ day: MVCalendarDay, today: MVCalendarDay) -> String {
        let base = "\(day.weekday.name.prefix(3)) \(day.day) \(MVCalendarClock.monthNames[day.month - 1].prefix(3))"
        return day.year == today.year ? base : "\(base) \(day.year)"
    }

    /// "Today · 15:30 – 16:30", "Wed 23 Dec · 08:12 – 10:47", "Fri 25 Dec · 22:30 – Sat 26 Dec · 06:00",
    /// "Thu 24 Dec · all-day", "Thu 24 – Sat 26 Dec".
    static func when(start: Date, end: Date, allDay: Bool, now: Date, clock: MVCalendarClock) -> String {
        let today = MVWallClock(now, in: clock.timeZone).day
        func dayText(_ day: MVCalendarDay) -> String { day == today ? "Today" : shortDay(day, today: today) }
        if allDay {
            let (first, last) = CalendarTimeRules.allDayDays(dtstart: start, dtend: end)
            if first == last { return "\(dayText(first)) · all-day" }
            let lastText = shortDay(last, today: today)
            if first.year == last.year, first.month == last.month, first != today {
                return "\(first.weekday.name.prefix(3)) \(first.day) – \(lastText)"
            }
            return "\(dayText(first)) – \(lastText)"
        }
        let from = MVWallClock(start, in: clock.timeZone)
        let lastInstant = end > start ? end.addingTimeInterval(-1) : start
        let lastDay = MVWallClock(lastInstant, in: clock.timeZone).day
        if lastDay == from.day {
            return "\(dayText(from.day)) · \(clock.time(start)) – \(clock.time(end))"
        }
        let to = MVWallClock(end, in: clock.timeZone)
        return "\(dayText(from.day)) · \(clock.time(start)) – \(dayText(to.day)) · \(clock.time(end))"
    }

    /// Running: red, with the time left. Later today: blue, with the time until it starts. Ended
    /// today: grey, how long ago. Another day: grey, how many days off.
    static func pill(start: Date, end: Date, allDay: Bool, now: Date, clock: MVCalendarClock) -> Pill? {
        let today = MVWallClock(now, in: clock.timeZone).day
        let first = firstDay(start: start, allDay: allDay, timeZone: clock.timeZone)
        func minutes(_ interval: TimeInterval) -> Int { Int((interval / 60).rounded(.up)) }
        if !allDay, start <= now, now < end,
            let text = MVCalendarRelativeText.pill(.running(minutesLeft: minutes(end.timeIntervalSince(now))))
        {
            return Pill(text: text, tone: .now)
        }
        if first == today {
            if allDay { return nil }
            if start > now,
                let text = MVCalendarRelativeText.pill(.next(minutesUntil: minutes(start.timeIntervalSince(now))))
            {
                return Pill(text: text, tone: .soon)
            }
            return Pill(
                text:
                    "ended \(MVCalendarRelativeText.duration(minutes: max(1, Int((now.timeIntervalSince(end) / 60).rounded(.down))))) ago",
                tone: .plain)
        }
        if allDay, end > now, start <= now { return nil }
        return Pill(text: MVCalendarRelativeText.dayHeader(fromToday: first.days(since: today)), tone: .plain)
    }

    /// Whether an event's zone names a place someone is in. UTC (and its aliases) is how many
    /// calendar clients store a time, not where the event happens, so it is never said as one.
    public static func zoneNamesAPlace(_ identifier: String) -> Bool {
        let name = identifier.uppercased().replacingOccurrences(of: "ETC/", with: "")
        return !["UTC", "UCT", "GMT", "GMT0", "GMT+0", "GMT-0", "Z", "ZULU", "UNIVERSAL", "GREENWICH"].contains(name)
    }

    private static func otherZone(_ event: EventInstance, clock: MVCalendarClock) -> String? {
        guard !event.allDay, let identifier = event.tz, zoneNamesAPlace(identifier),
            let zone = TimeZone(identifier: identifier),
            zone.secondsFromGMT(for: event.dtstart) != clock.timeZone.secondsFromGMT(for: event.dtstart)
                || zone.secondsFromGMT(for: event.dtend) != clock.timeZone.secondsFromGMT(for: event.dtend)
        else { return nil }
        let there = MVCalendarClock(timeZone: zone, uses24Hour: clock.uses24Hour, firstWeekday: clock.firstWeekday)
        let city =
            identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? identifier
        return "\(there.time(event.dtstart)) – \(there.time(event.dtend)) in \(city)"
    }

    /// The first line is the place's name, the rest its address. A place that is only a link is a
    /// meeting, not somewhere to go.
    static func place(_ location: String?) -> Place? {
        let lines = (location ?? "").split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let first = lines.first else { return nil }
        let isOnlyLinks = EventLinks.split(lines.joined(separator: " ")).allSatisfy { part in
            if case .text(let text) = part { return text.trimmingCharacters(in: .whitespaces).isEmpty }
            return true
        }
        guard !isOnlyLinks else { return nil }
        let query = lines.joined(separator: ", ")
        var components = URLComponents(string: "https://maps.apple.com/")!
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        let rest = lines.dropFirst().joined(separator: ", ")
        var place = Place(title: first, detail: rest.isEmpty ? nil : rest, mapsURL: components.url!.absoluteString)
        if lines.count > 1 || readsAsSomewhereToGo(first) {
            var route = URLComponents(string: "https://maps.apple.com/")!
            route.queryItems = [URLQueryItem(name: "daddr", value: query)]
            place.directionsURL = route.url!.absoluteString
        }
        return place
    }

    /// The maps app on a place, as the page's own Directions opens it: a route where the place
    /// reads as somewhere to go, else a search for it; `nil` for a place that is only a link.
    public static func mapsURL(for location: String) -> String? {
        place(location).map { $0.directionsURL ?? $0.mapsURL }
    }

    /// Words that make a part of a place a spot inside a building rather than somewhere to go.
    private static let roomWords =
        #"\b(room|rooms|floor|level|suite|wing|building|desk|raum|etage|stock|stockwerk|geb(ä|ae)ude|og|eg|ug)\b"#

    /// One line of a place: a house number outside a room name ("Theaterstr. 12"), or a part after a
    /// comma that names no room ("Haus Overbach, Jülich"). "Room 4", "Room Oslo" and "Room
    /// Kopenhagen, 3rd floor" are rooms.
    static func readsAsSomewhereToGo(_ line: String) -> Bool {
        func isRoom(_ part: String) -> Bool {
            part.range(of: roomWords, options: [.regularExpression, .caseInsensitive]) != nil
        }
        let parts = line.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let head = parts.first else { return false }
        if !isRoom(head), head.range(of: #"\b\d+[A-Za-z]?\b"#, options: .regularExpression) != nil { return true }
        return parts.dropFirst().contains { !isRoom($0) }
    }

    /// The link a place consists of and nothing else: a meeting of a service the page does not name.
    static func linkOnlyPlace(_ location: String?) -> String? {
        guard let location, place(location) == nil else { return nil }
        for case .url(let url) in EventLinks.split(location) {
            let scheme = URLComponents(string: url)?.scheme?.lowercased()
            if scheme == "http" || scheme == "https" { return url }
        }
        return nil
    }

    /// "Open in ns.nl"; only an http or https link.
    static func openLink(_ url: String?) -> Action? {
        guard let url, let components = URLComponents(string: url),
            let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
            var host = components.host?.lowercased(), !host.isEmpty
        else { return nil }
        if host.hasPrefix("www.") { host = String(host.dropFirst(4)) }
        return .openLink(url: url, label: "Open in \(host)")
    }

    /// One line each; on an event the person may write, one Change for the group (Add while there
    /// is none), so even an event without a reminder can get one.
    private static func reminders(_ event: EventInstance, isInvitation: Bool, writable: Bool, input: MVEventPageInput)
        -> Reminders?
    {
        let today = MVWallClock(input.now, in: input.clock.timeZone).day
        // An invitation not answered yet gets its reminder in the reply confirmation, which is
        // where the page says it is chosen: no Add or Change beside that sentence.
        let changeable = writable && event.status != .cancelled && !isInvitation
        var result: Reminders
        if event.reminders.isEmpty {
            if isInvitation {
                result = Reminders(lines: ["No reminder yet"], note: "You choose one when you answer", obstacle: nil)
                result.changesWholeSeries = event.isRecurring
                return result
            }
            // A declined event reminds of nothing: an Add there offers what cannot happen.
            guard changeable, event.partstat != .declined else { return nil }
            result = Reminders(lines: ["No reminder"], note: nil, obstacle: nil)
            result.changeTitle = "Add"
        } else {
            let lines = event.reminders.map { reminderText($0, allDay: event.allDay, clock: input.clock, today: today) }
            result = Reminders(
                lines: lines, note: isInvitation ? "From the invitation" : nil,
                obstacle: obstacle(event, count: lines.count, input: input))
            result.changeTitle = changeable ? "Change" : nil
        }
        result.changesWholeSeries = event.isRecurring
        return result
    }

    /// "15 min before", "1 day before", "10 min after the start", "At 20 Dec, 18:00"; on an all-day
    /// event a day and a time, "On the day at 09:00" (`MVReminderPresets.text`).
    static func reminderText(
        _ reminder: EventReminder, allDay: Bool = false, clock: MVCalendarClock, today: MVCalendarDay
    ) -> String {
        MVReminderPresets.text(reminder, allDay: allDay, clock: clock, today: today)
    }

    /// What the phone's own check says first, else the calendar's switch. Only for an occurrence
    /// that would remind at all: a cancelled or declined one says nothing.
    private static func obstacle(_ event: EventInstance, count: Int, input: MVEventPageInput) -> ObstacleLine? {
        guard event.status != .cancelled, event.partstat != .declined else { return nil }
        return reminderLine(input.reminderObstacle, calendar: input.calendar, count: count)
    }

    /// The line under reminders being set (the event's page, the form, the quick sheet, the reply
    /// confirmation): what keeps `count` reminders in `calendar` from showing on this phone, the
    /// phone's own check first, else the calendar's switch; `nil` when they will show or nothing
    /// is set. `inSheet`: the quick sheet and the reply confirmation, where a late reminder can be
    /// done nothing about and the line would take the room of what is being entered, leave it out.
    public static func reminderLine(
        _ obstacle: MVReminderObstacle?, calendar: MVCalendar?, count: Int, inSheet: Bool = false
    ) -> ObstacleLine? {
        guard count > 0 else { return nil }
        if inSheet, obstacle == .noPush { return nil }
        let them = count == 1 ? "the reminder" : "these reminders"
        switch obstacle {
        case .notificationsOff:
            return ObstacleLine(
                lead: "This phone will not show \(them):",
                text: "notifications are off for MailVerdict in the phone's settings.", isWarning: true,
                turnOn: .systemSettings)
        case .offOnThisPhone:
            return ObstacleLine(
                lead: "Reminders are off on this phone.", text: nil, isWarning: false, turnOn: .thisPhone)
        case .noPush:
            return ObstacleLine(
                lead: "Reminders may come late on this phone:", text: "the server cannot reach it.",
                isWarning: true, turnOn: .pushSettings)
        case nil:
            guard let calendar, calendar.notifyReminders == false else { return nil }
            return ObstacleLine(
                lead: "Reminders are off for the \(calendar.displayName) calendar.", text: nil, isWarning: false,
                turnOn: .calendar(calendar.id))
        }
    }

    private static func answerWord(_ partstat: MVPartstat) -> String? {
        switch partstat {
        case .accepted: return "Accepted"
        case .tentative: return "Tentative"
        case .declined: return "Declined"
        case .needsAction: return nil
        }
    }

    private static func name(_ cn: String?, _ email: String) -> String {
        let trimmed = cn?.trimmingCharacters(in: .whitespaces) ?? ""
        return trimmed.isEmpty ? email : trimmed
    }

    /// The organizer, apart from everyone else as guests: under "Invited by" on someone else's
    /// event, under "Organized by" on the person's own. Neither heading needs "Organizer" repeated
    /// under the name.
    private static func people(_ event: EventInstance, address: String?, organizedBySelf: Bool)
        -> (Person?, [Person])
    {
        let answers = Dictionary(
            event.attendees.map { ($0.email.lowercased(), $0.partstat) }, uniquingKeysWith: { first, _ in first })
        // The organizer attends by definition: their row carries no answer, so the first answer on
        // an invitation is never theirs, and they are not counted among the guests.
        func person(_ email: String, _ cn: String?, isOrganizer: Bool) -> Person {
            let isSelf = email.lowercased() == address
            var shown = name(cn, email)
            var subtitle: [String] = []
            if isSelf, shown == email {
                // No name on the invitation: "You" over the address, never the address twice.
                shown = "You"
                if !isOrganizer { subtitle.append(email) }
            } else if isSelf {
                subtitle.append("You")
                if !isOrganizer { subtitle.append(email) }
            } else if shown != email {
                subtitle.append(email)
            }
            var person = Person(
                name: shown, subtitle: subtitle.isEmpty ? nil : subtitle.joined(separator: " · "),
                email: email, answer: isOrganizer ? nil : answers[email.lowercased()].map(Person.Answer.init))
            person.isSelf = isSelf
            return person
        }
        let organizerEmail = event.organizer?.email.lowercased()
        let organizer = event.organizer.map { person($0.email, $0.cn, isOrganizer: true) }
        // The person themself first among the guests, where they look for their own answer.
        let invited = event.attendees.filter { $0.email.lowercased() != organizerEmail }
        let ordered =
            invited.filter { $0.email.lowercased() == address } + invited.filter { $0.email.lowercased() != address }
        let others = ordered.map { person($0.email, $0.cn, isOrganizer: false) }
        guard !event.attendees.isEmpty || !organizedBySelf else { return (nil, []) }
        return (organizer, others)
    }

    /// Counts exactly the rows it heads that carry an answer.
    static func guestsLine(_ guests: [Person]) -> String? {
        let answered = guests.compactMap(\.answer)
        guard !answered.isEmpty else { return nil }
        let order: [Person.Answer] = [.accepted, .tentative, .declined, .none]
        let parts = order.compactMap { kind -> String? in
            let count = answered.filter { $0 == kind }.count
            return count == 0 ? nil : "\(count) \(kind.title.lowercased())"
        }
        let noun = answered.count == 1 ? "1 guest" : "\(answered.count) guests"
        return "\(noun) · \(parts.joined(separator: ", "))"
    }

    private static func menu(organizedBySelf: Bool, writable: Bool, free: Bool, cancelled: Bool) -> [MenuEntry] {
        func entry(_ kind: MenuEntry.Kind, _ title: String, _ symbol: String, destructive: Bool = false) -> MenuEntry {
            let available: Bool = [
                .showInCalendar, .shareAsText, .duplicate, .delete, .moveToCalendar, .showAsFree, .showAsBusy,
            ]
            .contains(kind)
            return MenuEntry(kind: kind, title: title, symbol: symbol, isDestructive: destructive, isEnabled: available)
        }
        let common = [
            entry(.showInCalendar, "Show in calendar", "calendar"),
            entry(.shareAsText, "Share as text", "square.and.arrow.up"),
        ]
        guard writable else { return common }
        if organizedBySelf {
            return [entry(.duplicate, "Duplicate", "plus.square.on.square")] + common
                + [entry(.delete, "Delete event", "trash", destructive: true)]
        }
        var entries = [
            entry(.moveToCalendar, "Move to another calendar", "folder"),
            free ? entry(.showAsBusy, "Show as Busy", "circle.fill") : entry(.showAsFree, "Show as Free", "circle"),
        ]
        entries += common
        if cancelled { entries.append(entry(.removeFromCalendar, "Remove from calendar", "trash", destructive: true)) }
        return entries
    }

    private static func answerBar(_ event: EventInstance, organizedBySelf: Bool, writable: Bool, address: String?)
        -> AnswerBar?
    {
        guard let partstat = event.partstat, !organizedBySelf, writable, event.status != .cancelled,
            let address
        else { return nil }
        let current: RespondRequest.Reply? =
            switch partstat {
            case .accepted: .accepted
            case .tentative: .tentative
            case .declined: .declined
            case .needsAction: nil
            }
        var bar = AnswerBar(address: address, current: current)
        bar.organizer = event.organizer.map { name($0.cn, $0.email) }
        return bar
    }

    static func shareText(title: String, when: String, place: String?, link: String?) -> String {
        let placeText = place?.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: ", ")
        return [title, when, placeText, link].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// An event's notes cut into plain runs and the parts a person can tap: web links, mail
/// addresses and phone numbers.
public enum MVEventNotes {
    public enum Part: Equatable, Sendable {
        case text(String)
        /// `url` is what opens: the link itself, `mailto:` or `tel:`.
        case link(text: String, url: String)
    }

    private static let mailPattern = try! NSRegularExpression(
        pattern: #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#)
    /// Starts with + or 0, so dates and times never read as a number to call.
    private static let phonePattern = try! NSRegularExpression(pattern: #"(?<![\w+])(?:\+|0)[0-9][0-9 ()/\-]{5,}[0-9]"#)

    public static func parts(_ text: String?) -> [Part] {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        var parts: [Part] = []
        for part in EventLinks.split(text) {
            switch part {
            case .url(let url): parts.append(.link(text: url, url: url))
            case .text(let plain): parts += detect(plain)
            }
        }
        return parts
    }

    private static func detect(_ text: String) -> [Part] {
        let whole = NSRange(text.startIndex..., in: text)
        var found: [(Range<String.Index>, String)] = []
        for match in mailPattern.matches(in: text, range: whole) {
            guard let range = Range(match.range, in: text) else { continue }
            found.append((range, "mailto:\(text[range])"))
        }
        for match in phonePattern.matches(in: text, range: whole) {
            guard let range = Range(match.range, in: text),
                !found.contains(where: { $0.0.overlaps(range) })
            else { continue }
            let digits = text[range].filter { $0.isNumber }
            guard digits.count >= 7 else { continue }
            found.append((range, "tel:\(text[range].hasPrefix("+") ? "+" : "")\(digits)"))
        }
        var parts: [Part] = []
        var last = text.startIndex
        for (range, url) in found.sorted(by: { $0.0.lowerBound < $1.0.lowerBound }) {
            if range.lowerBound > last { parts.append(.text(String(text[last..<range.lowerBound]))) }
            parts.append(.link(text: String(text[range]), url: url))
            last = range.upperBound
        }
        if last < text.endIndex { parts.append(.text(String(text[last...]))) }
        return parts
    }
}
