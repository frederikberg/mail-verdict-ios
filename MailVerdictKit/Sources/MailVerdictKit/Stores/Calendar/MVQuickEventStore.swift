import Foundation
import Observation

/// What the person picked in the quick sheet's chips rather than typed: each wins over the line
/// for its kind until a newer reading of that kind is typed.
public struct MVQuickEventChoices: Codable, Equatable, Sendable {
    public var day: MVCalendarDay?
    /// A time picked; `nil` leaves the line's.
    public var minute: Int?
    /// "All day" picked: no time, whatever the line says.
    public var allDay = false
    public var lengthMinutes: Int?
    public var calendarId: UUID?
    /// `nil` keeps the calendar's default.
    public var reminders: [MVEventForm.Reminder]?
    /// A repeat rule picked (`rrule` `nil` inside: "Never").
    public var repeatPicked = false
    public var rrule: String?
    public var guests: [MVEventForm.Guest] = []

    public init() {}
}

/// The quick sheet: one typed line read into an event, every value it understood shown before
/// saving with a way to take it back, chips for what the line did not say, Return to add and stay
/// for the next one. The line is kept as a draft through everything (the sheet closed, the app
/// killed, no connection, a refusal) and emptied only once the server accepted the event or it was
/// queued on the phone.
@Observable
@MainActor
public final class MVQuickEventStore {

    /// Where the sheet was opened from, which fills what the line does not say.
    public struct Context: Equatable, Sendable {
        /// The day selected in the calendar (or pressed), `nil` for today.
        public var day: MVCalendarDay?
        /// A time pressed in a grid.
        public var minute: Int?
        /// "New event with Lena": her name in the line, no invitation unless asked for.
        public var person: MVEventForm.Guest?
        /// The line it opens with, from outside the calendar: a mail's subject.
        public var title: String?
        /// The mail the event is made from, sent with it as its source.
        public var sourceMessageId: UUID?

        public init(
            day: MVCalendarDay? = nil, minute: Int? = nil, person: MVEventForm.Guest? = nil, title: String? = nil,
            sourceMessageId: UUID? = nil
        ) {
            self.day = day
            self.minute = minute
            self.person = person
            self.title = title
            self.sourceMessageId = sourceMessageId
        }

        /// What the quick sheet opens with from a person's page or a mail. A person without an
        /// address is named in the line and cannot be invited.
        public init(_ request: MVNewEventRequest) {
            let person = request.personEmail.map { MVEventForm.Guest(email: $0, name: request.personName) }
            let named = request.personName.flatMap { name -> String? in
                guard person == nil else { return nil }
                return name.split(separator: " ").first.map { "with \($0)" }
            }
            self.init(person: person, title: request.title ?? named, sourceMessageId: request.sourceMessageId)
        }

        /// Opened by + alone: a kept draft comes back into the line.
        public var isPlain: Bool { minute == nil && person == nil && title == nil && sourceMessageId == nil }
    }

    public enum Chip: String, CaseIterable, Sendable {
        case day, time, length, calendar, reminder, repeatRule, guests, more
    }

    public struct ChipState: Equatable, Sendable, Identifiable {
        public let chip: Chip
        public let text: String
        /// Tinted: the value was typed or picked, not a default.
        public let isSet: Bool
        /// The length of an event without a time: it waits for one.
        public let isDimmed: Bool
        /// The day came from the calendar and is not today: worth a second look.
        public let isAmber: Bool
        public let colorHex: String?
        public var id: Chip { chip }
    }

    /// A piece of the preview; one read from the line carries the text the x takes back.
    public struct PreviewPart: Equatable, Sendable {
        /// What the piece is, which decides its symbol: a pin for a place, the repeat symbol for a
        /// rule, the calendar's own colour for a calendar.
        public enum Kind: Equatable, Sendable {
            case when, place, repeatRule
            case calendar(colorHex: String?)
        }

        public let text: String
        public let takeBack: String?
        public let isQuiet: Bool
        public let kind: Kind

