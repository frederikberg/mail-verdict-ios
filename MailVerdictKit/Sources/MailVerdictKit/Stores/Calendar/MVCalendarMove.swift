import Foundation
import Observation

/// The one server call moving an event takes beyond the calendar store's own writes: dropping the
/// change stored for one occurrence, which is how Undo puts an occurrence back on its series.
public protocol MVCalendarMoveBackend: Sendable {
    func revertOccurrence(objectId: UUID, recurrenceId: String, notify: Bool) async throws -> EventInstance
}

extension MVApiClient: MVCalendarMoveBackend {}

/// Whether a long press on an event in a time grid lifts it, and if not, the sentence that says
/// why. An event of a series, or one the person organizes with guests, lifts; the drop then asks
/// the one question (`MVCalendarMoveStore.question`).
public enum MVCalendarLift: Equatable, Sendable {
    case lift
    case refuse(String)

    public static func decide(
        _ entry: MVCalendarDayEntry, event: EventInstance?, isQueued: Bool, isSaving: Bool, rules: MVCalendarDrawRules
    ) -> MVCalendarLift {
        if isQueued { return .refuse("It can be moved once it is saved") }
        guard let event else { return .refuse("This event is no longer here") }
        if isSaving { return .refuse("\(MVCalendarListBuilder.title(event.summary)) is still being saved") }
        if event.readOnly { return .refuse("This calendar is read-only") }
        if !rules.organizedBySelf(event) { return .refuse("Only the organizer can move this") }
        if event.allDay || entry.firstDay != entry.lastDay {
            return .refuse("Events over a whole day or several days cannot be moved by dragging")
        }
        return .lift
    }
}

/// Where a lifted event lands while the finger moves: its start snaps to the quarter hour under
/// the finger, in the day column under the finger, keeping the event's length. The finger keeps
/// holding the event where it took it, so a press near the bottom of a long block does not make
/// the block jump up under the finger.
public struct MVCalendarDrag: Equatable, Sendable {
    public static let stepMinutes = 15

    public let key: MVEventKey
    public let start: Date
    public let end: Date
    /// Minutes from the event's start to where the finger took it.
    let grabMinutes: Int
    let originalStart: MVWallClock

    /// `day` and `minute` are where the finger pressed, in the column of `day`.
    public init(key: MVEventKey, start: Date, end: Date, day: MVCalendarDay, minute: Double, timeZone: TimeZone) {
        self.key = key
        self.start = start
        self.end = end
        originalStart = MVWallClock(start, in: timeZone)
        grabMinutes = day.days(since: originalStart.day) * 1440 + Int(minute.rounded()) - originalStart.minuteOfDay
    }

    public struct Proposal: Equatable, Sendable {
        public let start: Date
        public let end: Date
        public let wallStart: MVWallClock
        /// Changes once per quarter hour the event moves: one haptic tick per change.
        public let step: Int

        /// Lands where it started: dropping it changes nothing.
        public let isUnchanged: Bool
    }

    /// The finger over minute `minute` of `day`'s column. The start stays inside that day (00:00
    /// to 23:45), and a finger that has not moved a whole step leaves the event where it was,
    /// also when its start is not on a quarter hour.
    public func proposal(day: MVCalendarDay, minute: Double, timeZone: TimeZone) -> Proposal {
        let wanted = minute - Double(grabMinutes)
        let snapped = Int((wanted / Double(Self.stepMinutes)).rounded()) * Self.stepMinutes
        let clamped = min(max(snapped, 0), 1440 - Self.stepMinutes)
        let originalStep = Int((Double(originalStart.minuteOfDay) / Double(Self.stepMinutes)).rounded())
        if day == originalStart.day, clamped / Self.stepMinutes == originalStep {
            return Proposal(
                start: start, end: end, wallStart: originalStart,
                step: day.dayNumber * 96 + originalStep, isUnchanged: true)
        }
        let wall = MVWallClock(day: day, minutes: clamped)
        let newStart = wall.instant(in: timeZone)
        return Proposal(
            start: newStart, end: newStart.addingTimeInterval(end.timeIntervalSince(start)), wallStart: wall,
            step: day.dayNumber * 96 + clamped / Self.stepMinutes, isUnchanged: false)
    }
}

