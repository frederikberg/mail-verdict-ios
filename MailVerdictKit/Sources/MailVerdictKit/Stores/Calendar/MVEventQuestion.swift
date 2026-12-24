import Foundation

/// The one question asked before a save or a delete that would mail other people or touch more
/// than one event, and only then: which events of a series it applies to, whether the guests are
/// told, and a button that says the outcome. A change of only what is the person's own (their
/// reminders, Busy or Free, the calendar it sits in) asks nothing and mails nobody.
public struct MVEventQuestion: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// A new event with guests, or the first guests added to an event that had none: Save and
        /// send, Save without sending, Cancel.
        case sendInvitations
        case change
        case delete
    }

    /// Which events of a series: this occurrence or all of them.
    public struct ScopeChoice: Equatable, Sendable {
        /// "Only this event, 21 Dec".
        public let thisLabel: String
        public let allLabel: String
    }

    /// The switch that tells the guests, on unless the person turns it off.
    public struct MailPart: Equatable, Sendable {
        /// Everyone who would get a mail.
        public let count: Int
        /// "Tell the 3 guests by mail", "Tell them by mail" when the list itself changed.
        public let switchTitle: String
        /// "Mira Klein, Ben Fischer, Ada Lovelace · from sam@example.com".
        public let detail: String?
        /// When the guest list changed, who gets what: "Lena Hofmann gets an invitation", "Ben
        /// Fischer gets a cancellation", "2 guests get an update".
        public let lines: [String]
    }

    public let kind: Kind
    public let title: String
    public let message: String?
    /// What the change does, so a slip is caught before anyone is mailed: "Moves to Mon 21 Dec,
    /// 12:00 – 13:30".
    public let change: String?
    public let scope: ScopeChoice?
    /// Said in place of the scope choice when the change can only apply to every event of the
    /// series: "This changes all events of the series: …".
    public let seriesNote: String?
    public let mail: MailPart?
    /// Said in place of the mail switch when the guests cannot be told at all.
    public let mailNote: String?

    init(
        kind: Kind, title: String, message: String?, change: String? = nil, scope: ScopeChoice?,
        seriesNote: String? = nil, mail: MailPart?, mailNote: String? = nil
    ) {
        self.kind = kind
        self.title = title
        self.message = message
        self.change = change
        self.scope = scope
        self.seriesNote = seriesNote
        self.mail = mail
        self.mailNote = mailNote
    }

    public var isDestructive: Bool { kind == .delete }

    /// Nothing to choose and nobody to tell: a delete like this goes at once, with Undo instead of
    /// a question.
    public var asksNothing: Bool { scope == nil && seriesNote == nil && mail == nil && mailNote == nil }

    /// The same question under another title: a drop says what the hand just did.
    func titled(_ title: String) -> MVEventQuestion {
        MVEventQuestion(
            kind: kind, title: title, message: message, change: change, scope: scope, seriesNote: seriesNote,
            mail: mail, mailNote: mailNote)
    }

    /// The change reaches every event of the series whatever is picked.
    public var forcesWholeSeries: Bool { seriesNote != nil }

    /// What is sent as `notify`: mail only when the question offered the switch and it is on;
    /// `false` in every other case, so the server's own default (mail) never decides.
    public func notify(mail: Bool) -> Bool { self.mail != nil && mail }

    /// The button that repeats what will happen, with the switch and the scope as they are set.
    public func confirmTitle(mail mails: Bool, wholeSeries: Bool) -> String {
        let verb = kind == .delete ? "Delete" : "Save"
        if kind == .sendInvitations { return mails ? "Save and send" : "Save without sending" }
        if forcesWholeSeries {
            guard let mail else { return "Save for all events" }
            return mails ? "Save all and mail \(Self.guests(mail.count))" : "Save all without mailing"
        }
        if let mail {
            return mails ? "\(verb) and mail \(Self.guests(mail.count))" : "\(verb) without mailing"
        }
        if scope != nil {
            if kind == .delete { return wholeSeries ? "Delete all events" : "Delete this event" }
            return wholeSeries ? "Save for all events" : "Save for this event"
        }
        return kind == .delete ? "Delete event" : "Save"
    }

    static func guests(_ count: Int) -> String { count == 1 ? "1 guest" : "\(count) guests" }

    // MARK: - Which question

    /// The question before saving a new event: only when it has guests.
    public static func forNew(guests: [MVEventForm.Guest], from address: String?) -> MVEventQuestion? {
        guard !guests.isEmpty else { return nil }
        return sendInvitations(guests: guests, from: address)
    }

    private static func sendInvitations(guests: [MVEventForm.Guest], from address: String?) -> MVEventQuestion {
        let sender = address.map { " from \($0)" } ?? ""
        return MVEventQuestion(
            kind: .sendInvitations, title: "Send invitations?",
            message:
                "An invitation is mailed to \(list(guests.map(\.email)))\(sender). It is sent at once and cannot be recalled.",
            scope: nil, mail: MailPart(count: guests.count, switchTitle: "", detail: nil, lines: []))
    }

    /// The question before saving a change to `event`, or `nil` when nothing needs asking.
    /// `organizedBySelf`: the person's calendar organizes the event, so a change can mail its
    /// guests at all. A change made from one occurrence that can only apply to the whole series
    /// (its repeat rule, its guests, its calendar) always asks, and says so.
    public static func forChange(
        event: EventInstance, form: MVEventForm, base: MVEventForm, organizedBySelf: Bool, from address: String?,
        clock: MVCalendarClock, now: Date
    ) -> MVEventQuestion? {
        let fields = form.changedFields(from: base)
        guard !fields.isEmpty else { return nil }
        let occurrence = event.isRecurring && event.recurrenceId != nil
        let seriesWide = occurrence && !fields.isDisjoint(with: MVEventForm.wholeSeriesFields)
        guard seriesWide || !fields.isSubset(of: MVEventForm.ownSideFields) else { return nil }
        if organizedBySelf, base.guests.isEmpty, !form.guests.isEmpty, !seriesWide {
            return sendInvitations(guests: form.guests, from: address)
        }
        let scope = seriesWide ? nil : scopeChoice(event: event, fields: fields, clock: clock, now: now)
        let seriesNote = seriesWide ? seriesNote(fields: fields, form: form, base: base) : nil
        var mail: MailPart?
        var mailNote: String?
        let hasGuests = !(base.guests.isEmpty && form.guests.isEmpty)
        if organizedBySelf, hasGuests, !fields.isSubset(of: MVEventForm.ownSideFields) {
            if address == nil {
                mailNote = noSenderNote
            } else if fields.contains(.guests) {
                mail = changedListPart(before: base.guests, after: form.guests)
            } else {
                mail = MailPart(
                    count: form.guests.count, switchTitle: "Tell \(the(form.guests.count)) by mail",
                    detail: detail(form.guests, from: address), lines: [])
            }
        }
        guard scope != nil || seriesNote != nil || mail != nil || mailNote != nil else { return nil }
        let message = occurrence ? repeatMessage(event: event, base: base, clock: clock) : nil
        let today = MVWallClock(now, in: clock.timeZone).day
        return MVEventQuestion(
            kind: .change, title: seriesWide ? "Change all events?" : "Save this change?", message: message,
            change: changeLine(fields: fields, form: form, clock: clock, today: today), scope: scope,
            seriesNote: seriesNote, mail: mail, mailNote: mailNote)
    }

    /// The calendar has no address to send from: the server mails nobody, so the switch would
    /// promise what cannot happen.
    static let noSenderNote = "This calendar has no address to send from, so the guests are not told."

    /// "This changes all events of the series: …", naming what belongs to all of them and what
    /// else goes along.
    private static func seriesNote(fields: Set<MVEventForm.Field>, form: MVEventForm, base: MVEventForm) -> String {
        var reasons: [String] = []
        if fields.contains(.repeatRule) {
            reasons.append(
                (form.rrule ?? "").isEmpty
                    ? "with Repeat set to Never only the first event of the series stays, every other one is removed"
                    : "the new repeat rule replaces the old one for every event")
        }
        if fields.contains(.guests) { reasons.append("the guest list is the same for every event") }
        if fields.contains(.calendar) { reasons.append("every event moves to the other calendar") }
        let others = fields.subtracting(MVEventForm.wholeSeriesFields)
        if others.contains(.when) {
            reasons.append("the new time applies to every event too")
        } else if !others.isEmpty {
            reasons.append("your other changes apply to every event too")
        }
        return "This changes all events of the series: \(list(reasons))."
    }

    /// "Moves to Mon 21 Dec, 12:00 – 13:30" when the time changed; `nil` otherwise.
    private static func changeLine(
        fields: Set<MVEventForm.Field>, form: MVEventForm, clock: MVCalendarClock, today: MVCalendarDay
    ) -> String? {
        guard fields.contains(.when) else { return nil }
        let day = MVEventPage.shortDay(form.startDay, today: today)
        if form.allDay {
            let last = form.endDay > form.startDay ? " – \(MVEventPage.shortDay(form.endDay, today: today))" : ""
            return "Moves to \(day)\(last), all day"
        }
        let range = "\(clock.time(minuteOfDay: form.startMinute)) – \(clock.time(minuteOfDay: form.endMinute))"
        return "Moves to \(day), \(range)"
    }

    /// The question before deleting `event`. Asked only where it has something to ask (which
    /// events of a series, whether the guests are told); otherwise `asksNothing` and the delete
    /// waits out its Undo instead.
    public static func forDelete(
        event: EventInstance, guests: [MVEventForm.Guest], organizedBySelf: Bool, from address: String?,
        clock: MVCalendarClock, now: Date
    ) -> MVEventQuestion {
        let scope = scopeChoice(event: event, fields: [], clock: clock, now: now)
        var mail: MailPart?
        var mailNote: String?
        if organizedBySelf, !guests.isEmpty {
            if address == nil {
                mailNote = noSenderNote
            } else {
                mail = MailPart(
                    count: guests.count, switchTitle: "Tell \(the(guests.count)) by mail",
                    detail: "A cancellation to \(guests.map(\.shown).joined(separator: ", "))", lines: [])
            }
        }
        return MVEventQuestion(
            kind: .delete, title: "Delete this event?", message: "This cannot be undone.", scope: scope, mail: mail,
            mailNote: mailNote)
    }

    /// An occurrence of a series asks which events, unless the change can only apply to the whole
    /// series: its repeat rule, its guests and its calendar belong to all of them.
    private static func scopeChoice(
        event: EventInstance, fields: Set<MVEventForm.Field>, clock: MVCalendarClock, now: Date
    ) -> ScopeChoice? {
        guard event.isRecurring, event.recurrenceId != nil,
            fields.isDisjoint(with: MVEventForm.wholeSeriesFields)
        else { return nil }
        let day = MVEventPage.firstDay(start: event.dtstart, allDay: event.allDay, timeZone: clock.timeZone)
        let today = MVWallClock(now, in: clock.timeZone).day
        let label = "\(day.day) \(MVCalendarClock.monthNames[day.month - 1].prefix(3))"
        return ScopeChoice(
            thisLabel: "Only this event, \(day.year == today.year ? label : "\(label) \(day.year)")",
            allLabel: "All events of the series")
    }

    /// "Design review repeats every 2 weeks on Monday.", a long title shortened so the sentence
    /// stays a line or two.
    private static func repeatMessage(event: EventInstance, base: MVEventForm, clock: MVCalendarClock) -> String? {
        guard
            let sentence = RecurrenceSentence.describe(
                rrule: event.rrule, start: event.dtstart, timeZone: clock.timeZone)
        else { return nil }
        let rest = sentence.prefix(1).lowercased() + sentence.dropFirst()
        return "\(shortTitle(MVCalendarListBuilder.title(event.summary))) repeats \(rest)."
    }

    /// At most 40 characters, cut at a word with "…".
    static func shortTitle(_ title: String) -> String {
        guard title.count > 40 else { return title }
        let cut = title.prefix(40)
        let word = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return "\(word.trimmingCharacters(in: .punctuationCharacters))…"
    }

    private static func changedListPart(before: [MVEventForm.Guest], after: [MVEventForm.Guest]) -> MailPart {
        let beforeIds = Set(before.map(\.id))
        let afterIds = Set(after.map(\.id))
        let added = after.filter { !beforeIds.contains($0.id) }
        let removed = before.filter { !afterIds.contains($0.id) }
        let kept = after.filter { beforeIds.contains($0.id) }
        var lines = added.map { "\($0.shown) gets an invitation" }
        lines += removed.map { "\($0.shown) gets a cancellation" }
        if !kept.isEmpty {
            lines.append(kept.count == 1 ? "\(kept[0].shown) gets an update" : "\(kept.count) guests get an update")
        }
        return MailPart(
            count: added.count + removed.count + kept.count, switchTitle: "Tell them by mail", detail: nil,
            lines: lines)
    }

    private static func the(_ count: Int) -> String { count == 1 ? "the guest" : "the \(count) guests" }

    private static func detail(_ guests: [MVEventForm.Guest], from address: String?) -> String {
        let names = guests.map(\.shown).joined(separator: ", ")
        return address.map { "\(names) · from \($0)" } ?? names
    }

    /// "a, b and c".
    static func list(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + items.last!
    }
}