        init(_ text: String, takeBack: String? = nil, isQuiet: Bool = false, kind: Kind = .when) {
            self.text = text
            self.takeBack = takeBack
            self.isQuiet = isQuiet
            self.kind = kind
        }
    }

    public struct Preview: Equatable, Sendable {
        public let title: String
        public let colorHex: String?
        public let when: [PreviewPart]
        public let extra: [PreviewPart]
        /// "Lena Hofmann gets no invitation", with Invite beside it.
        public let uninvited: String?
        public let guests: String?
    }

    /// The confirmation after a Return, with Undo for as long as it stands in the sheet (and
    /// for `MVToast.undoSeconds` from the add as a toast once the sheet is closed).
    public struct Added: Equatable, Sendable {
        public let message: String
        public let key: MVEventKey?
        public let objectId: UUID?
        public let queuedUid: String?
        /// What an add kept on this phone says once the server has it: "Added: Lunch, Fri 25 Dec,
        /// 12:30 PM".
        let deliveredMessage: String?
        /// Nothing that mailed someone can be undone.
        public let canUndo: Bool
        /// When the add happened: the toast after the sheet closes counts its Undo from here.
        public let at: Date
        /// Everything the event was made from (the words, what was taken back, the chips' picks),
        /// which Undo puts back.
        let draft: MVQuickEventDraft
    }

    public private(set) var line = ""
    public private(set) var takenBack: [String] = []
    public private(set) var choices = MVQuickEventChoices()
    public private(set) var context: Context
    public private(set) var readAt: Date
    public var activeChip: Chip?
    /// Return was pressed with no title: the placeholder says so.
    public private(set) var titleMissing = false
    /// What happened to the input when it was not added.
    public private(set) var notice: String?
    public private(set) var added: Added?
    public private(set) var question: MVEventQuestion?
    public private(set) var isAdding = false
    public private(set) var isOpen = false
    /// A draft set aside when the sheet opened with another context: "Earlier draft: …, Use".
    public var earlierDraft: MVQuickEventDraft? { earlier.first }
    /// The earlier draft just put away with its x, which Undo brings back.
    public private(set) var dismissedEarlier: MVQuickEventDraft?

    private let calendarStore: MVCalendarStore
    private let drafts: any MVEventDraftStorage
    private let clockSource: @Sendable () -> Date
    private let draftDelay: Duration
    private var earlier: [MVQuickEventDraft] = []
    private var draftTask: Task<Void, Never>?

    public init(
        context: Context, calendarStore: MVCalendarStore, drafts: any MVEventDraftStorage,
        now: @escaping @Sendable () -> Date = { Date() }, draftDelay: Duration = .milliseconds(300)
    ) {
        self.context = context
        self.calendarStore = calendarStore
        self.drafts = drafts
        clockSource = now
        self.draftDelay = draftDelay
        readAt = now()
    }

    private var clock: MVCalendarClock { calendarStore.clock }
    private var now: Date { clockSource() }
    private var today: MVCalendarDay { MVWallClock(now, in: clock.timeZone).day }

    // MARK: - Opening

    /// Fills the sheet: a kept draft back in the line when opened plainly; with a context, the
    /// context's values, and a kept draft offered in one line instead of thrown away. The line
    /// takes typing while this reads (the keyboard is up at once): what was typed meanwhile stays,
    /// and a kept draft arriving after it is offered in the same way.
    public func open() async {
        await calendarStore.load()
        var stored = await drafts.loadQuick()
        earlier = stored.earlier
        let typedMeanwhile = !line.isEmpty
        if let current = stored.current {
            if context.isPlain, !typedMeanwhile {
                restore(current)
            } else {
                earlier.insert(current, at: 0)
                stored.current = nil
                await drafts.saveQuick(MVQuickEventDrafts(current: nil, earlier: earlier))
            }
        }
        if line.isEmpty {
            applyContext()
        }
        isOpen = true
        // Drafts are written only once the sheet is open, so what was typed before is written now.
        if typedMeanwhile { scheduleDraft() }
    }

