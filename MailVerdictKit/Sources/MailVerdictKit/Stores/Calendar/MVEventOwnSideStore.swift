import Foundation
import Observation

/// The notes of a reply confirmation for one event: the one being written, and the one the last
/// reply this phone mailed carried.
public struct MVReplyNotes: Equatable, Sendable {
    public var draft: String
    public var sent: String?

    public init(draft: String = "", sent: String? = nil) {
        self.draft = draft
        self.sent = sent
    }
}

/// What an event's page changes on the person's own side: their answer to an invitation, their
/// reminders, Busy or Free, and which of their calendars the event sits in. Each change is one
/// request, mails nobody but the organizer of an answer the person chose to send, and is followed
/// by the server's copy of the event, so the page and the List show what the server kept.
///
/// For a series every change but an answer to one occurrence applies to the whole series (the
/// page says so); the server's answer is then the series, not the occurrence on screen, so the
/// occurrence is read again and every month holding the series with it.
@Observable
@MainActor
public final class MVEventOwnSideStore {
    /// A confirmation on screen, while the person decides.
    public struct Asking: Equatable, Sendable {
        public let model: MVReplyConfirmationModel
        /// "Applies to": the whole series, or only the occurrence on the page. The confirmation's
        /// own switch, starting from the bar's.
        public var wholeSeries: Bool
    }

    public let page: MVEventPageStore
    /// The reply confirmation on screen. It stays until the server took the answer, so a
    /// refusal is read where the answer was given, with everything entered still there.
    public var asking: Asking?
    /// Why the last Send reply was not taken, under its button.
    public private(set) var confirmationFailure: String?
    /// An answer is on its way from this phone.
    public private(set) var isAnswering = false
    /// A change of the person's own side is on its way.
    public private(set) var isSaving = false
    /// The last answer given here told nobody.
    public private(set) var answeredSilently = false
    /// The invitation's mail, once read: whether it is still unread.
    public private(set) var mailState: MVInvitationMail.MailState?

    private let backend: any MVCalendarWriteBackend
    private let mail: MVInvitationMail?

    public init(page: MVEventPageStore, backend: any MVCalendarWriteBackend, mail: MVInvitationMail?) {
        self.page = page
        self.backend = backend
        self.mail = mail
    }

    private var calendarStore: MVCalendarStore { page.calendarStore }

    /// The event on the page, when it is one the server has.
    public var event: EventInstance? {
        if case .event(let event) = page.subject { return event }
        return nil
    }

    /// The server cannot be reached: answering waits, and nothing offers to send now.
    public var isOffline: Bool { page.isOffline }

    /// Under the reply confirmation's reminder: what keeps `choice` from showing on this phone.
    public func reminderLine(for choice: MVReplyConfirmationModel.ReminderChoice?, obstacle: MVReminderObstacle?)
        -> MVEventPage.ObstacleLine?
    {
        let count: Int
        switch choice {
        case .asInvitation(let reminders): count = reminders.count
        case .offset: count = 1
        case .some(.none), nil: count = 0
        }
        return MVEventPage.reminderLine(
            obstacle, calendar: event.flatMap { calendarStore.calendar($0.calendarId) }, count: count, inSheet: true)
    }

    /// Everything an answer needs is known: the event, the address its calendar answers as and
    /// the identity behind it. Until then the bar is not drawn and nothing can be answered.
    public var canAnswer: Bool {
        guard let event, calendarStore.drawRules.addressByCalendar[event.calendarId] != nil else { return false }
        return MVCalendarDrawRules.answeringIdentity(
            calendar: calendarStore.calendar(event.calendarId), links: calendarStore.links) != nil
    }

    /// Why nothing can be answered on this event now, in the words a toast says it; `nil` when it
    /// can. Read once the page tried to read the event.
    public var whyNotAnswerable: String? {
        guard event != nil else {
            return isOffline
                ? "Answering needs a connection. Nothing was sent."
                : "The event could not be read. Nothing was answered."
        }
        guard canAnswer else {
            return "This invitation cannot be answered here: no address is linked to its calendar."
        }
        return nil
    }

    /// The note in the confirmation: kept for the event through Cancel, a refusal and leaving the
    /// page, and cleared once the reply carrying it was taken.
    public var note: String {
        get { event.flatMap { calendarStore.replyNotes[$0.objectId]?.draft } ?? "" }
        set {
            guard let objectId = event?.objectId else { return }
            calendarStore.replyNotes[objectId, default: MVReplyNotes()].draft = newValue
        }
    }

