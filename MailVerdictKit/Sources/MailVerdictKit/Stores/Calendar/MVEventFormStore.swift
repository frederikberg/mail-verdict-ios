import Foundation
import Observation

/// The full event form: a new event or an edit, its draft kept while it is typed, the one
/// question before a save that would mail anyone or touch several events, and what a save or a
/// refusal leaves on screen. Nothing typed is lost: the draft is written shortly after every
/// change and at once when the app leaves the screen, and removed only after the server accepted
/// the save (or the create was queued) or the person confirmed Discard.
@Observable
@MainActor
public final class MVEventFormStore {

    public enum Mode: Equatable, Sendable {
        /// A new event, opened with what the caller already knows (the quick sheet's line, a copy
        /// of another event, a day).
        case new(prefill: MVEventForm)
        case edit(MVEventKey)
    }

    /// How a save ended, for the toast after the form closes.
    public enum Outcome: Equatable, Sendable {
        case saved(key: MVEventKey, message: String)
        /// Made on this phone without a connection; sent when there is one.
        case queued(uid: String, message: String)
    }

    public let mode: Mode
    public private(set) var form: MVEventForm
    /// The form as it opened: what "changed" is measured from.
    public private(set) var base: MVEventForm
    public private(set) var restoredLine: String?
    public private(set) var isOpen = false
    public private(set) var isSaving = false
    /// Why the last save did not happen; the form stays as typed.
    public private(set) var saveFailure: String?
    /// The event an edit opened on cannot be found.
    public private(set) var openFailure: String?
    /// Asked before the save goes out; the view shows it as a sheet.
    public private(set) var question: MVEventQuestion?
    /// The event being edited, as it was read when the form opened.
    public private(set) var event: EventInstance?
    /// A line just taken out of the form, which Undo puts back where it was.
    public private(set) var removal: Removal?

    /// A reminder or a guest removed from the form, and where it stood.
    public struct Removal: Equatable, Sendable {
        public enum Item: Equatable, Sendable {
            case reminder(MVEventForm.Reminder)
            case guest(MVEventForm.Guest)
        }

        public let item: Item
        public let index: Int
        /// "Reminder removed", "Ben Fischer removed".
        public let message: String
    }

    private let calendarStore: MVCalendarStore
    private let drafts: any MVEventDraftStorage
    private let now: @Sendable () -> Date
    private let draftDelay: Duration
    private var uid = UUID().uuidString.lowercased()
    private var lastCalendarId: UUID?
    private var draftTask: Task<Void, Never>?
    private var draftStartedFingerprint: String?
    /// Saved or discarded: a late write (the screen going away) must not bring the draft back.
    private var isFinished = false

    public init(
        mode: Mode, calendarStore: MVCalendarStore, drafts: any MVEventDraftStorage,
        now: @escaping @Sendable () -> Date = { Date() }, draftDelay: Duration = .milliseconds(400)
    ) {
        self.mode = mode
        self.calendarStore = calendarStore
        self.drafts = drafts
        self.now = now
        self.draftDelay = draftDelay
        let today = MVWallClock(now(), in: calendarStore.clock.timeZone).day
        let empty = MVEventForm(startDay: today)
        switch mode {
        case .new(let prefill):
            form = prefill
            base = prefill
        case .edit:
            form = empty
            base = empty
        }
    }

    public var isNew: Bool {
        if case .new = mode { return true }
        return false
    }

    public var title: String { isNew ? "New event" : "Edit event" }

    private var draftKey: MVEventDraftKey {
        switch mode {
        case .new: .new
        case .edit(let key): .edit(key)
        }
    }

    private var timeZone: TimeZone { calendarStore.clock.timeZone }

    // MARK: - Opening