    private func applyContext() {
        if let minute = context.minute { choices.minute = minute }
        if let person = context.person {
            let first = person.shown.split(separator: " ").first.map(String.init) ?? person.shown
            line = "with \(first)"
        }
        if let title = context.title { line = line.isEmpty ? title : "\(title) \(line)" }
    }

    private func restore(_ draft: MVQuickEventDraft) {
        line = draft.line
        takenBack = draft.takenBack
        choices = draft.choices
        context.day = draft.contextDay
        readAt = draft.readAt
    }

    /// "Use" on the earlier draft: it comes into the line, and what the line held takes its place.
    public func useEarlierDraft() {
        guard !earlier.isEmpty else { return }
        let chosen = earlier.removeFirst()
        if let current = currentDraft { earlier.insert(current, at: 0) }
        restore(chosen)
        notice = nil
        titleMissing = false
        dismissedEarlier = nil
        scheduleDraft()
    }

    /// The x on the earlier draft: put away, with Undo in its place until the next one.
    public func dismissEarlierDraft() {
        guard !earlier.isEmpty else { return }
        dismissedEarlier = earlier.removeFirst()
        scheduleDraft()
    }

    public func undoDismissEarlier() {
        guard let dismissedEarlier else { return }
        earlier.insert(dismissedEarlier, at: 0)
        self.dismissedEarlier = nil
        scheduleDraft()
    }

    // MARK: - Typing

    public func setLine(_ text: String) {
        guard text != line else { return }
        if line.isEmpty { readAt = now }
        line = text
        titleMissing = false
        notice = nil
        // A text leaves the taken-back list once the line no longer holds it: typing the word
        // again asks again.
        let lower = text.lowercased()
        takenBack.removeAll { !lower.contains($0.lowercased()) }
        if text.trimmingCharacters(in: .whitespaces).isEmpty { takenBack = [] }
        // A reading typed after a chip was picked is the newer of the two and wins.
        let kinds = Set(result.readings.map(\.kind))
        if kinds.contains(.day) { choices.day = nil }
        if kinds.contains(.time) {
            choices.minute = nil
            choices.allDay = false
        }
        if kinds.contains(.duration) { choices.lengthMinutes = nil }
        if kinds.contains(.calendar) { choices.calendarId = nil }
        if kinds.contains(.repeat) { choices.repeatPicked = false }
        scheduleDraft()
    }

    /// The x beside a value in the preview: the words go back to being title text.
    public func takeBack(_ text: String) {
        guard !takenBack.contains(where: { $0.lowercased() == text.lowercased() }) else { return }
        takenBack.append(text)
        scheduleDraft()
    }

    /// What the parser is told "now" is: words like "tomorrow" in a kept draft are read on the
    /// day the line began.
    private var readingNow: Date {
        MVWallClock(readAt, in: clock.timeZone).day == today ? now : readAt
    }

    private var defaults: MVNewEventDefaults { calendarStore.newEventDefaults }

    /// The line read now.
    public var result: EventLineResult {
        let context = EventLineContext(
            now: readingNow, timeZone: clock.timeZone, selectedDay: choices.day ?? self.context.day,
            defaultDurationMinutes: defaults.lengthMinutes,
            calendars: calendarStore.writableCalendars.map {
                EventLineContext.CalendarName(id: $0.id.uuidString, name: $0.displayName)
            })
        return EventLineParser.parse(line, context: context, takenBack: takenBack)
    }

    /// The text of the line a reading covers.
    public func text(of reading: EventLineReading) -> String {
        let utf16 = Array(line.utf16)
        guard reading.range.lowerBound >= 0, reading.range.upperBound <= utf16.count else { return "" }
        return String(decoding: utf16[reading.range], as: UTF16.self)
    }

    // MARK: - Chips

    /// A chip pressed: its picker shows, or hides when it already did. The time wheel opened on
    /// an all-day event shows 09:00, and what it shows is the time: the event is timed from that
    /// moment, and "All day" above the wheel is the way back.
    public func toggleChip(_ chip: Chip) {
        if activeChip == chip {
            activeChip = nil
            return
        }
        activeChip = chip
        if chip == .time, form.allDay { pickTime(minute: timeWheelMinute) }
    }

