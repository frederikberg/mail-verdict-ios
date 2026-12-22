import Foundation

/// What the event page's Edit, Duplicate and Delete start from.
extension MVEventPageStore {
    /// The event the page shows, when it is one the server has.
    private var shownEvent: EventInstance? {
        if case .event(let event) = subject { return event }
        return nil
    }

    private var organizedBySelf: Bool {
        shownEvent.map(calendarStore.drawRules.organizedBySelf) ?? false
    }

    private var otherGuests: [MVEventForm.Guest] {
        guard let event = shownEvent else { return [] }
        return MVEventForm.guests(of: event, ownAddress: calendarStore.drawRules.addressByCalendar[event.calendarId])
    }

    /// Duplicate: a new event filled with this one, its guests left out (a copy invites nobody
    /// the person did not pick again), in its calendar when that can be written, else the default.
    public var duplicatePrefill: MVEventForm? {
        guard let event = shownEvent else { return nil }
        var form = MVEventForm(event: event, timeZone: calendarStore.clock.timeZone)
        form.guests = []
        if !calendarStore.writableCalendars.contains(where: { $0.id == form.calendarId }) { form.calendarId = nil }
        return form
    }

    /// Edit on an event made on this phone that the server refused: a new event filled with what
    /// was entered, in its calendar only when that one can still be written, so the form asks for
    /// another. Saving it replaces the refused one, which the page then lets go.
    public func refusedQueuedPrefill(uid: String) -> MVEventForm? {
        guard let queued = calendarStore.queue.first(where: { $0.uid == uid }) else { return nil }
        let zone = calendarStore.clock.timeZone
        let start = MVWallClock(queued.start, in: zone)
        let end = MVWallClock(max(queued.start, queued.end), in: zone)
        var form = MVEventForm(
            title: queued.summary, allDay: queued.allDay, startDay: start.day, startMinute: start.minuteOfDay,
            endDay: end.day, endMinute: end.minuteOfDay, rrule: queued.rrule, calendarId: queued.calendarId,
            place: queued.location ?? "",
            reminders: queued.reminderOffsets.map { MVEventForm.Reminder(offsetMinutes: $0) },
            free: queued.free, notes: queued.notes ?? "")
        if queued.allDay {
            let days = CalendarTimeRules.allDayDays(dtstart: queued.start, dtend: queued.end)
            form.startDay = days.first
            form.endDay = days.last
            form.startMinute = 9 * 60
            form.endMinute = 10 * 60
        }
        if !calendarStore.writableCalendars.contains(where: { $0.id == queued.calendarId }) { form.calendarId = nil }
        return form
    }

    /// The question Delete asks; always one, since nothing brings an event back.
    public var deleteQuestion: MVEventQuestion? {
        guard let event = shownEvent else { return nil }
        return MVEventQuestion.forDelete(
            event: event, guests: otherGuests, organizedBySelf: organizedBySelf,
            from: calendarStore.drawRules.addressByCalendar[event.calendarId], clock: calendarStore.clock,
            now: calendarStore.now)
    }

    public enum DeleteResult: Equatable, Sendable {
        /// Gone; the message for the toast.
        case deleted(String)
        /// Not deleted, and why.
        case failed(String)
    }

    /// Deletes the event (or this occurrence) as the question was answered; the message says who
    /// the server reports it sent a cancellation to.
    public func delete(mail: Bool, wholeSeries: Bool) async -> DeleteResult {
        guard let event = shownEvent, let question = deleteQuestion else {
            return .failed("This event cannot be deleted here.")
        }
        let occurrence = question.scope != nil && !wholeSeries
        let mails = question.notify(mail: mail)
        let request = EventDeleteRequest(
            scope: question.scope == nil ? nil : (occurrence ? .this : .all),
            recurrenceId: occurrence ? event.recurrenceId : nil, notify: mails)
        let guests = otherGuests.count
        do {
            let mailed = try await calendarStore.delete(key, objectId: event.objectId, request)
            return .deleted(MVEventWriteMessage.deleted(mailed: mailed, mailChosen: mails, guests: guests))
        } catch {
            if error.mvIsServerUnreachable {
                return .failed("Not deleted: the server cannot be reached. Delete again when you are online.")
            }
            return .failed("Not deleted: \(error.mvUserMessage)")
        }
    }
}
