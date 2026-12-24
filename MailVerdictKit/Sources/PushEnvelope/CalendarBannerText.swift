import Foundation

/// The phone's zone and clock style, which every calendar banner is written in. The notification
/// extension and the app both write banners, so the one rule for reading them lives here, where
/// the extension can reach it.
public struct PushBannerClock: Equatable, Sendable {
    public let timeZone: TimeZone
    public let uses24Hour: Bool

    public init(timeZone: TimeZone, uses24Hour: Bool) {
        self.timeZone = timeZone
        self.uses24Hour = uses24Hour
    }

    /// The phone's own: a region whose time pattern carries no day period reads 24-hour.
    public static func current(locale: Locale = .current, timeZone: TimeZone = .current) -> PushBannerClock {
        let pattern = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale) ?? "HH"
        return PushBannerClock(timeZone: timeZone, uses24Hour: !pattern.contains("a"))
    }

    static let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    struct Day: Equatable {
        let year: Int
        let month: Int
        let day: Int
        let weekday: Int
    }

    private func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    /// The wall-clock day of `date` here; an all-day event's day is its UTC day instead.
    func day(_ date: Date, utc: Bool = false) -> Day {
        let parts = calendar(utc ? TimeZone(identifier: "UTC")! : timeZone).dateComponents(
            [.year, .month, .day, .weekday], from: date)
        return Day(year: parts.year ?? 0, month: parts.month ?? 1, day: parts.day ?? 1, weekday: parts.weekday ?? 1)
    }

    /// "15:00", or "3:00 PM" on a 12-hour phone.
    func time(_ date: Date) -> String {
        let parts = calendar(timeZone).dateComponents([.hour, .minute], from: date)
        let hour = parts.hour ?? 0
        let minute = parts.minute ?? 0
        if uses24Hour { return String(format: "%02d:%02d", hour, minute) }
        let shown = hour % 12 == 0 ? 12 : hour % 12
        return String(format: "%d:%02d", shown, minute) + (hour < 12 ? " AM" : " PM")
    }

    /// "Wed 23 Dec", the year added when it is not `reference`'s.
    func dayText(_ day: Day, reference: Day) -> String {
        let base = "\(Self.weekdays[day.weekday - 1]) \(day.day) \(Self.months[day.month - 1])"
        return day.year == reference.year ? base : "\(base) \(day.year)"
    }
}

/// When an event is, in the words a banner uses. No word depends on the day the banner is read:
/// never "today" or "in 15 minutes", which turn false while the banner still lies there.
public enum CalendarBannerWhen {
    /// "15:00 – 15:45" for a timed event on the day `sameDayAs` falls on (a reminder's firing),
    /// otherwise "Wed 23 Dec, 08:12 – 10:47"; "Thu 24 Dec, all day" and "Thu 24 – Sat 26 Dec" for
    /// all-day events, which always carry their day. A year only when it is not the current one.
    public static func text(
        start: Date, end: Date, allDay: Bool, sameDayAs: Date?, now: Date, clock: PushBannerClock
    ) -> String {
        let reference = clock.day(sameDayAs ?? now)
        if allDay {
            let first = clock.day(start, utc: true)
            // `end` is exclusive: the last day is the one before it.
            let last = clock.day(max(start, end.addingTimeInterval(-1)), utc: true)
            if first == last { return "\(clock.dayText(first, reference: reference)), all day" }
            if first.year == last.year, first.month == last.month {
                let lastText = clock.dayText(last, reference: reference)
                return "\(PushBannerClock.weekdays[first.weekday - 1]) \(first.day) – \(lastText)"
            }
            return "\(clock.dayText(first, reference: reference)) – \(clock.dayText(last, reference: reference))"
        }
        let from = clock.day(start)
        let to = clock.day(end)
        let fromText = sameDayAs != nil && from == reference ? "" : "\(clock.dayText(from, reference: reference)), "
        guard end > start else { return fromText + clock.time(start) }
        if to == from { return "\(fromText)\(clock.time(start)) – \(clock.time(end))" }
        return "\(fromText)\(clock.time(start)) – \(clock.dayText(to, reference: reference)), \(clock.time(end))"
    }
}

/// How a banner may interrupt. Time Sensitive is asked for only where it is relevant in the
/// moment; without the entitlement the system treats it as an ordinary banner.
public enum PushInterruption: String, Sendable, Equatable {
    case passive, active, timeSensitive
}