/// How a move is put back. An occurrence that was not changed on its own before the move follows
/// its series again (the server drops the change the move stored); anything else gets its
/// previous times back, so an earlier change of that occurrence (a new title, an earlier move)
/// survives the Undo. A move of a whole series puts the series' own times back. None mails anyone.
public enum MVCalendarUndo: Equatable, Sendable {
    case revert(objectId: UUID, recurrenceId: String)
    case patch(objectId: UUID, EventUpdateRequest)

    public init(before event: EventInstance, timeZone: TimeZone) {
        if let recurrenceId = event.recurrenceId, !event.isException {
            self = .revert(objectId: event.objectId, recurrenceId: recurrenceId)
        } else {
            self = .patch(
                objectId: event.objectId,
                MVCalendarMovePlan.request(
                    event, start: event.dtstart, end: event.dtend, timeZone: timeZone, notify: false))
        }
    }
}

/// The write a drop sends, and how to take it back.
public struct MVCalendarMovePlan: Equatable, Sendable {
    public let objectId: UUID
    public let request: EventUpdateRequest
    public let undo: MVCalendarUndo

    /// `notify`: the answer to the one question when it was asked, else false: a move nobody was
    /// asked about mails nobody.
    public init(_ event: EventInstance, start: Date, end: Date, timeZone: TimeZone, notify: Bool = false) {
        objectId = event.objectId
        request = Self.request(event, start: start, end: end, timeZone: timeZone, notify: notify)
        undo = MVCalendarUndo(before: event, timeZone: timeZone)
    }

    /// The whole series moved by as much as this occurrence was: the series' own start (from
    /// `master`, the series read as a whole) shifted by the same wall-clock time, its length kept.
    public init(series event: EventInstance, master: EventInstance, start: Date, timeZone: TimeZone, notify: Bool) {
        objectId = event.objectId
        let from = MVWallClock(event.dtstart, in: timeZone)
        let to = MVWallClock(start, in: timeZone)
        let minutes = to.day.days(since: from.day) * 1440 + to.minuteOfDay - from.minuteOfDay
        let length = Int(master.dtend.timeIntervalSince(master.dtstart) / 60)
        let first = MVWallClock(master.dtstart, in: timeZone).adding(minutes: minutes)
        let times = CalendarTimeRules.editTimed(start: first, end: first.adding(minutes: length), timeZone: timeZone)
        request = EventUpdateRequest(dtstart: times.dtstart, dtend: times.dtend, scope: .all, notify: notify)
        let back = CalendarTimeRules.editTimed(
            start: MVWallClock(master.dtstart, in: timeZone), end: MVWallClock(master.dtend, in: timeZone),
            timeZone: timeZone)
        undo = .patch(
            objectId: event.objectId,
            EventUpdateRequest(dtstart: back.dtstart, dtend: back.dtend, scope: .all, notify: false))
    }

    /// New times only, as instants (an edit keeps the event's own zone), for this occurrence
    /// alone when it is one.
    static func request(_ event: EventInstance, start: Date, end: Date, timeZone: TimeZone, notify: Bool)
        -> EventUpdateRequest
    {
        let times = CalendarTimeRules.editTimed(
            start: MVWallClock(start, in: timeZone), end: MVWallClock(end, in: timeZone), timeZone: timeZone)
        return EventUpdateRequest(
            dtstart: times.dtstart, dtend: times.dtend, scope: event.recurrenceId == nil ? nil : .this,
            recurrenceId: event.recurrenceId, notify: notify)
    }
}

