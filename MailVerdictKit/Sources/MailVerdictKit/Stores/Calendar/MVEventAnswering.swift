import Foundation

/// The writes an event's page and the calendars sheet make for the person's own side: answering
/// an invitation, their reminders, Busy or Free, which of their calendars an event sits in, and
/// their calendars' preferences. None of these mails a guest: the server mails an update only when
/// something guests see changed, and an answer reaches the organizer only with `sendReply`.
/// `MVApiClient` is the real implementation; the names are its own methods.
public protocol MVCalendarWriteBackend: Sendable {
    func respondToEvent(objectId: UUID, _ request: RespondRequest) async throws -> EventInstance
    func updateEvent(objectId: UUID, _ request: EventUpdateRequest) async throws -> EventInstance
    func updateCalendar(id: UUID, _ request: CalendarUpdateRequest) async throws -> MVCalendar
    func createCalendar(_ request: CalendarCreateRequest) async throws -> MVCalendar
    func getCalendarSettings() async throws -> MVCalendarSettings
    func listDavAccounts() async throws -> [DavAccountResponse]
}

extension MVApiClient: MVCalendarWriteBackend {}

/// The mail an invitation came in, as far as answering needs it: whether it is still unread, and
/// marking it read through the app's one path for mail actions.
public struct MVInvitationMail: Sendable {
    public struct MailState: Equatable, Sendable {
        public let messageId: UUID
        public let accountId: UUID
        public let isSeen: Bool

        public init(messageId: UUID, accountId: UUID, isSeen: Bool) {
            self.messageId = messageId
            self.accountId = accountId
            self.isSeen = isSeen
        }
    }

    /// `nil` when the mail cannot be read: then nothing is offered for it.
    public let state: @Sendable (UUID) async -> MailState?
    public let markRead: @MainActor @Sendable (MailState) -> Void

    public init(
        state: @escaping @Sendable (UUID) async -> MailState?,
        markRead: @escaping @MainActor @Sendable (MailState) -> Void
    ) {
        self.state = state
        self.markRead = markRead
    }

    /// The mail read from the server; marked read through the intent ledger, the way the reader
    /// marks a mail read.
    public static func live(api: MVApiClient, ledger: MVIntentLedger) -> MVInvitationMail {
        MVInvitationMail(
            state: { messageId in
                guard let message = try? await api.getMessage(id: messageId, timeout: 15) else { return nil }
                return MailState(messageId: message.id, accountId: message.accountId, isSeen: message.isSeen)
            },
            markRead: { state in
                ledger.enqueue(
                    MVIntentRequest(accountId: state.accountId, action: .markRead, messageIds: [state.messageId]))
            })
    }
}

/// The reply confirmation for answering an invitation from its page: to whom and from which
/// address, which events it applies to, what it overlaps, the reminder the person will get, a note,
/// and whether the invitation mail is marked read. Built once from the event; the sheet only draws
/// it and hands the person's choices back to `request`.
public struct MVReplyConfirmationModel: Equatable, Sendable {
    /// The reminder the answer writes to the person's copy.
    public enum ReminderChoice: Equatable, Sendable {
        /// The reminders the event already carries, left as they are.
        case asInvitation([EventReminder])
        /// One reminder at this offset from the start (negative = before).
        case offset(Int)
        case none
    }

    public struct ReminderOption: Equatable, Sendable {
        public let choice: ReminderChoice
        public let title: String
    }

    public let reply: RespondRequest.Reply
    /// "Accept this invitation?"
    public let title: String
    public let lead: String
    /// "Overlaps Dentist, 15:00 – 15:45 in Personal."
    public let overlap: String?
    /// The organizer's name, else their address.
    public let recipient: String
    public let fromAddress: String
    /// "Whole series", "This event, Wed 23 Dec"; `nil` for an event that does not repeat.
    public let appliesTo: String?
    /// The reminder row: `nil` when declining, which reminds of nothing.
    public let reminder: ReminderChoice?
    public let reminderOptions: [ReminderOption]
    public let notePlaceholder: String
    public let sendTitle: String
    /// "Accept without telling the organizer".
    public let silentTitle: String
    /// Whether the switch "Mark the invitation mail as read" shows: the mail is known and unread.
    public let offersMarkRead: Bool

    fileprivate let objectId: UUID
    fileprivate let occurrence: String?
    fileprivate let wholeSeries: Bool
    fileprivate let hadReminders: Bool