/// Everything a reminder's banner is written from, whether the server pushed it or the phone
/// scheduled its own copy: one function writes both, so the two read the same.
public struct ReminderFacts: Equatable, Sendable {
    /// The reminder id the server gave, or the phone's own `mvl-` name for an event not saved yet.
    public let reminderId: String
    public let firesAt: Date
    public let objectId: String?
    public let recurrenceId: String?
    public let uid: String?
    public let summary: String
    public let start: Date
    public let end: Date
    public let allDay: Bool
    public let place: String?
    /// A video meeting's link, never any other kind of address.
    public let link: String?
    /// The organizer changed the event by mail and the change waits to be applied: the banner
    /// still names the event as it was, and says so.
    public let heldChange: Bool

    /// What the server's own reminder text ends with for such an event.
    public static let heldChangeNote = "the organizer sent a change you have not accepted"

    public init(
        reminderId: String, firesAt: Date, objectId: String?, recurrenceId: String?, uid: String?, summary: String,
        start: Date, end: Date, allDay: Bool, place: String?, link: String?, heldChange: Bool = false
    ) {
        self.reminderId = reminderId
        self.firesAt = firesAt
        self.objectId = objectId
        self.recurrenceId = recurrenceId
        self.uid = uid
        self.summary = summary
        self.start = start
        self.end = end
        self.allDay = allDay
        self.place = place?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.link = link?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.heldChange = heldChange
    }

    /// A banner shown this long after the start says "Started 09:00": a reminder at the start
    /// itself reaches the phone a few seconds late and still reads as the event's time.
    static let startedAfter: TimeInterval = 60

    public var title: String {
        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "(no title)" : trimmed
    }

