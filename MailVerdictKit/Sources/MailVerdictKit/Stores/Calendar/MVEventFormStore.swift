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
        /// A new event the server took, said as the quick sheet says an add; `canUndo` while it
        /// mailed nobody.
        case added(key: MVEventKey, objectId: UUID, message: String, canUndo: Bool)
        /// Made on this phone without a connection; sent when there is one.
        case queued(uid: String, message: String)

        public var message: String {
            switch self {
            case .saved(_, let message), .added(_, _, let message, _), .queued(_, let message): return message
            }
        }

        /// A new event can be taken back as the quick sheet's can: deleted mailing nobody, or let
        /// go from the phone's queue.
        public var canUndo: Bool {
            switch self {
            case .saved: return false
            case .added(_, _, _, let canUndo): return canUndo
            case .queued: return true
            }
        }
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
    /// A draft of a new event that waited when the form opened with something else to show:
    /// "Earlier draft: …, Use". Nothing typed is thrown away by opening the form.
    public private(set) var earlierDraft: MVEventDraft?

    /// The earlier draft just put away with its x, which Undo brings back.
    public private(set) var dismissedEarlier: MVEventDraft?

    /// The earlier draft's title, for its line: "Earlier draft: Book club".
    public var earlierDraftTitle: String? {
        guard case .new(let saved, _) = earlierDraft?.kind else { return nil }
        let title = saved.trimmedTitle
        return title.isEmpty ? "an event without a title" : title
    }

    /// A reminder or a guest removed from the form, and where it stood; the restored draft
    /// discarded; or the reminders swapped for all-day ones.
    public struct Removal: Equatable, Sendable {
        public enum Item: Equatable, Sendable {
            case reminder(MVEventForm.Reminder)
            case guest(MVEventForm.Guest)
            /// The restored draft, discarded: the form as it was and the line that said so.
            case restoredDraft(MVEventForm, line: String)
            /// The reminders before switching to all-day, which a timed reminder does not fit.
            case reminders([MVEventForm.Reminder])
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
        switch mode {
        case .new:
            if form.calendarId == nil || calendar(form.calendarId) == nil {
                let defaults = newDefaults
                form.calendarId = defaults.calendar?.id
                base.calendarId = form.calendarId
            }
            earlierDraft = await drafts.loadSetAside().first
            if let draft = await drafts.load(.new), case .new(var saved, let savedUid) = draft.kind {
                if calendar(saved.calendarId) == nil { saved.calendarId = form.calendarId }
                if !saved.differs(from: form) {
                    // Already what the form shows.
                } else if form.trimmedTitle.isEmpty || saved.trimmedTitle == form.trimmedTitle {
                    // Nothing new to show, or the same line carried over again (the quick sheet's
                    // More after the app was ended under the form): what the person typed last
                    // time comes back whole, with the same notice as the contact form.
                    form = saved
                    uid = savedUid
                    restoredLine = Self.restoredText(
                        savedAt: draft.savedAt, changedSince: false, now: now(), clock: calendarStore.clock)
                } else {
                    // Opened with something just typed (the quick sheet's line, a copy): that is
                    // shown, and the older draft is set aside and offered, never overwritten.
                    var aside = await drafts.loadSetAside()
                    aside.insert(draft, at: 0)
                    await drafts.saveSetAside(aside)
                    await drafts.remove(.new)
                    earlierDraft = draft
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
                    clock: calendarStore.clock, fields: form.changedFields(from: base))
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

    /// "Restored what you had typed at 13:52." or "… on Tue 15 Dec, 13:52."; for an edit, which
    /// fields: "Restored your changes to the notes and the reminders from 13:52."; with "The
    /// event changed since; your changes are laid over it." when it did.
    static func restoredText(
        savedAt: Date, changedSince: Bool, now: Date, clock: MVCalendarClock, fields: Set<MVEventForm.Field> = []
    ) -> String {
        let saved = MVWallClock(savedAt, in: clock.timeZone)
        let today = MVWallClock(now, in: clock.timeZone).day
        let time = clock.time(minuteOfDay: saved.minuteOfDay)
        let day = saved.day == today ? "" : "\(MVEventPage.shortDay(saved.day, today: today)), "
        let line: String
        if fields.isEmpty {
            line = "Restored what you had typed \(day.isEmpty ? "at" : "on") \(day)\(time)."
        } else {
            let names = MVEventForm.Field.allCases.filter(fields.contains).map(\.spoken)
            line = "Restored your changes to \(MVEventQuestion.list(names)) from \(day)\(time)."
        }
        return changedSince ? "\(line) The event changed since; your changes are laid over it." : line
    }

    /// "Use" on the earlier draft: it comes into the form, and what the form held takes its place
    /// among the drafts set aside when the person changed it here. What the form was opened with
    /// and nothing more (the quick sheet's line, a copy) is still where it came from, so it is not
    /// offered back as a draft, which would offer the same card again after every Use.
    public func useEarlierDraft() async {
        var aside = await drafts.loadSetAside()
        guard !aside.isEmpty, case .new(var saved, let savedUid) = aside.removeFirst().kind else { return }
        draftTask?.cancel()
        if form.differs(from: base) {
            aside.insert(MVEventDraft(kind: .new(form, uid: uid), savedAt: now()), at: 0)
        }
        await drafts.saveSetAside(aside)
        if calendar(saved.calendarId) == nil { saved.calendarId = form.calendarId }
        form = saved
        uid = savedUid
        earlierDraft = aside.first
        dismissedEarlier = nil
        restoredLine = nil
        removal = nil
        saveFailure = nil
        await writeDraft()
    }

    /// The x on the earlier draft: put away, with Undo in its place until the next one.
    public func dismissEarlierDraft() async {
        var aside = await drafts.loadSetAside()
        guard !aside.isEmpty else { return }
        dismissedEarlier = aside.removeFirst()
        await drafts.saveSetAside(aside)
        earlierDraft = aside.first
    }

    public func undoDismissEarlier() async {
        guard let dismissed = dismissedEarlier else { return }
        dismissedEarlier = nil
        var aside = await drafts.loadSetAside()
        aside.insert(dismissed, at: 0)
        await drafts.saveSetAside(aside)
        earlierDraft = aside.first
    }

    // MARK: - Typing

    public var isDirty: Bool { form.differs(from: base) }

    /// The title as typed. A line break is Return, which confirms the title instead of starting a
    /// second line: it is left out, and `true` says the keyboard can go.
    @discardableResult
    public func setTitle(_ text: String) -> Bool {
        let line = text.replacingOccurrences(of: "\n", with: "")
        update { $0.title = line }
        return line != text
    }

    /// The place as typed; a line break is Return, as in the title.
    @discardableResult
    public func setPlace(_ text: String) -> Bool {
        let line = text.replacingOccurrences(of: "\n", with: "")
        update { $0.place = line }
        return line != text
    }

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
        if case .restoredDraft(let restored, let line) = removal.item {
            update { $0 = restored }
            restoredLine = line
            self.removal = nil
            return
        }
        update { form in
            switch removal.item {
            case .reminder(let reminder):
                form.reminders.insert(reminder, at: min(removal.index, form.reminders.count))
            case .guest(let guest):
                if !form.guests.contains(where: { $0.id == guest.id }) {
                    form.guests.insert(guest, at: min(removal.index, form.guests.count))
                }
            case .reminders(let reminders):
                form.reminders = reminders
            case .restoredDraft:
                break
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

    /// Switches all-day; a new event's untouched default reminder follows (none for all-day). A
    /// reminder some minutes or hours before a timed start would ring the evening before an
    /// all-day event, so each becomes "On the day at 09:00", said in the bottom line with Undo.
    public func setAllDay(_ on: Bool) {
        let before = form.reminders
        var swapped = false
        update { form in
            let calendar = self.calendar(form.calendarId)
            let wasDefault = form.reminders == self.newDefaults.reminders(calendar: calendar, allDay: form.allDay)
            form.setAllDay(on)
            if self.isNew, wasDefault {
                form.reminders = self.newDefaults.reminders(calendar: calendar, allDay: on)
            } else if on {
                let fitted = Self.allDayReminders(form.reminders)
                swapped = fitted != form.reminders
                form.reminders = fitted
            }
        }
        if swapped {
            removal = Removal(
                item: .reminders(before), index: 0, message: "Reminders set to fit an all-day event")
        }
    }

    /// A reminder less than a day before a timed start, as on the day at 09:00; the rest kept.
    static func allDayReminders(_ reminders: [MVEventForm.Reminder]) -> [MVEventForm.Reminder] {
        var result: [MVEventForm.Reminder] = []
        for reminder in reminders {
            var fitted = reminder
            if let offset = reminder.offsetMinutes, offset <= 0, offset > -1440 {
                fitted = MVEventForm.Reminder(offsetMinutes: 9 * 60)
            }
            if !result.contains(fitted) { result.append(fitted) }
        }
        return result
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
            // A discarded draft stays on disk while its Undo shows: the form has not closed.
            if case .restoredDraft = removal?.item { return }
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

    /// "Discard" on the restored line: the form goes back to the event (or the prefill). The
    /// bottom line offers Undo, and the draft is kept until the form closes, so a slip costs
    /// nothing.
    public func discardRestored() {
        guard let line = restoredLine else { return }
        let restored = form
        update { $0 = base }
        restoredLine = nil
        removal = Removal(item: .restoredDraft(restored, line: line), index: 0, message: "Restored changes discarded")
    }

    /// The person confirmed Discard when closing: nothing of this form is kept.
    public func discard() async {
        isFinished = true
        draftTask?.cancel()
        draftTask = nil
        await drafts.remove(draftKey)
    }

    // MARK: - What the fields offer

    private var newDefaults: MVNewEventDefaults { calendarStore.newEventDefaults }

    /// The calendars the event can be in: the writable ones, plus an edited event's own when it
    /// is not among them (so the row never shows nothing).
    public var calendarChoices: [MVCalendar] {
        var choices = calendarStore.writableCalendars
        if let own = event.flatMap({ calendarStore.calendar($0.calendarId) }), !choices.contains(own) {
            choices.insert(own, at: 0)
        }
        return choices
    }

    /// Under the reminders: what keeps them from showing on this phone.
    public func reminderLine(_ obstacle: MVReminderObstacle?) -> MVEventPage.ObstacleLine? {
        MVEventPage.reminderLine(obstacle, calendar: calendar(form.calendarId), count: form.reminders.count)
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

    /// What Starts and Ends say, each a day and a time the person taps to change: "Mon 21 Dec"
    /// and "11:00"; no time for an all-day event, whose Ends is its last day.
    public struct WhenText: Equatable, Sendable {
        public let startDay: String
        public let startTime: String?
        public let endDay: String
        public let endTime: String?
    }

    public var whenText: WhenText {
        let clock = calendarStore.clock
        let today = MVWallClock(now(), in: clock.timeZone).day
        return WhenText(
            startDay: MVEventPage.shortDay(form.startDay, today: today),
            startTime: form.allDay ? nil : clock.time(minuteOfDay: form.startMinute),
            endDay: MVEventPage.shortDay(form.endDay, today: today),
            endTime: form.allDay ? nil : clock.time(minuteOfDay: form.endMinute))
    }

    /// The reminder choices for the event as it is now: the presets that fit timed or all-day.
    public var reminderPresets: [Int] { MVReminderPresets.offsets(allDay: form.allDay) }

    /// The event's own zone when it differs from the phone's: "Lisbon". Times are shown and saved
    /// in the phone's zone; the server keeps the event in its own.
    public var otherZoneName: String? {
        guard let event, !event.allDay, let id = event.tz, MVEventPage.zoneNamesAPlace(id),
            let zone = TimeZone(identifier: id),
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

    /// An edit with nothing changed has nothing to save.
    public var canSave: Bool {
        isOpen && openFailure == nil && saveBlockReason == nil && !isSaving && question == nil && (isNew || isDirty)
    }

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
            return await commit(notify: false, wholeSeries: false)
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
        // Nothing was asked, so nobody is mailed: the phone never leaves that to the server's
        // default, which mails whenever its own copy has guests.
        return await commit(notify: false, wholeSeries: false)
    }

    /// The question's answer: `mail` the guests or not, for this occurrence or the whole series.
    /// Mail goes only where the question offered the switch.
    public func answer(mail: Bool, wholeSeries: Bool) async -> Outcome? {
        guard let question else { return nil }
        self.question = nil
        return await commit(
            notify: question.notify(mail: mail), wholeSeries: question.forcesWholeSeries || wholeSeries)
    }

    /// Cancel on the question: back to the form, nothing sent.
    public func cancelQuestion() {
        question = nil
    }

    private func commit(notify: Bool, wholeSeries: Bool) async -> Outcome? {
        isSaving = true
        saveFailure = nil
        defer { isSaving = false }
        await flushDraft()
        do {
            let outcome: Outcome
            switch mode {
            case .new:
                guard
                    let request = form.createRequest(
                        timeZone: timeZone, uid: uid, notify: notify, sourceMessageId: form.sourceMessageId)
                else { return nil }
                do {
                    let created = try await calendarStore.create(request)
                    let clock = calendarStore.clock
                    outcome = .added(
                        key: created.id, objectId: created.objectId,
                        message: MVEventWriteMessage.added(
                            form, answer: created, mailChosen: notify, clock: clock,
                            today: MVWallClock(now(), in: clock.timeZone).day),
                        canUndo: MVEventWriteMessage.addedCanUndo(created))
                    calendarStore.reveal(created.id, on: form.startDay)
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
                    let clock = calendarStore.clock
                    outcome = .queued(
                        uid: uid,
                        message: MVEventWriteMessage.queued(
                            form, clock: clock, today: MVWallClock(now(), in: clock.timeZone).day))
                    if let queued = calendarStore.queued(uid: uid) {
                        calendarStore.reveal(queued.key, on: form.startDay)
                    }
                }
                if let calendarId = form.calendarId { calendarStore.calendarPicked(calendarId) }
            case .edit(let key):
                guard let event else { return nil }
                let request = try await updateRequest(event: event, notify: notify, wholeSeries: wholeSeries)
                let updated = try await calendarStore.update(key, objectId: event.objectId, request)
                outcome = .saved(
                    key: updated.id,
                    message: MVEventWriteMessage.changed(
                        updated, moved: form.changedFields(from: base).contains(.when), mailChosen: notify))
            }
            isFinished = true
            draftTask?.cancel()
            await drafts.remove(draftKey)
            base = form
            restoredLine = nil
            removal = nil
            return outcome
        } catch {
            saveFailure = Self.failureText(error)
            // An edit answered 404: the event was deleted elsewhere, so it leaves the List as it
            // does when its page finds out; what was typed stays in the form until it closes.
            if case .edit(let key) = mode, (error as? MVError)?.statusCode == 404 {
                saveFailure = Self.eventGone
                calendarStore.forget(key)
            }
            return nil
        }
    }

    static let eventGone =
        "Not saved: this event is no longer on the server. What you typed stays in the form until you close it."

    /// Only what the person changed, so a field changed on another device while the form was
    /// open is not written back. A field is cleared with `""` or `[]`, which the server reads as
    /// "clear"; `nil` leaves a field as stored.
    func updateRequest(event: EventInstance, notify: Bool, wholeSeries: Bool) async throws -> EventUpdateRequest {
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

    /// Undo of a new event the form added: deleted mailing nobody, or let go from the queue.
    /// `nil` once done, else the sentence saying it could not be.
    public static func undo(_ outcome: Outcome, in calendarStore: MVCalendarStore) async -> String? {
        switch outcome {
        case .saved:
            return nil
        case .queued(let uid, _):
            await calendarStore.discardQueued(uid: uid)
            return nil
        case .added(let key, let objectId, _, let canUndo):
            guard canUndo else { return nil }
            do {
                try await calendarStore.delete(key, objectId: objectId, EventDeleteRequest(notify: false))
                return nil
            } catch {
                return "Could not undo: \(error.mvUserMessage). The event stays in the calendar."
            }
        }
    }

    /// What the line above the form says: what happened to the input, and no guessed cause.
    static func failureText(_ error: Error) -> String {
        if error.mvIsServerUnreachable {
            return
                "Not saved: the server cannot be reached. What you entered is kept on this phone; save again when you are online."
        }
        let reason = error.mvUserMessage
        // The phone's copy said the calendar can be written; the next step is another calendar.
        if reason.lowercased().contains("read-only") { return "Not saved: \(reason). Pick another calendar." }
        return "Not saved: \(reason)"
    }
}
