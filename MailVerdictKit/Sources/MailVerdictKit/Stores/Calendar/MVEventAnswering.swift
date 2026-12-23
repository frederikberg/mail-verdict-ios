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

/// The reply confirmation for answering an invitation from its page: the event it answers, to
/// whom and from which address, which events it applies to, what it overlaps, the reminder the
/// person will get, a note, and whether the invitation mail is marked read. Built once from the
/// event; the sheet only draws it and hands the person's choices back to `request`.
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

    /// A first answer; the answer on record mailed once more after its reply was not delivered;
    /// or the answer on record mailed now, when none was mailed for it.
    public enum Purpose: Equatable, Sendable {
        case answer
        case sendAgain
        case sendLate

        /// Mails the answer on record: nothing about it is chosen again.
        var mailsRecord: Bool { self != .answer }
    }

    public let reply: RespondRequest.Reply
    public let purpose: Purpose
    /// "Accept this invitation?"; for the answer on record "Send again?" or "Send your answer?",
    /// short enough for the one line of a navigation title, the answer and its recipient named
    /// in `recordLine`.
    public let title: String
    /// For the answer on record, the card's first line: "Accepted · to Mira Klein".
    public let recordLine: String?
    /// The event answered, as its page names it: "Quarterly planning Q1".
    public let eventTitle: String
    /// "Today · 15:30 – 16:30".
    public let eventWhen: String
    /// "Every 3 months on the 21st", for a series.
    public let repeatSentence: String?
    /// "Overlaps Dentist, 15:00 – 15:45 in Personal."
    public let overlap: String?
    /// The overlapping events' titles, which the sentence sets in bold.
    public let overlapTitles: [String]
    /// The organizer's name, else their address: "Reply to".
    public let recipient: String
    /// "From".
    public let fromAddress: String
    /// An occurrence of a series: "Applies to" is a switch between this event and the whole series.
    public let offersSeriesChoice: Bool
    /// For the answer on record, which events it is for, as a line instead of the switch:
    /// "For the whole series", "For this event, Wed 23 Dec".
    public let scopeLine: String?
    /// The reminder row: `nil` when declining, which reminds of nothing, and when the answer on
    /// record is mailed, which leaves the reminders as they are.
    public let reminder: ReminderChoice?
    public let reminderOptions: [ReminderOption]
    public let notePlaceholder: String
    public let sendTitle: String
    /// "Accept without telling the organizer"; `nil` when the answer on record is mailed.
    public let silentTitle: String?
    /// Under the silent button while a note is typed: the note goes only with the reply.
    public let silentNoteLine: String
    /// Whether the switch "Mark the invitation mail as read" shows: the mail is known and unread,
    /// and the answer is a new one.
    public let offersMarkRead: Bool

    fileprivate let objectId: UUID
    fileprivate let occurrence: String?
    fileprivate let hadReminders: Bool

    /// `wholeSeries` is, for the answer on record, which events it is for.
    public init(
        event: EventInstance, calendar: MVCalendar?, calendars: [MVCalendar], fromAddress: String,
        reply: RespondRequest.Reply, mail: MVInvitationMail.MailState?, now: Date, clock: MVCalendarClock,
        purpose: Purpose = .answer, wholeSeries: Bool = true
    ) {
        self.reply = reply
        self.purpose = purpose
        objectId = event.objectId
        occurrence = event.recurrenceId
        hadReminders = !event.reminders.isEmpty
        let recipient = event.organizer.map { Self.name($0) } ?? ""
        let answerWord = MVEventPage.Person.Answer(MVPartstat(rawValue: reply.rawValue) ?? .needsAction).title
        switch (purpose, reply) {
        case (.sendAgain, _): title = "Send again?"
        case (.sendLate, _): title = "Send your answer?"
        case (.answer, .accepted): title = "Accept this invitation?"
        case (.answer, .tentative): title = "Answer Tentative?"
        case (.answer, .declined): title = "Decline this invitation?"
        }
        recordLine = purpose.mailsRecord ? "\(answerWord) · to \(recipient)" : nil
        eventTitle = MVCalendarListBuilder.title(event.summary)
        eventWhen = MVEventPage.when(
            start: event.dtstart, end: event.dtend, allDay: event.allDay, now: now, clock: clock)
        repeatSentence =
            event.isRecurring
            ? RecurrenceSentence.describe(rrule: event.rrule, start: event.dtstart, timeZone: clock.timeZone) : nil
        overlap = MVOverlapSentence.text(event.overlaps ?? [], calendars: calendars, now: now, clock: clock)
        overlapTitles = (event.overlaps ?? []).map { MVCalendarListBuilder.title($0.summary) }
        self.recipient = recipient
        self.fromAddress = fromAddress
        let isOccurrence = event.isRecurring && event.recurrenceId != nil
        offersSeriesChoice = isOccurrence && !purpose.mailsRecord
        let today = MVWallClock(now, in: clock.timeZone).day
        scopeLine =
            isOccurrence && purpose.mailsRecord
            ? (wholeSeries
                ? "For the whole series"
                : "For this event, \(MVEventPage.shortDay(MVWallClock(event.dtstart, in: clock.timeZone).day, today: today))")
            : nil
        let answered = event.partstat != nil && event.partstat != .needsAction
        let initial = purpose.mailsRecord ? nil : Self.initialReminder(event: event, calendar: calendar, reply: reply)
        reminder = initial
        reminderOptions =
            initial == nil
            ? []
            : Self.reminderOptions(event: event, including: initial, answered: answered, clock: clock, today: today)
        let first = event.organizer.flatMap { $0.cn?.split(separator: " ").first.map(String.init) }
        notePlaceholder = "Add a note for \(first ?? recipient) (optional)"
        sendTitle = "Send reply"
        switch (purpose, reply) {
        case (.sendAgain, _), (.sendLate, _): silentTitle = nil
        case (.answer, .accepted): silentTitle = "Accept without telling the organizer"
        case (.answer, .tentative): silentTitle = "Answer Tentative without telling the organizer"
        case (.answer, .declined): silentTitle = "Decline without telling the organizer"
        }
        silentNoteLine = "Your note goes only with “Send reply”."
        offersMarkRead = !purpose.mailsRecord && (mail.map { !$0.isSeen } ?? false)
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

    /// The presets that fit the event, the event's own reminders first when it has some, the
    /// prefilled one wherever it is not a preset, and None last.
    static func reminderOptions(
        event: EventInstance, including initial: ReminderChoice?, answered: Bool, clock: MVCalendarClock,
        today: MVCalendarDay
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
            ReminderOption(
                choice: $0, title: text($0, allDay: event.allDay, answered: answered, clock: clock, today: today))
        }
    }

    /// "15 min before", "On the day at 09:00", "None". The event's own reminders are "As in the
    /// invitation: 15 min before" before the person answered, "Keep: 15 min before" once they have:
    /// by then the reminders may be ones they chose themselves.
    public static func text(
        _ choice: ReminderChoice, allDay: Bool, answered: Bool = false, clock: MVCalendarClock, today: MVCalendarDay
    ) -> String {
        switch choice {
        case .none:
            return "None"
        case .offset(let offset):
            return MVReminderPresets.text(
                EventReminder(offsetMinutes: offset), allDay: allDay, clock: clock, today: today)
        case .asInvitation(let reminders):
            let words = reminders.map { MVReminderPresets.text($0, allDay: allDay, clock: clock, today: today) }
            return "\(answered ? "Keep" : "As in the invitation"): \(words.joined(separator: ", "))"
        }
    }

    /// The answer as sent: to the occurrence or the series, with the reminder choice (left alone
    /// when it is the event's own, cleared for None only where there is something to clear) and
    /// whether the organizer is told. The note travels only in a reply that is mailed: an answer
    /// that tells nobody would carry it to nobody.
    public func request(
        identityId: UUID, note: String, reminder: ReminderChoice?, sendReply: Bool, wholeSeries: Bool
    ) -> RespondRequest {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let reminders: [EventReminder]? = {
            switch reminder {
            case nil, .asInvitation: return nil
            case .offset(let offset): return [EventReminder(offsetMinutes: offset)]
            case .some(.none): return hadReminders ? [] : nil
            }
        }()
        let whole = occurrence == nil || wholeSeries
        return RespondRequest(
            identityId: identityId, partstat: reply, comment: sendReply && !trimmed.isEmpty ? trimmed : nil,
            recurrenceId: whole ? nil : occurrence, sendReply: sendReply, reminders: reminders)
    }

    /// The object the answer is posted to.
    public var eventObjectId: UUID { objectId }

    /// What the sheet says under Send reply when the server did not take the answer: nothing was
    /// sent, and what the person entered is still in the sheet.
    public static func failureText(_ error: Error) -> String {
        if error.mvIsServerUnreachable {
            return "Not sent. The server cannot be reached. Your answer and note are still here."
        }
        // The server's reason as its own sentence: it can start with a calendar's name.
        let reason = error.mvUserMessage.trimmingCharacters(in: .whitespaces)
        let sentence = reason.hasSuffix(".") ? reason : reason + "."
        // Pressing again cannot change a read-only calendar: what can be done instead.
        if reason.lowercased().contains("read-only") {
            return
                "Not sent. \(sentence) No answer can go out from here; write to the organizer by mail instead. Your note is still here."
        }
        return "Not sent. \(sentence) Your answer and note are still here."
    }

    /// Offline, nothing can be answered: the buttons wait and this line says why.
    public static let needsConnection = "Answering needs a connection. Your note stays here."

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