    /// Where the time wheel stands: the event's start, or 09:00 for an all-day event.
    public var timeWheelMinute: Int { form.allDay ? 9 * 60 : form.startMinute }

    /// A chip's choice replaces what the line said for that kind: the words are taken out of the
    /// line, so the line and the preview never disagree.
    private func removeReadings(_ kinds: Set<EventLineReading.Kind>) {
        let ranges = result.readings.filter { kinds.contains($0.kind) }.map(\.range).sorted {
            $0.lowerBound > $1.lowerBound
        }
        guard !ranges.isEmpty else { return }
        var utf16 = Array(line.utf16)
        for range in ranges where range.upperBound <= utf16.count { utf16.removeSubrange(range) }
        line = String(decoding: utf16, as: UTF16.self)
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }

    public func pickDay(_ day: MVCalendarDay) {
        removeReadings([.day])
        choices.day = day
        changedByChip()
    }

    public func pickTime(minute: Int) {
        removeReadings([.time])
        choices.minute = minute
        choices.allDay = false
        changedByChip()
    }

    public func pickAllDay() {
        removeReadings([.time])
        choices.minute = nil
        choices.allDay = true
        changedByChip()
    }

    public func pickLength(minutes: Int) {
        removeReadings([.duration])
        choices.lengthMinutes = minutes
        changedByChip()
    }

    public func pickCalendar(_ id: UUID) {
        removeReadings([.calendar])
        choices.calendarId = id
        changedByChip()
    }

    public func pickReminders(_ reminders: [MVEventForm.Reminder]) {
        choices.reminders = reminders
        changedByChip()
    }

    public func pickRepeat(_ rrule: String?) {
        removeReadings([.repeat])
        choices.repeatPicked = true
        choices.rrule = rrule
        changedByChip()
    }

    public func setGuests(_ guests: [MVEventForm.Guest]) {
        choices.guests = guests
        changedByChip()
    }

    /// "Invite" beside "Lena Hofmann gets no invitation": only this makes her a guest.
    public func invitePerson() {
        guard let person = context.person, !choices.guests.contains(where: { $0.id == person.id }) else { return }
        choices.guests.append(person)
        changedByChip()
    }

    private func changedByChip() {
        notice = nil
        titleMissing = false
        if line.isEmpty { readAt = now }
        scheduleDraft()
    }

    // MARK: - The event that will be saved

    /// Under the preview: what keeps the reminders the event will get from showing on this phone.
    public func reminderLine(_ obstacle: MVReminderObstacle?) -> MVEventPage.ObstacleLine? {
        let form = self.form
        return MVEventPage.reminderLine(obstacle, calendar: calendar, count: form.reminders.count, inSheet: true)
    }

    /// Everything merged: the line's readings, the chips' choices, the context and the defaults.
    public var form: MVEventForm {
        let result = self.result
        var allDay: Bool
        var first: MVCalendarDay
        var last: MVCalendarDay
        var start = MVWallClock(day: today, minutes: 9 * 60)
        var length = defaults.lengthMinutes
        switch result.when {
        case .allDay(let from, let to):
            allDay = true
            first = from
            last = to
        case .timed(let from, let to):
            allDay = false
            first = from.day
            last = to.day
            start = from
            length = Self.minutes(from: from, to: to)
        }
        if choices.allDay, !allDay {
            allDay = true
            last = first
        }
        if let minute = choices.minute {
            if allDay { length = choices.lengthMinutes ?? result.durationMinutes ?? defaults.lengthMinutes }
            allDay = false
            start = MVWallClock(day: first, minutes: minute)
        }
        if !allDay, let chosen = choices.lengthMinutes { length = chosen }
        let calendar = self.calendar
        var form = MVEventForm(
            title: result.title, allDay: allDay, startDay: first, startMinute: allDay ? 9 * 60 : start.minuteOfDay,
            endDay: last, endMinute: 10 * 60, calendarId: calendar?.id, place: result.place ?? "",
            guests: choices.guests)
        if !allDay {
            let end = start.adding(minutes: max(length, 0))
            form.setEnd(day: end.day, minute: end.minuteOfDay)
        }
        form.rrule =
            choices.repeatPicked
            ? choices.rrule : result.repeatRule?.rrule(allDay: allDay, timeZone: clock.timeZone)
        form.reminders = choices.reminders ?? defaults.reminders(calendar: calendar, allDay: allDay)
        return form
    }