/// What a drop or an Undo said: the toast's words, whether it offers Undo, and whether it failed.
public struct MVCalendarMoveOutcome: Equatable, Sendable {
    public let message: String
    public let offersUndo: Bool
    public let failed: Bool

    public init(message: String, offersUndo: Bool, failed: Bool) {
        self.message = message
        self.offersUndo = offersUndo
        self.failed = failed
    }
}

/// Moving events by dragging them in a time grid. A dropped event is drawn at once where it was
/// dropped (`placed`), also while the one question is open, and saved through the calendar
/// store, whose answer then takes its place in the same turn, so the block draws once. A refused
/// or failed save puts it back where it was and says so. The last move can be undone as long as
/// nothing was mailed; the server's `mailed` is what says whether anything was.
@Observable
@MainActor
public final class MVCalendarMoveStore {
    /// Events dropped and not yet answered, drawn where they were dropped.
    public private(set) var placed: [MVEventKey: MVCalendarOccurrence] = [:]
    /// The last move, while it can still be undone.
    public private(set) var undoable: Record?

    public struct Record: Equatable, Sendable {
        public let key: MVEventKey
        public let title: String
        public let undo: MVCalendarUndo
        /// Where the event was before the move, for the words after an Undo.
        public let previousStart: Date
        public let movedStart: Date
    }

    private let store: MVCalendarStore
    private let backend: any MVCalendarMoveBackend

    public init(store: MVCalendarStore, backend: any MVCalendarMoveBackend) {
        self.store = store
        self.backend = backend
    }

    public func isSaving(_ key: MVEventKey) -> Bool { placed[key] != nil }

    /// The one question a drop of `event` at `start` asks before saving, by the rule every
    /// change of an event follows: which events of a series, whether the guests are told; `nil`
    /// when nothing needs asking. The event is drawn where it was dropped while it is open.
    public func question(for event: EventInstance, start: Date, end: Date) -> MVEventQuestion? {
        let clock = store.clock
        let rules = store.drawRules
        let own = rules.addressByCalendar[event.calendarId]
        let base = MVEventForm(event: event, timeZone: clock.timeZone, ownAddress: own)
        var form = base
        let wall = MVWallClock(start, in: clock.timeZone)
        form.setStart(day: wall.day, minute: wall.minuteOfDay)
        let asked = MVEventQuestion.forChange(
            event: event, form: form, base: base, organizedBySelf: rules.organizedBySelf(event), from: own,
            clock: clock, now: store.now)
        if asked != nil {
            placed[event.id] = MVCalendarOccurrence(key: event.id, start: start, end: end, allDay: false)
        }
        return asked
    }

    /// Cancel on the question: the event goes back where it was, nothing is sent.
    public func withdraw(_ key: MVEventKey) {
        placed[key] = nil
    }

    /// The drop's question answered: the guests are mailed only when the question showed its mail
    /// switch and it was on (a question about the series alone mails nobody), and every event
    /// moves when the change reaches them all.
    public func move(
        _ event: EventInstance, start: Date, end: Date, answering question: MVEventQuestion, mail: Bool,
        wholeSeries: Bool
    ) async -> MVCalendarMoveOutcome {
        await move(
            event, start: start, end: end, mail: question.notify(mail: mail),
            wholeSeries: question.forcesWholeSeries || wholeSeries)
    }