    public init(
        event: EventInstance, calendar: MVCalendar?, calendars: [MVCalendar], fromAddress: String,
        reply: RespondRequest.Reply, wholeSeries: Bool, mail: MVInvitationMail.MailState?, now: Date,
        clock: MVCalendarClock
    ) {
        self.reply = reply
        objectId = event.objectId
        occurrence = event.recurrenceId
        self.wholeSeries = event.recurrenceId == nil || wholeSeries
        hadReminders = !event.reminders.isEmpty
        switch reply {
        case .accepted: title = "Accept this invitation?"
        case .tentative: title = "Answer Tentative?"
        case .declined: title = "Decline this invitation?"
        }
        lead = "The reply is mailed only when you choose “Send reply”."
        overlap = MVOverlapSentence.text(event.overlaps ?? [], calendars: calendars, now: now, clock: clock)
        recipient = event.organizer.map { Self.name($0) } ?? ""
        self.fromAddress = fromAddress
        let today = MVWallClock(now, in: clock.timeZone).day
        if event.isRecurring, event.recurrenceId != nil {
            let day = MVEventPage.firstDay(start: event.dtstart, allDay: event.allDay, timeZone: clock.timeZone)
            appliesTo = self.wholeSeries ? "Whole series" : "This event, \(MVEventPage.shortDay(day, today: today))"
        } else {
            appliesTo = nil
        }
        let initial = Self.initialReminder(event: event, calendar: calendar, reply: reply)
        reminder = initial
        reminderOptions =
            initial == nil ? [] : Self.reminderOptions(event: event, including: initial, clock: clock, today: today)
        let first = event.organizer.flatMap { $0.cn?.split(separator: " ").first.map(String.init) }
        notePlaceholder = "Add a note for \(first ?? recipient) (optional)"
        sendTitle = "Send reply"
        switch reply {
        case .accepted: silentTitle = "Accept without telling the organizer"
        case .tentative: silentTitle = "Answer Tentative without telling the organizer"
        case .declined: silentTitle = "Decline without telling the organizer"
        }
        offersMarkRead = mail.map { !$0.isSeen } ?? false
    }

    /// An accepted meeting reminds: the reminders the event already has, else for a timed event
    /// the calendar's usual reminder, else none. An all-day event never starts from the usual
    /// reminder, which counts minutes before its midnight and would ring the evening before.
    /// Declining reminds of nothing, so it asks nothing.
    public static func initialReminder(event: EventInstance, calendar: MVCalendar?, reply: RespondRequest.Reply)
        -> ReminderChoice?
    {
        guard reply != .declined else { return nil }
        if !event.reminders.isEmpty { return .asInvitation(event.reminders) }
        if !event.allDay, let minutes = calendar?.resolvedDefaultReminderMinutes { return .offset(-minutes) }
        return ReminderChoice.none
    }

    /// The presets that fit the event, the invitation's own reminders first when it has some, the
    /// prefilled one wherever it is not a preset, and None last.
    static func reminderOptions(
        event: EventInstance, including initial: ReminderChoice?, clock: MVCalendarClock, today: MVCalendarDay
    ) -> [ReminderOption] {
        var choices: [ReminderChoice] = []
        if !event.reminders.isEmpty { choices.append(.asInvitation(event.reminders)) }
        var offsets = MVReminderPresets.offsets(allDay: event.allDay)
        if case .offset(let offset) = initial, !offsets.contains(offset) {
            // Both preset lists run from the nearest reminder to the earliest.
            offsets.append(offset)
            offsets.sort(by: >)
        }
        choices += offsets.map(ReminderChoice.offset)
        choices.append(.none)
        return choices.map {
            ReminderOption(choice: $0, title: text($0, allDay: event.allDay, clock: clock, today: today))
        }
    }

    /// "15 min before", "On the day at 09:00", "None"; the invitation's own as "As in the
    /// invitation: 15 min before".
    public static func text(_ choice: ReminderChoice, allDay: Bool, clock: MVCalendarClock, today: MVCalendarDay)
        -> String
    {
        switch choice {
        case .none:
            return "None"
        case .offset(let offset):
            return MVReminderPresets.text(
                EventReminder(offsetMinutes: offset), allDay: allDay, clock: clock, today: today)
        case .asInvitation(let reminders):
            let words = reminders.map { MVReminderPresets.text($0, allDay: allDay, clock: clock, today: today) }
            return "As in the invitation: \(words.joined(separator: ", "))"
        }
    }