    /// The line under the answer bar.
    public var status: MVAnswerStatus? {
        guard let event else { return nil }
        return MVAnswerStatus.make(
            event: event, sending: isAnswering, silent: answeredSilently, offline: isOffline,
            ownAddress: calendarStore.drawRules.addressByCalendar[event.calendarId], now: calendarStore.now,
            clock: calendarStore.clock)
    }

    /// Reads whether the invitation's mail is still unread, for the confirmation's switch.
    public func readMailState() async {
        guard mailState == nil, let mail, let messageId = event?.sourceMessageId else { return }
        mailState = await mail.state(messageId)
    }

    // MARK: - Answering

    /// Accept, Tentative or Decline on the answer bar: opens the reply confirmation, or, for an
    /// event without an organizer, answers at once. Returns the server's refusal, if any.
    public func answer(_ reply: RespondRequest.Reply, wholeSeries: Bool) async -> String? {
        guard let event, canAnswer else { return nil }
        guard event.organizer != nil else {
            do {
                try await send(
                    reply, wholeSeries: wholeSeries, note: "", reminder: nil, sendReply: false, markRead: false)
                return nil
            } catch {
                return error.mvIsCancellation ? nil : error.mvUserMessage
            }
        }
        open(reply, wholeSeries: wholeSeries, purpose: .answer)
        return nil
    }

    /// "Send again" under the bar: the answer on record, in the confirmation once more, with the
    /// note the reply carried when this phone sent it, so what reaches the organizer is what was
    /// written and the person sees it before it goes.
    public func sendAgain() {
        guard event != nil else { return }
        if note.isEmpty, let objectId = event?.objectId, let sent = calendarStore.replyNotes[objectId]?.sent {
            note = sent
        }
        openRecord(purpose: .sendAgain)
    }

    /// "Send one" under the bar, where no reply was mailed for the answer on record: the
    /// confirmation for mailing it now.
    public func sendLate() {
        openRecord(purpose: .sendLate)
    }

    /// The answer on record, for the events it is for: a changed occurrence was answered on its
    /// own, anything else as the series it belongs to (its answer is the series').
    private func openRecord(purpose: MVReplyConfirmationModel.Purpose) {
        guard let event, canAnswer, let partstat = event.partstat,
            let reply = RespondRequest.Reply(rawValue: partstat.rawValue)
        else { return }
        open(reply, wholeSeries: !event.isException, purpose: purpose)
    }

    private func open(_ reply: RespondRequest.Reply, wholeSeries: Bool, purpose: MVReplyConfirmationModel.Purpose) {
        guard let event, let address = calendarStore.drawRules.addressByCalendar[event.calendarId] else { return }
        confirmationFailure = nil
        asking = Asking(
            model: MVReplyConfirmationModel(
                event: event, calendar: calendarStore.calendar(event.calendarId), calendars: calendarStore.calendars,
                fromAddress: address, reply: reply, mail: mailState, now: calendarStore.now,
                clock: calendarStore.clock, purpose: purpose, wholeSeries: wholeSeries),
            wholeSeries: wholeSeries)
    }

    /// Cancel, or the sheet swiped away: nothing is sent, and the note stays for the next time.
    public func cancelConfirmation() {
        guard !isAnswering else { return }
        asking = nil
        confirmationFailure = nil
    }

    /// The confirmation's Send reply, or its "without telling the organizer". The confirmation
    /// closes only once the server took the answer; a refusal, or no connection, leaves it open
    /// with the answer, the reminder and the note as they were, and says why under the button.
    /// Returns whether the answer was taken.
    @discardableResult
    public func confirm(reminder: MVReplyConfirmationModel.ReminderChoice?, sendReply: Bool, markRead: Bool) async
        -> Bool
    {
        guard let asking, !isAnswering else { return false }
        guard !isOffline else {
            confirmationFailure = MVReplyConfirmationModel.needsConnection
            return false
        }
        confirmationFailure = nil
        let note = self.note
        do {
            try await send(
                asking.model.reply, wholeSeries: asking.wholeSeries, note: note, reminder: reminder,
                sendReply: sendReply, markRead: markRead)
        } catch {
            if !error.mvIsCancellation { confirmationFailure = MVReplyConfirmationModel.failureText(error) }
            return false
        }
        let objectId = asking.model.eventObjectId
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        // A silent answer carried no note: what Send again offers stays the last one mailed.
        let sent = sendReply ? (trimmed.isEmpty ? nil : trimmed) : calendarStore.replyNotes[objectId]?.sent
        calendarStore.replyNotes[objectId] = MVReplyNotes(draft: "", sent: sent)
        if self.asking == asking { self.asking = nil }
        return true
    }