    private static func minutes(from: MVWallClock, to: MVWallClock) -> Int {
        to.day.days(since: from.day) * 1440 + to.minuteOfDay - from.minuteOfDay
    }

    /// A length typed or picked while the event has no time: kept for the moment one is set.
    private var waitingLength: Int? {
        guard form.allDay, !choices.allDay || choices.lengthMinutes != nil else { return nil }
        return choices.lengthMinutes ?? result.durationMinutes
    }

    public var calendar: MVCalendar? {
        if let chosen = defaults.calendar(choices.calendarId) { return chosen }
        if let typed = result.calendarId.flatMap(UUID.init(uuidString:)), let found = defaults.calendar(typed) {
            return found
        }
        return defaults.calendar
    }

    /// The day the sheet adds to when nothing else is said: the day selected when it opened.
    public var defaultDay: MVCalendarDay { context.day ?? today }

    /// "New event", "New event on Tue 22 Dec", "Give it a title".
    public var placeholder: String {
        if titleMissing { return "Give it a title" }
        return defaultDay == today ? "New event" : "New event on \(MVEventPage.shortDay(defaultDay, today: today))"
    }

    public var chips: [ChipState] {
        let result = self.result
        let form = self.form
        let kinds = Set(result.readings.map(\.kind))
        let dayIsSet = kinds.contains(.day) || choices.day != nil
        var states = [
            ChipState(
                chip: .day, text: MVEventPage.shortDay(form.startDay, today: today), isSet: dayIsSet, isDimmed: false,
                isAmber: !dayIsSet && form.startDay != today, colorHex: nil),
            ChipState(
                chip: .time, text: form.allDay ? "All day" : clock.time(minuteOfDay: form.startMinute),
                isSet: kinds.contains(.time) || choices.minute != nil || choices.allDay, isDimmed: false,
                isAmber: false,
                colorHex: nil),
        ]
        let waiting = waitingLength
        let lengthText: String
        if form.allDay {
            lengthText = waiting.map(Self.lengthText) ?? "Length"
        } else {
            lengthText = Self.lengthText(form.lengthMinutes)
        }
        states.append(
            ChipState(
                chip: .length, text: lengthText, isSet: kinds.contains(.duration) || choices.lengthMinutes != nil,
                isDimmed: form.allDay, isAmber: false, colorHex: nil))
        let calendar = self.calendar
        states.append(
            ChipState(
                chip: .calendar, text: calendar?.displayName ?? "Calendar",
                isSet: kinds.contains(.calendar) || choices.calendarId != nil, isDimmed: false, isAmber: false,
                colorHex: calendar.map(CalendarColor.resolve)))
        states.append(
            ChipState(
                chip: .reminder, text: reminderChipText(form), isSet: choices.reminders != nil, isDimmed: false,
                isAmber: false, colorHex: nil))
        states.append(
            ChipState(
                chip: .repeatRule, text: form.rrule == nil ? "Repeat" : form.repeatText(timeZone: clock.timeZone),
                isSet: form.rrule != nil, isDimmed: false, isAmber: false, colorHex: nil))
        states.append(
            ChipState(
                chip: .guests,
                text: form.guests.isEmpty
                    ? "Guests" : form.guests.count == 1 ? form.guests[0].shown : "\(form.guests.count) guests",
                isSet: !form.guests.isEmpty, isDimmed: false, isAmber: false, colorHex: nil))
        states.append(
            ChipState(chip: .more, text: "More", isSet: false, isDimmed: false, isAmber: false, colorHex: nil))
        return states
    }

    private func reminderChipText(_ form: MVEventForm) -> String {
        guard let first = form.reminders.first else { return "No reminder" }
        let text = MVReminderPresets.text(first, allDay: form.allDay, clock: clock, today: today)
        return form.reminders.count > 1 ? "\(text) +\(form.reminders.count - 1)" : text
    }