    /// Fills the form: the prefill, or the event as the phone holds it now (read from the server
    /// when the phone has no copy), then any draft laid over it.
    public func open() async {
        await calendarStore.load()
        lastCalendarId = await drafts.lastCalendarId()
        switch mode {
        case .new:
            if form.calendarId == nil || calendar(form.calendarId) == nil {
                let defaults = newDefaults
                form.calendarId = defaults.calendar?.id
                base.calendarId = form.calendarId
            }
            if let draft = await drafts.load(.new), case .new(var saved, let savedUid) = draft.kind {
                // The waiting draft wins over the prefill: it is what the person typed last time.
                if calendar(saved.calendarId) == nil { saved.calendarId = form.calendarId }
                if saved.differs(from: form) {
                    form = saved
                    uid = savedUid
                    restoredLine = Self.restoredText(
                        savedAt: draft.savedAt, changedSince: false, now: now(), clock: calendarStore.clock)
                }
            }
        case .edit(let key):
            guard let event = await currentEvent(key) else {
                isOpen = true
                return
            }
            self.event = event
            base = MVEventForm(event: event, timeZone: timeZone, ownAddress: ownAddress(for: event.calendarId))
            form = base
            if let draft = await drafts.load(.edit(key)), case .edit(_, let changes, let fingerprint) = draft.kind,
                !changes.isEmpty
            {
                form = base.applying(changes)
                draftStartedFingerprint = fingerprint
                restoredLine = Self.restoredText(
                    savedAt: draft.savedAt, changedSince: fingerprint != base.fingerprint, now: now(),
                    clock: calendarStore.clock)
            }
        }
        isOpen = true
    }

    private func currentEvent(_ key: MVEventKey) async -> EventInstance? {
        if let known = calendarStore.event(key) { return known }
        guard let objectId = UUID(uuidString: key.objectId) else {
            openFailure = "This event cannot be edited here."
            return nil
        }
        do {
            return try await calendarStore.fetch(objectId: objectId, recurrenceId: key.recurrenceId)
        } catch {
            if (error as? MVError)?.statusCode == 404 {
                openFailure = "This event no longer exists."
                await drafts.eventRemoved(key, lastKnown: nil, now: now())
            } else if error.mvIsServerUnreachable {
                openFailure = "This event is not on this phone, and the server cannot be reached."
            } else {
                openFailure = error.mvUserMessage
            }
            return nil
        }
    }

    /// "Restored what you had typed at 13:52." or "… on Tue 15 Dec, 13:52."; with "The event
    /// changed since; your changes are laid over it." when it did.
    static func restoredText(savedAt: Date, changedSince: Bool, now: Date, clock: MVCalendarClock) -> String {
        let saved = MVWallClock(savedAt, in: clock.timeZone)
        let today = MVWallClock(now, in: clock.timeZone).day
        let time = clock.time(minuteOfDay: saved.minuteOfDay)
        let when = saved.day == today ? "at \(time)" : "on \(MVEventPage.shortDay(saved.day, today: today)), \(time)"
        let line = "Restored what you had typed \(when)."
        return changedSince ? "\(line) The event changed since; your changes are laid over it." : line
    }

    // MARK: - Typing

    public var isDirty: Bool { form.differs(from: base) }

    /// Changes the form; the draft follows shortly after.
    public func update(_ change: (inout MVEventForm) -> Void) {
        var next = form
        change(&next)
        guard next != form else { return }
        form = next
        saveFailure = nil
        removal = nil
        scheduleDraft()
    }

    /// Takes a reminder line out; Undo puts it back.
    public func removeReminder(at index: Int) {
        guard form.reminders.indices.contains(index) else { return }
        let reminder = form.reminders[index]
        update { $0.reminders.remove(at: index) }
        removal = Removal(item: .reminder(reminder), index: index, message: "Reminder removed")
    }

    /// Takes a guest out; Undo puts them back.
    public func removeGuest(_ guest: MVEventForm.Guest) {
        guard let index = form.guests.firstIndex(where: { $0.id == guest.id }) else { return }
        update { $0.guests.remove(at: index) }
        removal = Removal(item: .guest(guest), index: index, message: "\(guest.shown) removed")
    }