extension MVEventForm {
    /// The fields that belong to every event of a series at once.
    public static let wholeSeriesFields: Set<Field> = [.repeatRule, .guests, .calendar]
}

/// What a save or a delete tells the person afterwards, read from what the server reports it
/// mailed, never from a rule repeated on the phone.
public enum MVEventWriteMessage {
    /// Said when the person chose to mail and the server mailed nobody.
    public static let notMailed = "The guests were not mailed."

    /// "Added: Lunch, Tue 22 Dec, 12:30", "Added and invited 3 guests: …"; with mail chosen and
    /// none sent, "Added: …. The guests were not mailed.": the one way an add is said, from the
    /// quick sheet and from the full form alike. Undo goes with it while nobody was mailed
    /// (`addedCanUndo`).
    public static func added(
        _ form: MVEventForm, answer: EventInstance, mailChosen: Bool, clock: MVCalendarClock, today: MVCalendarDay
    )
        -> String
    {
        let what = "\(form.trimmedTitle), \(addedWhen(form, clock: clock, today: today))"
        let invited = answer.mailed?.invited.count ?? 0
        if invited > 0 { return "Added and invited \(MVEventQuestion.guests(invited)): \(what)" }
        return mailChosen ? "Added: \(what). \(notMailed)" : "Added: \(what)"
    }