    /// Saves `event` at its new times; it is drawn there until the answer arrives. `mail` and
    /// `wholeSeries` are the question's answer; without a question a move mails nobody and moves
    /// the one event.
    public func move(
        _ event: EventInstance, start: Date, end: Date, mail: Bool = false, wholeSeries: Bool = false
    ) async -> MVCalendarMoveOutcome {
        let key = event.id
        let clock = store.clock
        let title = MVCalendarListBuilder.title(event.summary)
        placed[key] = MVCalendarOccurrence(key: key, start: start, end: end, allDay: false)
        undoable = nil
        do {
            let plan: MVCalendarMovePlan
            if wholeSeries, event.isRecurring, event.recurrenceId != nil {
                let master = try await store.fetch(objectId: event.objectId, recurrenceId: nil)
                plan = MVCalendarMovePlan(
                    series: event, master: master, start: start, timeZone: clock.timeZone, notify: mail)
            } else {
                plan = MVCalendarMovePlan(event, start: start, end: end, timeZone: clock.timeZone, notify: mail)
            }
            let answer = try await store.update(key, objectId: plan.objectId, plan.request)
            await show(answer, for: plan.request)
            placed[key] = nil
            let told = answer.mailed?.count ?? 0
            let at = Self.when(start, from: event.dtstart, clock: clock)
            guard told == 0 else {
                return MVCalendarMoveOutcome(
                    message: "\(title) moved to \(at), \(told == 1 ? "1 guest" : "\(told) guests") told",
                    offersUndo: false, failed: false)
            }
            undoable = Record(key: key, title: title, undo: plan.undo, previousStart: event.dtstart, movedStart: start)
            return MVCalendarMoveOutcome(message: "\(title) moved to \(at)", offersUndo: true, failed: false)
        } catch {
            placed[key] = nil
            let stays = Self.when(event.dtstart, from: event.dtstart, clock: clock)
            return MVCalendarMoveOutcome(
                message: "\(title) was not moved: \(Self.reason(error)) It stays at \(stays).", offersUndo: false,
                failed: true)
        }
    }

    /// Puts the last move back: through the server's revert for an occurrence that followed its
    /// series, else by writing its previous times.
    public func undo() async -> MVCalendarMoveOutcome? {
        guard let record = undoable else { return nil }
        undoable = nil
        let clock = store.clock
        do {
            switch record.undo {
            case .revert(let objectId, let recurrenceId):
                let answer = try await backend.revertOccurrence(
                    objectId: objectId, recurrenceId: recurrenceId, notify: false)
                store.take(answer)
            case .patch(let objectId, let request):
                let answer = try await store.update(record.key, objectId: objectId, request)
                await show(answer, for: request)
            }
            return MVCalendarMoveOutcome(
                message:
                    "\(record.title) is back at \(Self.when(record.previousStart, from: record.movedStart, clock: clock))",
                offersUndo: false, failed: false)
        } catch {
            let stays = Self.when(record.movedStart, from: record.movedStart, clock: clock)
            return MVCalendarMoveOutcome(
                message: "\(record.title) was not moved back: \(Self.reason(error)) It stays at \(stays).",
                offersUndo: false, failed: true)
        }
    }

    /// The store reads the months of a series again after a write; one occurrence's answer is
    /// drawn at once instead, and for a whole series the reads are waited for, so the block never
    /// shows its old place in between.
    private func show(_ answer: EventInstance, for request: EventUpdateRequest) async {
        if request.scope == .all {
            await store.settle()
        } else {
            store.take(answer)
        }
    }

    /// The toast that offered Undo is gone: the move stays.
    public func forgetUndo() {
        undoable = nil
    }

    /// "16:45", or "Wed 23 Dec, 16:45" when the day is not the one it is compared with.
    static func when(_ date: Date, from other: Date, clock: MVCalendarClock) -> String {
        let wall = MVWallClock(date, in: clock.timeZone)
        let time = clock.time(minuteOfDay: wall.minuteOfDay)
        guard wall.day != MVWallClock(other, in: clock.timeZone).day else { return time }
        let month = String(clock.monthName(wall.day.calendarMonth).prefix(3))
        return "\(clock.shortWeekday(wall.day)) \(wall.day.day) \(month), \(time)"
    }

    /// The reason as a sentence of its own, ending in a full stop.
    static func reason(_ error: Error) -> String {
        if error.mvIsServerUnreachable { return "there is no connection." }
        let message = error.mvUserMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        return message.hasSuffix(".") ? message : message + "."
    }
}