    /// Puts the last removed line back where it stood; other changes made since stay.
    public func undoRemoval() {
        guard let removal else { return }
        update { form in
            switch removal.item {
            case .reminder(let reminder):
                form.reminders.insert(reminder, at: min(removal.index, form.reminders.count))
            case .guest(let guest):
                if !form.guests.contains(where: { $0.id == guest.id }) {
                    form.guests.insert(guest, at: min(removal.index, form.guests.count))
                }
            }
        }
        self.removal = nil
    }

    /// Moves to another calendar; a new event takes that calendar's default reminder when the
    /// person has not picked one.
    public func setCalendar(_ id: UUID) {
        update { form in
            let before = self.calendar(form.calendarId)
            if self.isNew, form.reminders == self.newDefaults.reminders(calendar: before, allDay: form.allDay) {
                form.reminders = self.newDefaults.reminders(calendar: self.calendar(id), allDay: form.allDay)
            }
            form.calendarId = id
        }
    }

    /// Switches all-day; a new event's untouched default reminder follows (none for all-day).
    public func setAllDay(_ on: Bool) {
        update { form in
            let calendar = self.calendar(form.calendarId)
            let wasDefault = form.reminders == self.newDefaults.reminders(calendar: calendar, allDay: form.allDay)
            form.setAllDay(on)
            if self.isNew, wasDefault {
                form.reminders = self.newDefaults.reminders(calendar: calendar, allDay: on)
            }
        }
    }

    private func scheduleDraft() {
        draftTask?.cancel()
        draftTask = Task { @MainActor [weak self, draftDelay] in
            try? await Task.sleep(for: draftDelay)
            guard !Task.isCancelled, let self else { return }
            await self.writeDraft()
        }
    }

    /// Writes the draft now: the app is leaving the screen, or a save is about to be sent.
    public func flushDraft() async {
        draftTask?.cancel()
        draftTask = nil
        await writeDraft()
    }

    private func writeDraft() async {
        guard isOpen, openFailure == nil, !isFinished else { return }
        guard isDirty else {
            await drafts.remove(draftKey)
            return
        }
        switch mode {
        case .new:
            await drafts.save(MVEventDraft(kind: .new(form, uid: uid), savedAt: now()))
        case .edit(let key):
            let fingerprint = draftStartedFingerprint ?? base.fingerprint
            draftStartedFingerprint = fingerprint
            await drafts.save(
                MVEventDraft(
                    kind: .edit(key: key, changes: form.changes(from: base), fingerprint: fingerprint),
                    savedAt: now()))
        }
    }

    /// "Discard" on the restored line: the form goes back to the event (or the prefill) and the
    /// draft is gone.
    public func discardRestored() async {
        draftTask?.cancel()
        form = base
        restoredLine = nil
        draftStartedFingerprint = nil
        await drafts.remove(draftKey)
    }

    /// The person confirmed Discard when closing: nothing of this form is kept.
    public func discard() async {
        isFinished = true
        draftTask?.cancel()
        draftTask = nil
        await drafts.remove(draftKey)
    }

    // MARK: - What the fields offer

    private var newDefaults: MVNewEventDefaults {
        MVNewEventDefaults(
            writable: calendarStore.writableCalendars, lastCalendarId: lastCalendarId,
            settings: calendarStore.eventSettings)
    }

    /// The calendars the event can be in: the writable ones, plus an edited event's own when it
    /// is not among them (so the row never shows nothing).
    public var calendarChoices: [MVCalendar] {
        var choices = calendarStore.writableCalendars
        if let own = event.flatMap({ calendarStore.calendar($0.calendarId) }), !choices.contains(own) {
            choices.insert(own, at: 0)
        }
        return choices
    }

    public func calendar(_ id: UUID?) -> MVCalendar? {
        id.flatMap { calendarStore.calendar($0) }
    }

    private func ownAddress(for calendarId: UUID?) -> String? {
        calendarId.flatMap { calendarStore.drawRules.addressByCalendar[$0] }
    }

    /// The address invitations go from: the one linked to the chosen calendar.
    public var invitationsFrom: String? { ownAddress(for: form.calendarId) }

    /// Why guests cannot be added here, said in place of the field; `nil` when they can.
    public var guestsBlockReason: String? {
        guard invitationsFrom == nil else { return nil }
        return "This calendar has no address to send invitations from."
    }