    /// "1 h", "45 min", "1 h 30 min".
    public static func lengthText(_ minutes: Int) -> String {
        MVCalendarRelativeText.duration(minutes: minutes)
    }

    /// The event that will be saved, as the preview shows it before anything is saved.
    public var preview: Preview? {
        let result = self.result
        let form = self.form
        guard !line.trimmingCharacters(in: .whitespaces).isEmpty || !choices.guests.isEmpty else { return nil }
        let readings = Dictionary(
            result.readings.map { ($0.kind, text(of: $0)) }, uniquingKeysWith: { _, last in last })
        let dayText =
            form.startDay == today
            ? "Today, \(MVEventPage.shortDay(form.startDay, today: today))"
            : form.startDay == today.adding(days: 1)
                ? "Tomorrow, \(MVEventPage.shortDay(form.startDay, today: today))"
                : MVEventPage.shortDay(form.startDay, today: today)
        var when = [PreviewPart(dayText, takeBack: readings[.day])]
        if form.allDay {
            if form.endDay > form.startDay {
                when.append(PreviewPart("to \(MVEventPage.shortDay(form.endDay, today: today))"))
            }
            if let waiting = waitingLength {
                when.append(
                    PreviewPart(
                        "all-day · \(Self.lengthText(waiting)) once a time is set", takeBack: readings[.duration]))
            } else {
                when.append(PreviewPart("all-day"))
            }
        } else {
            // The range already says the length; it gets a part of its own only while it waits
            // for a time (above).
            let range = "\(clock.time(minuteOfDay: form.startMinute)) – \(clock.time(minuteOfDay: form.endMinute))"
            when.append(PreviewPart(range, takeBack: readings[.time]))
            if result.earlierToday, choices.minute == nil { when.append(PreviewPart("earlier today", isQuiet: true)) }
        }
        var extra: [PreviewPart] = []
        if !form.place.isEmpty { extra.append(PreviewPart(form.place, takeBack: readings[.place], kind: .place)) }
        if form.rrule != nil {
            extra.append(
                PreviewPart(
                    form.repeatText(timeZone: clock.timeZone), takeBack: readings[.repeat], kind: .repeatRule))
        }
        if let typed = readings[.calendar], let calendar {
            extra.append(
                PreviewPart(
                    calendar.displayName, takeBack: typed, kind: .calendar(colorHex: CalendarColor.resolve(calendar))))
        }
        var uninvited: String?
        if let person = context.person, !form.guests.contains(where: { $0.id == person.id }) {
            uninvited = "\(person.shown) is not a guest"
        }
        let title = result.title.isEmpty ? placeholder : result.title
        return Preview(
            title: title, colorHex: calendar.map(CalendarColor.resolve), when: when, extra: extra,
            uninvited: uninvited,
            guests: form.guests.isEmpty ? nil : "Invites \(MVEventQuestion.list(form.guests.map(\.shown)))")
    }

    /// Everything so far, for "More": the full form opens with it, and with the mail the sheet
    /// was opened from.
    public var prefill: MVEventForm {
        var carried = form
        carried.sourceMessageId = context.sourceMessageId
        return carried
    }

    /// The Add button beside the line: off while there is no title or an add is on its way.
    public var canAdd: Bool { !isAdding && question == nil && !form.trimmedTitle.isEmpty }

    // MARK: - Adding

    /// Return: adds the event and stays for the next one. An empty title adds nothing; guests ask
    /// first whether to send the invitations.
    public func add() async {
        guard !isAdding, question == nil else { return }
        let form = self.form
        guard !form.trimmedTitle.isEmpty else {
            titleMissing = true
            return
        }
        guard form.calendarId != nil else {
            notice = "There is no calendar this phone can add to."
            return
        }
        if let asked = MVEventQuestion.forNew(guests: form.guests, from: invitationsFrom(form)) {
            question = asked
            return
        }
        await commit(form, notify: false)
    }

