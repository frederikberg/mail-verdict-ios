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
/// the one question (`MVCalendarMoveStore.question`). A timed event shorter than a day lifts from
/// either of its parts when it runs past midnight, so whatever was dragged there can be dragged
/// back.
public enum MVCalendarLift: Equatable, Sendable {
    case lift
    case refuse(String)

    public static let needsConnection = "Moving needs a connection"
    /// Said with the same shake when an all-day pill is long-pressed: it does not lift.
    public static let allDay = "All-day events are moved from their page"

    public static func decide(
        _ entry: MVCalendarDayEntry, event: EventInstance?, isQueued: Bool, isSaving: Bool, rules: MVCalendarDrawRules,
        reachability: MVReachability = .online
    ) -> MVCalendarLift {
        if isQueued { return .refuse("It can be moved once it is saved") }
        guard let event else { return .refuse("This event is no longer here") }
        if isSaving { return .refuse("\(MVCalendarListBuilder.title(event.summary)) is still being saved") }
        if event.readOnly { return .refuse("This calendar is read-only") }
        if !rules.organizedBySelf(event) { return .refuse("Only the organizer can move this") }
        if event.allDay || (entry.firstDay != entry.lastDay && event.dtend.timeIntervalSince(event.dtstart) >= 86_400) {
            return .refuse(
                "Events over a whole day or several days cannot be moved by dragging. Open one to change its time.")
        }
        // Refused at the lift, not after the drag: the drop could not be saved.
        if !reachability.acceptsChanges { return .refuse(needsConnection) }
        return .lift
    }
}

/// Where a lifted event lands while the finger moves: its start snaps to the quarter hour under
/// the finger, keeping the event's length, and the finger keeps holding the event where it took
/// it, so a press near the bottom of a long block does not make the block jump up under the
/// finger. An event that fitted in one day keeps fitting in the day under the finger (it can
/// start no later than its length before midnight), so a drop never makes it one that runs into
/// the next day; one that already ran past midnight may start up to 23:45 and stays touching
/// that day.
public struct MVCalendarDrag: Equatable, Sendable {
    public static let stepMinutes = 15

    public let key: MVEventKey
    public let start: Date
    public let end: Date
    /// Minutes from the event's start to where the finger took it.
    let grabMinutes: Int
    let originalStart: MVWallClock
    let lengthMinutes: Int
    let crossesMidnight: Bool

