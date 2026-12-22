import Foundation
import Observation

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
    /// A confirmation waiting for the person.
    public struct Asking: Equatable, Sendable {
        public let model: MVReplyConfirmationModel
        public let wholeSeries: Bool
    }

    public let page: MVEventPageStore
    /// The reply confirmation on screen, while the person decides.
    public var asking: Asking?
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

    /// The line under the answer bar.
    public var status: MVAnswerStatus? {
        guard let event else { return nil }
        return MVAnswerStatus.make(
            event: event, sending: isAnswering, silent: answeredSilently, now: calendarStore.now,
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
        guard let event, let address = calendarStore.drawRules.addressByCalendar[event.calendarId] else { return nil }
        guard event.organizer != nil else {
            return await send(
                reply, wholeSeries: wholeSeries, note: "", reminder: nil, sendReply: false, markRead: false)
        }
        asking = Asking(
            model: MVReplyConfirmationModel(
                event: event, calendar: calendarStore.calendar(event.calendarId), calendars: calendarStore.calendars,
                fromAddress: address, reply: reply, wholeSeries: wholeSeries, mail: mailState,
                now: calendarStore.now, clock: calendarStore.clock),
            wholeSeries: wholeSeries)
        return nil
    }

    /// The confirmation's Send reply, or its "without telling the organizer", for the confirmation
    /// the person answered: the sheet may already be closing, so it names the one it showed.
    public func confirm(
        _ asking: Asking, note: String, reminder: MVReplyConfirmationModel.ReminderChoice?, sendReply: Bool,
        markRead: Bool
    ) async -> String? {
        if self.asking == asking { self.asking = nil }
        return await send(
            asking.model.reply, wholeSeries: asking.wholeSeries, note: note, reminder: reminder, sendReply: sendReply,
            markRead: markRead)
    }

    /// The reply could not be delivered: the current answer once more, to the organizer.
    public func sendAgain() async -> String? {
        guard let event, let partstat = event.partstat, let reply = RespondRequest.Reply(rawValue: partstat.rawValue)
        else { return nil }
        // A changed occurrence was answered on its own; anything else as the series it belongs to.
        return await send(
            reply, wholeSeries: !event.isException, note: "", reminder: nil, sendReply: true, markRead: false)
    }

    private func send(
        _ reply: RespondRequest.Reply, wholeSeries: Bool, note: String,
        reminder: MVReplyConfirmationModel.ReminderChoice?, sendReply: Bool, markRead: Bool
    ) async -> String? {
        guard !isAnswering, let event, let address = calendarStore.drawRules.addressByCalendar[event.calendarId],
            let identity = MVCalendarDrawRules.answeringIdentity(
                calendar: calendarStore.calendar(event.calendarId), links: calendarStore.links)
        else { return nil }
        let model = MVReplyConfirmationModel(
            event: event, calendar: calendarStore.calendar(event.calendarId), calendars: calendarStore.calendars,
            fromAddress: address, reply: reply, wholeSeries: wholeSeries, mail: mailState, now: calendarStore.now,
            clock: calendarStore.clock)
        let request = model.request(identityId: identity, note: note, reminder: reminder, sendReply: sendReply)
        isAnswering = true
        defer { isAnswering = false }
        do {
            let answered = try await backend.respondToEvent(objectId: event.objectId, request)
            answeredSilently = !sendReply
            if reply == .declined { calendarStore.keepDeclined(objectId: event.objectId) }
            if markRead, let state = mailState, !state.isSeen, let mail {
                mail.markRead(state)
                mailState = MVInvitationMail.MailState(
                    messageId: state.messageId, accountId: state.accountId, isSeen: true)
            }
            await follow(answered, request: request.recurrenceId == nil ? .all : .this)
            calendarStore.refreshInvitationCount()
            return nil
        } catch {
            return error.mvIsCancellation ? nil : error.mvUserMessage
        }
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