    /// The address invitations would go from: the one linked to the chosen calendar.
    public var invitationsFrom: String? { invitationsFrom(form) }

    /// The calendars the sheet can add to.
    public var writableCalendars: [MVCalendar] { calendarStore.writableCalendars }

    private func invitationsFrom(_ form: MVEventForm) -> String? {
        form.calendarId.flatMap { calendarStore.drawRules.addressByCalendar[$0] }
    }

    public func answer(mail: Bool) async {
        guard let question else { return }
        self.question = nil
        await commit(form, notify: question.notify(mail: mail))
    }

    public func cancelQuestion() { question = nil }

    private func commit(_ form: MVEventForm, notify: Bool) async {
        isAdding = true
        defer { isAdding = false }
        let uid = UUID().uuidString.lowercased()
        guard
            let request = form.createRequest(
                timeZone: clock.timeZone, uid: uid, notify: notify, sourceMessageId: context.sourceMessageId)
        else { return }
        // What the event is made of, as it was when Return was pressed: the person may type on
        // while the add is on its way.
        let typed = line
        let typedChoices = choices
        let sent = MVQuickEventDraft(
            line: line, takenBack: takenBack, choices: choices, contextDay: context.day, readAt: readAt, savedAt: now)
        do {
            let created = try await calendarStore.create(request)
            let message = MVEventWriteMessage.added(
                form, answer: created, mailChosen: notify, clock: clock, today: today)
            added = Added(
                message: message, key: created.id, objectId: created.objectId, queuedUid: nil, deliveredMessage: nil,
                canUndo: MVEventWriteMessage.addedCanUndo(created), at: now, draft: sent)
            calendarStore.reveal(created.id, on: form.startDay)
        } catch let error where error.mvIsServerUnreachable {
            guard form.guests.isEmpty else {
                notice = MVEventWriteMessage.guestsNeedConnection
                await writeDraft()
                return
            }
            let times = form.instants(timeZone: clock.timeZone)
            await calendarStore.enqueue(
                MVQueuedEvent(
                    uid: uid, calendarId: request.calendarId, summary: request.summary,
                    times: form.createTimes(timeZone: clock.timeZone), allDay: form.allDay, start: times.start,
                    end: times.end, location: request.location, rrule: request.rrule,
                    reminderOffsets: form.reminders.compactMap(\.offsetMinutes), createdAt: now))
            added = Added(
                message: MVEventWriteMessage.queued(form, clock: clock, today: today), key: nil, objectId: nil,
                queuedUid: uid,
                deliveredMessage:
                    "Added: \(form.trimmedTitle), \(MVEventWriteMessage.addedWhen(form, clock: clock, today: today))",
                canUndo: true, at: now, draft: sent)
            if let queued = calendarStore.queued(uid: uid) { calendarStore.reveal(queued.key, on: form.startDay) }
        } catch {
            notice = "Not added: \(error.mvUserMessage). What you typed is kept."
            await writeDraft()
            return
        }
        if let calendarId = form.calendarId { calendarStore.calendarPicked(calendarId) }
        // The next line starts on the day just used: three things for tomorrow name the day once.
        context.day = form.startDay
        clearLine(sent: typed, choices: typedChoices)
        await writeDraft()
    }

    /// The line empties for the next event; the day of the last add is its default.
    /// Anything typed after `sent` was taken (while the add was on its way) stays in the line:
    /// what followed the sent words when they still begin the line, else the whole line.
    private func clearLine(sent: String? = nil, choices sentChoices: MVQuickEventChoices? = nil) {
        if let sent, line != sent {
            if line.hasPrefix(sent) {
                line = String(line.dropFirst(sent.count)).trimmingCharacters(in: .whitespaces)
            }
            takenBack.removeAll { !line.lowercased().contains($0.lowercased()) }
            if choices == sentChoices { choices = MVQuickEventChoices() }
        } else {
            line = ""
            takenBack = []
            choices = MVQuickEventChoices()
        }
        titleMissing = false
        notice = nil
        question = nil
        readAt = now
    }