    /// `day` and `minute` are where the finger pressed, in the column of `day`.
    public init(key: MVEventKey, start: Date, end: Date, day: MVCalendarDay, minute: Double, timeZone: TimeZone) {
        self.key = key
        self.start = start
        self.end = end
        originalStart = MVWallClock(start, in: timeZone)
        grabMinutes = day.days(since: originalStart.day) * 1440 + Int(minute.rounded()) - originalStart.minuteOfDay
        lengthMinutes = max(Int((end.timeIntervalSince(start) / 60).rounded()), 0)
        crossesMidnight = originalStart.minuteOfDay + lengthMinutes > 1440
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

    /// The finger over minute `minute` of `day`'s column. A finger that has not moved a whole step
    /// leaves the event where it was, also when its start is not on a quarter hour.
    public func proposal(day: MVCalendarDay, minute: Double, timeZone: TimeZone) -> Proposal {
        let step = Self.stepMinutes
        let dayStart = day.days(since: originalStart.day) * 1440
        // Minutes from the midnight the event started after.
        let wanted = Double(dayStart) + minute - Double(grabMinutes)
        let snapped = Int((wanted / Double(step)).rounded()) * step
        let originalStep = Int((Double(originalStart.minuteOfDay) / Double(step)).rounded())
        if snapped / step == originalStep {
            return Proposal(
                start: start, end: end, wallStart: originalStart,
                step: originalStart.day.dayNumber * 96 + originalStep, isUnchanged: true)
        }
        let latest =
            crossesMidnight
            ? 1440 - step : max(Int((Double(1440 - lengthMinutes) / Double(step)).rounded(.down)) * step, 0)
        let earliest = crossesMidnight ? min(-((lengthMinutes + step - 1) / step - 1) * step, 0) : 0
        let clamped = min(max(snapped - dayStart, earliest), latest) + dayStart
        let wall = MVWallClock(day: originalStart.day, minutes: clamped)
        let newStart = wall.instant(in: timeZone)
        let unchanged = clamped / step == originalStep
        return Proposal(
            start: unchanged ? start : newStart,
            end: unchanged ? end : newStart.addingTimeInterval(end.timeIntervalSince(start)),
            wallStart: unchanged ? originalStart : wall,
            step: originalStart.day.dayNumber * 96 + clamped / step,
            isUnchanged: unchanged)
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

/// What a drop or an Undo said: the toast's words, the move its Undo takes back (`nil`: no
/// Undo), and whether it failed.
public struct MVCalendarMoveOutcome: Equatable, Sendable {
    public let message: String
    public let undo: MVCalendarMoveStore.Record?
    public let failed: Bool

    public var offersUndo: Bool { undo != nil }

    public init(message: String, undo: MVCalendarMoveStore.Record? = nil, failed: Bool) {
        self.message = message
        self.undo = undo
        self.failed = failed
    }
}

/// Moving events by dragging them in a time grid. A dropped event is drawn at once where it was
/// dropped (`placed`), also while the one question is open, and saved through the calendar
/// store, whose answer then takes its place in the same turn, so the block draws once. A refused
/// or failed save puts it back where it was and says so. Each move's toast undoes that move, as
/// long as nothing was mailed (the server's `mailed` says whether anything was) and the event was
/// not moved again since.
@Observable
@MainActor
public final class MVCalendarMoveStore {
    /// Events dropped and not yet answered, drawn where they were dropped.
    public private(set) var placed: [MVEventKey: MVCalendarOccurrence] = [:]
    /// Each event's last move, while its toast can still take it back.
    public private(set) var undoable: [MVEventKey: Record] = [:]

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
        // A drop changes only the times, so its question is never the whole series' by force:
        // "Move Design review?" over the line saying where to.
        let asked = MVEventQuestion.forChange(
            event: event, form: form, base: base, organizedBySelf: rules.organizedBySelf(event), from: own,
            clock: clock, now: store.now
        )?.titled("Move \(MVCalendarListBuilder.title(event.summary))?")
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
        undoable[key] = nil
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
            let message = MVEventWriteMessage.moved(
                title, to: Self.when(start, from: event.dtstart, clock: clock), answer: answer, mailChosen: mail)
            guard (answer.mailed?.count ?? 0) == 0 else {
                return MVCalendarMoveOutcome(message: message, failed: false)
            }
            let record = Record(
                key: key, title: title, undo: plan.undo, previousStart: event.dtstart, movedStart: start)
            undoable[key] = record
            return MVCalendarMoveOutcome(message: message, undo: record, failed: false)
        } catch {
            placed[key] = nil
            let stays = Self.when(event.dtstart, from: event.dtstart, clock: clock)
            return MVCalendarMoveOutcome(
                message: "\(title) was not moved: \(Self.reason(error)) It stays at \(stays).", failed: true)
        }
    }

    /// Puts `record`'s move back: through the server's revert for an occurrence that followed its
    /// series, else by writing its previous times. A move that is no longer the event's last (it
    /// was moved again since) is not undone, and the words say so.
    public func undo(_ record: Record) async -> MVCalendarMoveOutcome {
        guard undoable[record.key] == record else {
            return MVCalendarMoveOutcome(
                message: "\(record.title) was moved again since. Open it to change its time.", failed: true)
        }
        undoable[record.key] = nil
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
                failed: false)
        } catch {
            let stays = Self.when(record.movedStart, from: record.movedStart, clock: clock)
            return MVCalendarMoveOutcome(
                message: "\(record.title) was not moved back: \(Self.reason(error)) It stays at \(stays).",
                failed: true)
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

/// Where the hours stand once a dropped event's move is made: unmoved while its end is clear of the
/// room kept at the bottom (the toast's slot and the bar); else just far enough that it is, but
/// never so far that its start leaves the top (a short window has no room for both), never back,
/// never past the end of the hours. `offset` is how far the hours are scrolled, `top` and `bottom`
/// the event's, `height` how much of the hours shows, `most` the largest offset; one unit for all.
public enum MVCalendarDropScroll {
    public static func offsetAfter(
        offset: Double, top: Double, bottom: Double, height: Double, keepClear: Double, most: Double
    ) -> Double {
        let wanted = bottom - (height - keepClear)
        guard wanted > offset else { return offset }
        return min(max(offset, min(wanted, top)), max(most, 0))
    }
}

/// When the hours scroll under a lifted event held near the top or bottom of the grid: only once
/// the finger has rested in that edge `zone` for `dwell`, moving no further than `slop` from where
/// it came to rest, so a finger that passes through the zone or aims a drop there moves nothing;
/// then each frame by up to `most`, more the deeper the finger is in the zone (at least a quarter
/// of it). Once the hours scroll they go on while the finger stays in the zone; leaving it, or a
/// new lift, starts the rest again. Lengths are in points; `step` is asked once per frame.
public struct MVCalendarAutoScroll: Sendable {
    public let zone: Double
    public let most: Double
    public let slop: Double
    public let dwell: TimeInterval

    private var restY: Double?
    private var restSince: TimeInterval = 0
    private var scrolling = false

    /// The least speed in the zone, a quarter of the most, so a finger at its inner edge still sees
    /// it move.
    static let minimumStrength = 0.25

    public init(zone: Double, most: Double, slop: Double, dwell: TimeInterval) {
        self.zone = zone
        self.most = most
        self.slop = slop
        self.dwell = dwell
    }

    /// The scroll for the frame at `now` (seconds, any steady clock) with the finger at `y` of a
    /// grid `height` high: negative up, `0` for none.
    public mutating func step(y: Double, height: Double, now: TimeInterval) -> Double {
        let depth: Double
        if y < zone {
            depth = -(zone - y) / zone
        } else if y > height - zone {
            depth = (y - height + zone) / zone
        } else {
            depth = 0
        }
        guard depth != 0 else {
            reset()
            return 0
        }
        if !scrolling {
            if restY.map({ abs(y - $0) > slop }) ?? true {
                restY = y
                restSince = now
            }
            // A hair under the dwell counts as the dwell: frame times are not exact.
            guard now - restSince >= dwell - 0.000_5 else { return 0 }
            scrolling = true
        }
        let strength = min(max(abs(depth), Self.minimumStrength), 1)
        return depth < 0 ? -most * strength : most * strength
    }

    /// The finger left the zone or let go.
    public mutating func reset() {
        restY = nil
        scrolling = false
    }
}