    /// The reminder choices for the event as it is now: the presets that fit timed or all-day.
    public var reminderPresets: [Int] { MVReminderPresets.offsets(allDay: form.allDay) }

    /// The event's own zone when it differs from the phone's: "Lisbon". Times are shown and saved
    /// in the phone's zone; the server keeps the event in its own.
    public var otherZoneName: String? {
        guard let event, !event.allDay, let id = event.tz, let zone = TimeZone(identifier: id),
            zone.secondsFromGMT(for: event.dtstart) != timeZone.secondsFromGMT(for: event.dtstart)
        else { return nil }
        return id.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? id
    }

    // MARK: - Saving

    /// Why Save cannot be pressed, said beside it; `nil` when it can.
    public var saveBlockReason: String? {
        guard isOpen, openFailure == nil else { return nil }
        return form.saveBlockReason(calendar: calendar(form.calendarId))
    }

    public var canSave: Bool { isOpen && openFailure == nil && saveBlockReason == nil && !isSaving && question == nil }

    /// Save was pressed: asks the one question when the save would mail someone or could apply to
    /// several events, else saves. Returns how the save ended, or `nil` while a question is open
    /// or the save did not happen (`saveFailure` says why).
    public func save() async -> Outcome? {
        guard canSave else { return nil }
        if isNew {
            if let asked = MVEventQuestion.forNew(guests: form.guests, from: invitationsFrom) {
                question = asked
                return nil
            }
            return await commit(notify: nil, wholeSeries: false)
        }
        guard let event else { return nil }
        let fields = form.changedFields(from: base)
        guard !fields.isEmpty else {
            await discard()
            return .saved(key: event.id, message: "Nothing changed")
        }
        if let asked = MVEventQuestion.forChange(
            event: event, form: form, base: base, organizedBySelf: calendarStore.drawRules.organizedBySelf(event),
            from: invitationsFrom, clock: calendarStore.clock, now: now())
        {
            question = asked
            return nil
        }
        // Nothing to ask: either only the person's own side changed, which mails nobody, or the
        // event has nobody to mail.
        return await commit(notify: fields.isSubset(of: MVEventForm.ownSideFields) ? false : nil, wholeSeries: false)
    }

    /// The question's answer: `mail` the guests or not, for this occurrence or the whole series.
    public func answer(mail: Bool, wholeSeries: Bool) async -> Outcome? {
        guard question != nil else { return nil }
        question = nil
        return await commit(notify: mail, wholeSeries: wholeSeries)
    }

    /// Cancel on the question: back to the form, nothing sent.
    public func cancelQuestion() {
        question = nil
    }

    private func commit(notify: Bool?, wholeSeries: Bool) async -> Outcome? {
        isSaving = true
        saveFailure = nil
        defer { isSaving = false }
        await flushDraft()
        do {
            let outcome: Outcome
            switch mode {
            case .new:
                guard let request = form.createRequest(timeZone: timeZone, uid: uid, notify: notify) else { return nil }
                do {
                    let created = try await calendarStore.create(request)
                    outcome = .saved(key: created.id, message: MVEventWriteMessage.added(created))
                } catch let error where error.mvIsServerUnreachable {
                    guard form.guests.isEmpty else {
                        saveFailure = MVEventWriteMessage.guestsNeedConnection
                        return nil
                    }
                    let times = form.instants(timeZone: timeZone)
                    await calendarStore.enqueue(
                        MVQueuedEvent(
                            uid: uid, calendarId: request.calendarId, summary: request.summary,
                            times: form.createTimes(timeZone: timeZone), allDay: form.allDay, start: times.start,
                            end: times.end, location: request.location, notes: request.description,
                            rrule: request.rrule, reminderOffsets: form.reminders.compactMap(\.offsetMinutes),
                            free: form.free, createdAt: now()))
                    outcome = .queued(uid: uid, message: MVEventWriteMessage.queued)
                }
                if let calendarId = form.calendarId { await drafts.setLastCalendarId(calendarId) }
            case .edit(let key):
                guard let event else { return nil }
                let request = try await updateRequest(event: event, notify: notify, wholeSeries: wholeSeries)
                let updated = try await calendarStore.update(key, objectId: event.objectId, request)
                outcome = .saved(
                    key: updated.id,
                    message: MVEventWriteMessage.changed(updated, moved: form.changedFields(from: base).contains(.when))
                )
            }
            isFinished = true
            draftTask?.cancel()
            await drafts.remove(draftKey)
            base = form
            restoredLine = nil
            return outcome
        } catch {
            saveFailure = Self.failureText(error)
            return nil
        }
    }