/// What became of the person's reply to the organizer, from the server's outbox state: the line
/// under the answer bar, and the word their own row in the guest list carries beside the answer.
public struct MVAnswerStatus: Equatable, Sendable {
    public enum Tone: Equatable, Sendable {
        case plain
        /// Waits for the person: amber.
        case waits
    }

    public let text: String
    public let tone: Tone
    /// Send again, offered only while the server can be reached.
    public let offersSendAgain: Bool
    /// "Send one": no reply was mailed for the answer on record, and the server can be reached.
    public let offersSendOne: Bool
    /// Beside the answer on the person's own row: "sending", "not sent", "not mailed".
    public let rowNote: String?

    init(
        text: String, tone: Tone = .plain, offersSendAgain: Bool = false, offersSendOne: Bool = false,
        rowNote: String? = nil
    ) {
        self.text = text
        self.tone = tone
        self.offersSendAgain = offersSendAgain
        self.offersSendOne = offersSendOne
        self.rowNote = rowNote
    }

    /// `sending` while the answer is on its way from this phone; `silent` when the person's last
    /// answer here told nobody; `offline` while the server cannot be reached. Says nothing for an
    /// event without someone else organizing it, which has nobody to tell.
    public static func make(
        event: EventInstance, sending: Bool, silent: Bool, offline: Bool, ownAddress: String?, now: Date,
        clock: MVCalendarClock
    ) -> MVAnswerStatus? {
        guard let organizer = event.organizer, organizer.email.lowercased() != ownAddress?.lowercased() else {
            return nil
        }
        let name = MVReplyConfirmationModel.name(organizer)
        if sending { return MVAnswerStatus(text: "Sending to \(name)…", rowNote: "sending") }
        guard let partstat = event.partstat, partstat != .needsAction else { return nil }
        if let reply = event.ownReply, reply.partstat == partstat, !silent {
            switch reply.outboxStatus {
            case "pending", "processing", "failed":
                return MVAnswerStatus(text: "Sending to \(name)…", rowNote: "sending")
            case "sent":
                let today = MVWallClock(now, in: clock.timeZone).day
                let day = MVWallClock(reply.updatedAt, in: clock.timeZone).day
                let at =
                    day == today
                    ? clock.time(reply.updatedAt)
                    : "\(MVEventPage.shortDay(day, today: today)), \(clock.time(reply.updatedAt))"
                return MVAnswerStatus(text: "Reply sent to \(name) \(at)")
            case "dead":
                return offline
                    ? MVAnswerStatus(
                        text: "Your answer was not sent to \(name). Send it again once you are online.", tone: .waits,
                        rowNote: "not sent")
                    : MVAnswerStatus(
                        text: "Your answer was not sent to \(name).", tone: .waits, offersSendAgain: true,
                        rowNote: "not sent")
            default:
                return MVAnswerStatus(text: "Reply status unknown")
            }
        }
        // Nobody was told of this answer by this app: Send one mails it now.
        if silent {
            return MVAnswerStatus(
                text: "\(name) was not told: no reply was mailed.", offersSendOne: !offline, rowNote: "not mailed")
        }
        // Answered, and the reply on record is for another answer, or there is none: whether
        // another app mailed one is not known here, so only MailVerdict's own part is said.
        if let reply = event.ownReply, reply.partstat != .needsAction {
            let told = MVEventPage.Person.Answer(reply.partstat).title
            return MVAnswerStatus(
                text: "No reply was mailed for this answer: \(name) was last told “\(told)”.", offersSendOne: !offline)
        }
        return MVAnswerStatus(text: "No reply to \(name) was mailed from MailVerdict.", offersSendOne: !offline)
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