    private func send(
        _ reply: RespondRequest.Reply, wholeSeries: Bool, note: String,
        reminder: MVReplyConfirmationModel.ReminderChoice?, sendReply: Bool, markRead: Bool
    ) async throws {
        guard !isAnswering, let event, let address = calendarStore.drawRules.addressByCalendar[event.calendarId],
            let identity = MVCalendarDrawRules.answeringIdentity(
                calendar: calendarStore.calendar(event.calendarId), links: calendarStore.links)
        else { return }
        let model = MVReplyConfirmationModel(
            event: event, calendar: calendarStore.calendar(event.calendarId), calendars: calendarStore.calendars,
            fromAddress: address, reply: reply, mail: mailState, now: calendarStore.now, clock: calendarStore.clock)
        let request = model.request(
            identityId: identity, note: note, reminder: reminder, sendReply: sendReply, wholeSeries: wholeSeries)
        isAnswering = true
        defer { isAnswering = false }
        let answered = try await backend.respondToEvent(objectId: event.objectId, request)
        answeredSilently = !sendReply
        if reply == .declined { calendarStore.keepDeclined(objectId: event.objectId) }
        if markRead, let state = mailState, !state.isSeen, let mail {
            mail.markRead(state)
            mailState = MVInvitationMail.MailState(messageId: state.messageId, accountId: state.accountId, isSeen: true)
        }
        await follow(answered, request: request.recurrenceId == nil ? .all : .this)
        calendarStore.refreshInvitationCount()
    }

    // MARK: - Reminders, Busy or Free, the calendar

    /// What a change of the person's own side is sent as: the whole series for a series, else the
    /// event itself. Only the fields named change, none a guest sees, so nobody is mailed.
    public func ownSideRequest(
        reminders: [EventReminder]? = nil, transparency: MVEventTransparency? = nil, calendarId: UUID? = nil
    ) -> EventUpdateRequest? {
        guard let event else { return nil }
        return EventUpdateRequest(
            calendarId: calendarId, scope: event.isRecurring ? .all : nil, reminders: reminders,
            transparency: transparency)
    }

    /// The reminders' Change list: its list as it stands when the person is done. An empty list
    /// removes every reminder.
    public func setReminders(_ reminders: [EventReminder]) async -> String? {
        guard let event else { return nil }
        let wanted = reminders.map { EventReminder(offsetMinutes: $0.offsetMinutes, at: $0.at) }
        let had = event.reminders.map { EventReminder(offsetMinutes: $0.offsetMinutes, at: $0.at) }
        guard wanted != had else { return nil }
        return await save(ownSideRequest(reminders: wanted))
    }

    /// Show as Free or as Busy.
    public func setFree(_ free: Bool) async -> String? {
        await save(ownSideRequest(transparency: free ? .transparent : .opaque))
    }

    /// Moves the event to another of the person's calendars.
    public func move(to calendarId: UUID) async -> String? {
        guard event?.calendarId != calendarId else { return nil }
        return await save(ownSideRequest(calendarId: calendarId))
    }

    /// The calendars an event can move to: writable, holding events and offered, the current one
    /// included so the picker can tick it.
    public var moveTargets: [MVCalendar] {
        calendarStore.calendars.filter { !$0.readOnly && $0.holdsEvents && $0.isEnabled }
    }

    private func save(_ request: EventUpdateRequest?) async -> String? {
        guard let request, let event, !isSaving else { return nil }
        isSaving = true
        defer { isSaving = false }
        do {
            let saved = try await backend.updateEvent(objectId: event.objectId, request)
            await follow(saved, request: request.scope ?? .this)
            return nil
        } catch {
            return error.mvIsCancellation ? nil : error.mvUserMessage
        }
    }

    /// The server's copy after a write. An answer about the occurrence on the page replaces it in
    /// place; a change of a series reads the occurrence again and re-reads every month holding
    /// the series, as its live event would.
    private func follow(_ answered: EventInstance, request scope: MVEventScope) async {
        guard let event else { return }
        if !event.isRecurring || (scope == .this && answered.id == event.id) {
            calendarStore.take(answered)
            return
        }
        calendarStore.apply([
            .calendarObjectChanged(
                MVCalendarObjectChange(objectId: event.objectId, calendarId: answered.calendarId, op: "update"))
        ])
        await page.refresh()
    }
}