    /// Only what the person changed, so a field changed on another device while the form was
    /// open is not written back. A field is cleared with `""` or `[]`, which the server reads as
    /// "clear"; `nil` leaves a field as stored.
    func updateRequest(event: EventInstance, notify: Bool?, wholeSeries: Bool) async throws -> EventUpdateRequest {
        let fields = form.changedFields(from: base)
        let isOccurrence = event.isRecurring && event.recurrenceId != nil
        let whole = !isOccurrence || wholeSeries || !fields.isDisjoint(with: MVEventForm.wholeSeriesFields)
        var times: CalendarTimeRules.WireTimes?
        if fields.contains(.when) {
            if isOccurrence && whole {
                times = try await seriesTimes(event: event)
            } else {
                times = form.editTimes(timeZone: timeZone)
            }
        }
        return EventUpdateRequest(
            calendarId: fields.contains(.calendar) ? form.calendarId : nil,
            summary: fields.contains(.title) ? form.trimmedTitle : nil,
            dtstart: times?.dtstart, dtend: times?.dtend,
            allDay: fields.contains(.when) ? form.allDay : nil,
            location: fields.contains(.place) ? form.place.trimmingCharacters(in: .whitespacesAndNewlines) : nil,
            description: fields.contains(.notes) ? form.notes : nil,
            rrule: fields.contains(.repeatRule) ? (form.rrule ?? "") : nil,
            scope: isOccurrence ? (whole ? .all : .this) : nil,
            recurrenceId: isOccurrence && !whole ? event.recurrenceId : nil,
            reminders: fields.contains(.reminders) ? form.reminders.map(\.wire) : nil,
            transparency: fields.contains(.showAs) ? (form.free ? .transparent : .opaque) : nil,
            attendees: fields.contains(.guests)
                ? form.guests.map { EventAttendeeIn(email: $0.email, cn: $0.name) } : nil,
            notify: notify)
    }

    /// A time changed on one occurrence and applied to the whole series moves the series by the
    /// same amount: the series' own start (its first occurrence) shifted by how far this one
    /// moved, with the length the form shows.
    private func seriesTimes(event: EventInstance) async throws -> CalendarTimeRules.WireTimes {
        let master = try await calendarStore.fetch(objectId: event.objectId, recurrenceId: nil)
        let occurrence = MVEventForm(event: event, timeZone: timeZone)
        var shifted = MVEventForm(event: master, timeZone: timeZone)
        shifted.allDay = form.allDay
        let days = form.startDay.days(since: occurrence.startDay)
        if form.allDay {
            let first = shifted.startDay.adding(days: days)
            return CalendarTimeRules.allDay(
                first: first, last: first.adding(days: form.endDay.days(since: form.startDay)))
        }
        let minutes =
            days * 1440 + form.startMinute - (occurrence.allDay ? shifted.startMinute : occurrence.startMinute)
        let start = MVWallClock(day: shifted.startDay, minutes: shifted.startMinute + minutes)
        let end = start.adding(minutes: form.lengthMinutes)
        return CalendarTimeRules.editTimed(start: start, end: end, timeZone: timeZone)
    }

    /// What the line above the form says: what happened to the input, and no guessed cause.
    static func failureText(_ error: Error) -> String {
        if error.mvIsServerUnreachable {
            return
                "Not saved: the server cannot be reached. What you entered is kept on this phone; save again when you are online."
        }
        return "Not saved: \(error.mvUserMessage)"
    }
}