    /// The full form saved what "More" carried over: the line's work is done, and what the form
    /// says of it is the last word, so an earlier add's Undo is not offered again on closing.
    public func formSaved() async {
        clearLine()
        added = nil
        await writeDraft()
    }

    /// The full form opened by "More" was discarded: the line it carried is thrown away with it,
    /// its draft too, as the form's question said (`formDiscardText`). An earlier add keeps its Undo.
    public func formDiscarded() async {
        clearLine()
        await writeDraft()
    }

    /// What the full form's discard question says when "More" opened it.
    public nonisolated static let formDiscardText =
        "What you typed here and the line in the quick sheet are thrown away."
    /// What it says otherwise.
    public nonisolated static let discardText = "What you typed here is not saved."

    /// The confirmation's words. An add kept on this phone says so only while it waits: once the
    /// queue has sent it, the line says it was added, as an add online does.
    public var addedMessage: String? {
        guard let added else { return nil }
        if let delivered = added.deliveredMessage, deliveredEvent(added) != nil { return delivered }
        return added.message
    }

    /// The server's copy of an add that waited on this phone, once the queue has sent it.
    private func deliveredEvent(_ added: Added) -> EventInstance? {
        guard let uid = added.queuedUid, calendarStore.queued(uid: uid) == nil else { return nil }
        return calendarStore.event(uid: uid)
    }

    /// Whether the confirmation in the sheet offers Undo: as long as it stands, unless the add
    /// mailed someone.
    public var canUndo: Bool { added?.canUndo ?? false }

    /// Takes the last added event back: removes it (no one was mailed, so no one is told) and
    /// puts back what it was made of: in the line when the line is empty, else as the earlier
    /// draft offered above it.
    public func undo() async {
        guard let added, added.canUndo else { return }
        self.added = nil
        do {
            if let delivered = deliveredEvent(added) {
                // Sent by the queue meanwhile: the server's copy is what Undo takes back.
                try await calendarStore.delete(
                    delivered.id, objectId: delivered.objectId, EventDeleteRequest(notify: false))
            } else if let uid = added.queuedUid {
                await calendarStore.discardQueued(uid: uid)
            } else if let key = added.key, let objectId = added.objectId {
                try await calendarStore.delete(key, objectId: objectId, EventDeleteRequest(notify: false))
            }
            if line.isEmpty, choices == MVQuickEventChoices() {
                restore(added.draft)
            } else {
                earlier.insert(added.draft, at: 0)
            }
            scheduleDraft()
        } catch {
            notice = "Could not undo: \(error.mvUserMessage). The event stays in the calendar."
        }
    }

    /// The confirmation's time is over.
    public func dismissAdded() { added = nil }

    // MARK: - The draft

    /// What is kept of the sheet: its words, or the guests picked. A sheet closed with neither
    /// keeps nothing, so a time a pressed slot put in its chips never comes back with the next +.
    private var currentDraft: MVQuickEventDraft? {
        guard !line.trimmingCharacters(in: .whitespaces).isEmpty || !choices.guests.isEmpty else { return nil }
        // A sheet opened for a person holds only her name until something is typed.
        if let person = context.person, choices == MVQuickEventChoices(),
            line == "with \(person.shown.split(separator: " ").first.map(String.init) ?? person.shown)"
        {
            return nil
        }
        return MVQuickEventDraft(
            line: line, takenBack: takenBack, choices: choices, contextDay: context.day, readAt: readAt,
            savedAt: now)
    }

    private func scheduleDraft() {
        draftTask?.cancel()
        draftTask = Task { @MainActor [weak self, draftDelay] in
            try? await Task.sleep(for: draftDelay)
            guard !Task.isCancelled, let self else { return }
            await self.writeDraft()
        }
    }

    /// Writes the draft now: the sheet is closing or the app leaving the screen.
    public func flushDraft() async {
        draftTask?.cancel()
        draftTask = nil
        await writeDraft()
    }

    private func writeDraft() async {
        guard isOpen else { return }
        await drafts.saveQuick(MVQuickEventDrafts(current: currentDraft, earlier: earlier))
    }
}