    /// Whether an add can be taken back: only while it mailed nobody.
    public static func addedCanUndo(_ answer: EventInstance) -> Bool {
        (answer.mailed?.invited.count ?? 0) == 0
    }

    /// "Tue 22 Dec, 12:30", the day always named.
    static func addedWhen(_ form: MVEventForm, clock: MVCalendarClock, today: MVCalendarDay) -> String {
        let day = MVEventPage.shortDay(form.startDay, today: today)
        return form.allDay ? day : "\(day), \(clock.time(minuteOfDay: form.startMinute))"
    }

    /// "Saved", "Moved, 3 guests told"; with mail chosen and none sent, "Moved. The guests were
    /// not mailed."
    public static func changed(_ event: EventInstance, moved: Bool, mailChosen: Bool) -> String {
        let told = event.mailed?.count ?? 0
        let verb = moved ? "Moved" : "Saved"
        if told > 0 { return "\(verb), \(MVEventQuestion.guests(told)) told" }
        return mailChosen ? "\(verb). \(notMailed)" : verb
    }

    /// "Dentist moved to 16:45", "… 16:45, 3 guests told"; with mail chosen and none sent, "Dentist
    /// moved to 16:45. The guests were not mailed.": the drop's words, by the same rule as
    /// `changed`.
    public static func moved(_ title: String, to when: String, answer: EventInstance, mailChosen: Bool) -> String {
        let told = answer.mailed?.count ?? 0
        if told > 0 { return "\(title) moved to \(when), \(MVEventQuestion.guests(told)) told" }
        return mailChosen ? "\(title) moved to \(when). \(notMailed)" : "\(title) moved to \(when)"
    }

    /// "Event deleted, 3 guests told", read from who the server says it sent a cancellation to.
    /// `mailed` is `nil` only from a server that answers a delete without a body; then the words
    /// follow what the person chose.
    public static func deleted(mailed: EventMailOut?, mailChosen: Bool, guests: Int) -> String {
        let told = mailed.map { $0.cancelled.count } ?? (mailChosen ? guests : 0)
        if told > 0 { return "Event deleted, \(MVEventQuestion.guests(told)) told" }
        return mailChosen ? "Event deleted. \(notMailed)" : "Event deleted"
    }

    /// "Event deleted: Lunch", beside its Undo: two deletes in a row are told apart.
    public static func deletedWithUndo(_ title: String) -> String { "Event deleted: \(title)" }

    /// "Saved on this phone, waiting for a connection: Lunch, Tue 22 Dec, 12:30", named as the
    /// "Added: …" it turns into once sent.
    static func queued(_ form: MVEventForm, clock: MVCalendarClock, today: MVCalendarDay) -> String {
        "Saved on this phone, waiting for a connection: \(form.trimmedTitle), \(addedWhen(form, clock: clock, today: today))"
    }
    public static let guestsNeedConnection =
        "Invitations can only be sent with a connection. Your event is kept as a draft."
}