    /// "15:00 – 15:45 · Praxis Dr. Weber", "Wed 23 Dec, 08:12 – 10:47 · Aachen Hbf",
    /// "Started 09:00 · Video call", "15:00 – 15:45 · the organizer sent a change you have not accepted".
    public func body(shownAt: Date, clock: PushBannerClock) -> String {
        let location: String? = place ?? (link == nil ? nil : "Video call")
        let note: String? = heldChange ? Self.heldChangeNote : nil
        let parts: [String?] = [when(shownAt: shownAt, clock: clock), location, note]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    private func when(shownAt: Date, clock: PushBannerClock) -> String {
        guard !allDay, shownAt.timeIntervalSince(start) >= Self.startedAfter else {
            return CalendarBannerWhen.text(
                start: start, end: end, allDay: allDay, sameDayAs: firesAt, now: shownAt, clock: clock)
        }
        guard clock.day(start) == clock.day(shownAt) else {
            return "Started \(clock.dayText(clock.day(start), reference: clock.day(shownAt))), \(clock.time(start))"
        }
        return "Started \(clock.time(start))"
    }

    /// Join for a meeting with a link, otherwise Directions for a place, and always Remind in 10 min.
    public var categoryIdentifier: String {
        if link != nil { return PushNotificationKeys.reminderJoinCategory }
        if place != nil { return PushNotificationKeys.reminderDirectionsCategory }
        return PushNotificationKeys.reminderCategory
    }

    /// Time Sensitive for a timed event within the hour around its start; a day-before reminder
    /// or an all-day event is an ordinary banner.
    public func interruption(shownAt: Date) -> PushInterruption {
        guard !allDay, abs(start.timeIntervalSince(shownAt)) <= 3600 else { return .active }
        return .timeSensitive
    }

    /// What the notification carries for a tap, an action and the phone's own clean-up: strings
    /// only, since the app keeps nothing else from `userInfo`.
    public var userInfo: [String: String] {
        var info = [
            PushNotificationKeys.kind: PushNotificationKeys.reminderKind,
            PushNotificationKeys.reminderId: reminderId,
            PushNotificationKeys.firesAt: PushWireDate.string(firesAt),
            PushNotificationKeys.summary: summary,
            PushNotificationKeys.start: PushWireDate.string(start),
            PushNotificationKeys.end: PushWireDate.string(end),
            PushNotificationKeys.allDay: allDay ? "true" : "false",
        ]
        info[PushNotificationKeys.objectId] = objectId
        info[PushNotificationKeys.recurrenceId] = recurrenceId
        info[PushNotificationKeys.uid] = uid
        info[PushNotificationKeys.place] = place
        info[PushNotificationKeys.link] = link
        if heldChange { info[PushNotificationKeys.heldChange] = "change" }
        return info
    }

    /// Read back off a notification, for Remind in 10 min.
    public init?(userInfo: [String: String]) {
        guard userInfo[PushNotificationKeys.kind] == PushNotificationKeys.reminderKind,
            let reminderId = userInfo[PushNotificationKeys.reminderId],
            let firesAt = userInfo[PushNotificationKeys.firesAt].flatMap(PushWireDate.parse),
            let start = userInfo[PushNotificationKeys.start].flatMap(PushWireDate.parse),
            let end = userInfo[PushNotificationKeys.end].flatMap(PushWireDate.parse)
        else { return nil }
        self.init(
            reminderId: reminderId, firesAt: firesAt, objectId: userInfo[PushNotificationKeys.objectId],
            recurrenceId: userInfo[PushNotificationKeys.recurrenceId], uid: userInfo[PushNotificationKeys.uid],
            summary: userInfo[PushNotificationKeys.summary] ?? "", start: start, end: end,
            allDay: userInfo[PushNotificationKeys.allDay] == "true", place: userInfo[PushNotificationKeys.place],
            link: userInfo[PushNotificationKeys.link], heldChange: userInfo[PushNotificationKeys.heldChange] == "change"
        )
    }
}

/// An invitation's banner, written from the push: who, what and when, always dated, because it
/// stays until it is answered.
public struct InvitationFacts: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case new, change, cancellation
    }

    public let kind: Kind
    public let organizer: String?
    public let summary: String
    public let start: Date?
    public let end: Date?
    public let allDay: Bool
    public let overlap: String?
    /// The event in the person's calendar; `nil` when the invitation reached no calendar.
    public let objectId: String?
    public let recurrenceId: String?

    public init(
        kind: Kind, organizer: String?, summary: String, start: Date?, end: Date?, allDay: Bool, overlap: String?,
        objectId: String?, recurrenceId: String?
    ) {
        self.kind = kind
        self.organizer = organizer?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.summary = summary
        self.start = start
        self.end = end
        self.allDay = allDay
        self.overlap = overlap?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.objectId = objectId
        self.recurrenceId = recurrenceId
    }

    public var title: String {
        guard let organizer else {
            switch kind {
            case .new: return "New invitation"
            case .change: return "An event changed"
            case .cancellation: return "An event was cancelled"
            }
        }
        switch kind {
        case .new: return "\(organizer) invited you"
        case .change: return "\(organizer) changed an event"
        case .cancellation: return "\(organizer) cancelled an event"
        }
    }

    /// "Quarterly planning Q1 · Mon 21 Dec, 15:30 – 16:30 · overlaps Dentist".
    public func body(now: Date, clock: PushBannerClock) -> String {
        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts = [trimmed.isEmpty ? "(no title)" : trimmed]
        if let start, let end {
            let when = CalendarBannerWhen.text(
                start: start, end: end, allDay: allDay, sameDayAs: nil, now: now, clock: clock)
            parts.append(kind == .change ? "now \(when)" : when)
        }
        if kind != .cancellation, let overlap { parts.append("overlaps \(overlap)") }
        if kind == .new, objectId == nil { parts.append("not in a calendar yet") }
        return parts.joined(separator: " · ")
    }

    /// Accept and Decline only where they mean one thing: a new invitation that is in a calendar.
    public var categoryIdentifier: String? {
        kind == .new && objectId != nil ? PushNotificationKeys.invitationCategory : nil
    }
}

/// The waiting queue's own notice, for events made on this phone that have not reached the
/// server after hours: on an iPhone no background run is guaranteed.
public enum QueueNoticeWords {
    public static func title(count: Int) -> String {
        count == 1 ? "1 event is not saved yet" : "\(count) events are not saved yet"
    }

    public static func body(count: Int, firstTitle: String) -> String {
        guard count == 1 else { return "They are on this phone only. Open MailVerdict to send them." }
        let trimmed = firstTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? "An event" : "“\(trimmed)”"
        return "\(name) is on this phone only. Open MailVerdict to send it."
    }
}

/// The server's date text as it comes in a push and as the app writes it back into `userInfo`:
/// ISO 8601, fractional seconds only when non-zero, an offset or `Z`.
public enum PushWireDate {
    public static func parse(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }

    public static func string(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