    /// The answer as sent: to the occurrence or the series, with the note, the reminder choice
    /// (left alone when it is the invitation's own, cleared for None only where there is something to
    /// clear) and whether the organizer is told.
    public func request(
        identityId: UUID, note: String, reminder: ReminderChoice?, sendReply: Bool
    ) -> RespondRequest {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let reminders: [EventReminder]? = {
            switch reminder {
            case nil, .asInvitation: return nil
            case .offset(let offset): return [EventReminder(offsetMinutes: offset)]
            case .some(.none): return hadReminders ? [] : nil
            }
        }()
        return RespondRequest(
            identityId: identityId, partstat: reply, comment: trimmed.isEmpty ? nil : trimmed,
            recurrenceId: wholeSeries ? nil : occurrence, sendReply: sendReply, reminders: reminders)
    }

    /// The object the answer is posted to.
    public var eventObjectId: UUID { objectId }

    static func name(_ organizer: EventOrganizer) -> String {
        let name = organizer.cn?.trimmingCharacters(in: .whitespaces) ?? ""
        return name.isEmpty ? organizer.email : name
    }
}

/// "Overlaps Dentist, 15:00 – 15:45 in Personal." The server works out what overlaps; this only
/// says it. A time on another day than today carries its day.
public enum MVOverlapSentence {
    public static func text(_ overlaps: [EventOverlap], calendars: [MVCalendar], now: Date, clock: MVCalendarClock)
        -> String?
    {
        guard !overlaps.isEmpty else { return nil }
        let today = MVWallClock(now, in: clock.timeZone).day
        let names = Dictionary(calendars.map { ($0.id, $0.displayName) }, uniquingKeysWith: { first, _ in first })
        let parts = overlaps.map { overlap -> String in
            let day = MVWallClock(overlap.start, in: clock.timeZone).day
            let when =
                day == today
                ? "\(clock.time(overlap.start)) – \(clock.time(overlap.end))"
                : "\(MVEventPage.shortDay(day, today: today)), \(clock.time(overlap.start)) – \(clock.time(overlap.end))"
            let title = MVCalendarListBuilder.title(overlap.summary)
            return names[overlap.calendarId].map { "\(title), \(when) in \($0)" } ?? "\(title), \(when)"
        }
        let joined =
            parts.count == 1
            ? parts[0] : "\(parts.dropLast().joined(separator: "; ")) and \(parts[parts.count - 1])"
        return "Overlaps \(joined)."
    }
}

/// The line under the answer bar: what became of the reply to the organizer, from the server's
/// outbox state.
public struct MVAnswerStatus: Equatable, Sendable {
    public enum Tone: Equatable, Sendable {
        case plain
        /// Waits for the person: amber, with Send again.
        case waits
    }

    public let text: String
    public let tone: Tone
    public let offersSendAgain: Bool

    /// `sending` while the answer is on its way from this phone; `silent` when the person's last
    /// answer here told nobody.
    public static func make(event: EventInstance, sending: Bool, silent: Bool, now: Date, clock: MVCalendarClock)
        -> MVAnswerStatus?
    {
        if sending { return MVAnswerStatus(text: "Sending…", tone: .plain, offersSendAgain: false) }
        guard let partstat = event.partstat, partstat != .needsAction else { return nil }
        if let reply = event.ownReply, reply.partstat == partstat, !silent {
            switch reply.outboxStatus {
            case "pending", "processing", "failed":
                return MVAnswerStatus(text: "Sending…", tone: .plain, offersSendAgain: false)
            case "sent":
                let today = MVWallClock(now, in: clock.timeZone).day
                let day = MVWallClock(reply.updatedAt, in: clock.timeZone).day
                let at =
                    day == today
                    ? clock.time(reply.updatedAt)
                    : "\(MVEventPage.shortDay(day, today: today)), \(clock.time(reply.updatedAt))"
                return MVAnswerStatus(text: "Reply sent \(at)", tone: .plain, offersSendAgain: false)
            case "dead":
                return MVAnswerStatus(text: "Reply not sent", tone: .waits, offersSendAgain: true)
            default:
                return MVAnswerStatus(text: "Reply status unknown", tone: .plain, offersSendAgain: false)
            }
        }
        if silent || event.ownReply != nil {
            return MVAnswerStatus(text: "The organizer was not told", tone: .plain, offersSendAgain: false)
        }
        return nil
    }
}

extension MVCalendarDrawRules {
    /// The identity a calendar answers invitations as: the calendar's own, else the link that
    /// names the calendar.
    public static func answeringIdentity(calendar: MVCalendar?, links: CalendarLinksOut?) -> UUID? {
        guard let calendar else { return nil }
        if let identity = calendar.identityId { return identity }
        return links?.rows.first { $0.calendarIds.contains(calendar.id) }?.identityId
    }
}
