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
    public let scope: ScopeChoice?
    public let mail: MailPart?

    public var isDestructive: Bool { kind == .delete }

    /// The button that repeats what will happen, with the switch and the scope as they are set.
    public func confirmTitle(mail mails: Bool, wholeSeries: Bool) -> String {
        let verb = kind == .delete ? "Delete" : "Save"
        if kind == .sendInvitations { return mails ? "Save and send" : "Save without sending" }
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
    /// guests at all.
    public static func forChange(
        event: EventInstance, form: MVEventForm, base: MVEventForm, organizedBySelf: Bool, from address: String?,
        clock: MVCalendarClock, now: Date
    ) -> MVEventQuestion? {
        let fields = form.changedFields(from: base)
        guard !fields.isEmpty, !fields.isSubset(of: MVEventForm.ownSideFields) else { return nil }
        if organizedBySelf, base.guests.isEmpty, !form.guests.isEmpty {
            return sendInvitations(guests: form.guests, from: address)
        }
        let scope = scopeChoice(event: event, fields: fields, clock: clock, now: now)
        var mail: MailPart?
        if organizedBySelf, !(base.guests.isEmpty && form.guests.isEmpty) {
            if fields.contains(.guests) {
                mail = changedListPart(before: base.guests, after: form.guests)
            } else {
                mail = MailPart(
                    count: form.guests.count, switchTitle: "Tell \(the(form.guests.count)) by mail",
                    detail: detail(form.guests, from: address), lines: [])
            }
        }
        guard scope != nil || mail != nil else { return nil }
        let message = scope != nil ? repeatMessage(event: event, base: base, clock: clock) : nil
        return MVEventQuestion(kind: .change, title: "Save this change?", message: message, scope: scope, mail: mail)
    }

    /// The question before deleting `event`: always asked, since nothing brings it back.
    public static func forDelete(
        event: EventInstance, guests: [MVEventForm.Guest], organizedBySelf: Bool, clock: MVCalendarClock, now: Date
    ) -> MVEventQuestion {
        let scope = scopeChoice(event: event, fields: [], clock: clock, now: now)
        var mail: MailPart?
        if organizedBySelf, !guests.isEmpty {
            mail = MailPart(
                count: guests.count, switchTitle: "Tell \(the(guests.count)) by mail",
                detail: "A cancellation to \(guests.map(\.shown).joined(separator: ", "))", lines: [])
        }
        return MVEventQuestion(
            kind: .delete, title: "Delete this event?", message: "This cannot be undone.", scope: scope, mail: mail)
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

    /// "Design review repeats every 2 weeks on Monday."
    private static func repeatMessage(event: EventInstance, base: MVEventForm, clock: MVCalendarClock) -> String? {
        guard
            let sentence = RecurrenceSentence.describe(
                rrule: event.rrule, start: event.dtstart, timeZone: clock.timeZone)
        else { return nil }
        let rest = sentence.prefix(1).lowercased() + sentence.dropFirst()
        return "\(MVCalendarListBuilder.title(event.summary)) repeats \(rest)."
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
    /// "Event added", "Event added, 3 guests invited".
    public static func added(_ event: EventInstance) -> String {
        let invited = event.mailed?.invited.count ?? 0
        return invited > 0 ? "Event added, \(MVEventQuestion.guests(invited)) invited" : "Event added"
    }

    /// "Saved", "Moved, 3 guests told".
    public static func changed(_ event: EventInstance, moved: Bool) -> String {
        let told = event.mailed?.count ?? 0
        let verb = moved ? "Moved" : "Saved"
        return told > 0 ? "\(verb), \(MVEventQuestion.guests(told)) told" : verb
    }

    /// A delete's answer carries no body, so this says what the person chose: the server sends the
    /// cancellation whenever it is asked to and the event has guests.
    public static func deleted(guestsTold: Int) -> String {
        guestsTold > 0 ? "Event deleted, \(MVEventQuestion.guests(guestsTold)) told" : "Event deleted"
    }

    public static let queued = "Saved on this phone, waiting for a connection"
    public static let guestsNeedConnection =
        "Invitations can only be sent with a connection. Your event is kept as a draft."
}
