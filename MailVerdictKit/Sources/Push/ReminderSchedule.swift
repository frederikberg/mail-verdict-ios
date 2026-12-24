import Foundation
import MailVerdictKit
import PushEnvelope

/// A notification the phone schedules itself: a reminder's own copy, a snoozed reminder or the
/// queue's notice. Plain values, so the plan is tested without the notification centre.
public struct MVLocalReminder: Equatable, Sendable {
    public let identifier: String
    public let deliverAt: Date
    public let title: String
    public let body: String
    public let categoryIdentifier: String?
    public let threadIdentifier: String?
    public let interruption: PushInterruption
    public let userInfo: [String: String]
    /// What the shown list keeps for it, so the extension knows the copy was scheduled; `nil` for
    /// the queue's notice.
    public let shownEntry: ReminderShownEntry?
}

/// Which reminders the phone keeps its own copy of, and how the pending set gets there. Every
/// reminder's id and time are the server's (`EventReminder.id`, `firesAt`) and whether an
/// occurrence reminds is the server's `reminds`: nothing here repeats a rule of the producer. Only
/// an event not saved yet has times the phone works out, under names of its own.
public enum MVReminderPlan {
    /// The window of own copies: a phone that is opened at least every two days always has one.
    public static let horizon: TimeInterval = 48 * 3600
    /// The most own copies pending at once, nearest first. iOS keeps 64 per app and does not say
    /// which survive beyond that; the rest of the window follows at the next rebuild.
    public static let limit = 40
    /// The thread every reminder groups under in Notification Center.
    public static let thread = "mv.reminders"
    /// The queue's notice, and when it shows after the oldest waiting event was made.
    public static let queueNoticeIdentifier = "mvq-unsent"
    public static let queueNoticeDelay: TimeInterval = 4 * 3600
    /// The queue's notice carries its own words, so a notice already on screen is known by them.
    public static let queueNoticeWordsKey = "mv_queue_words"

    /// The own copies wanted now: every reminder of an occurrence the server says reminds, and of
    /// every event waiting in the queue, that fires after `now` and within the window; nearest
    /// first, at most `limit`.
    public static func wanted(
        events: [EventInstance], queue: [MVQueuedEvent], now: Date, clock: PushBannerClock,
        horizon: TimeInterval = horizon, limit: Int = limit
    ) -> [MVLocalReminder] {
        let end = now.addingTimeInterval(horizon)
        var facts = events.filter(\.reminds).flatMap { reminders(of: $0) }
        facts += queue.filter { $0.state == .waiting }.flatMap { reminders(of: $0, timeZone: clock.timeZone) }
        var seen: Set<String> = []
        return
            facts
            .filter { $0.firesAt > now && $0.firesAt <= end && seen.insert($0.reminderId).inserted }
            .sorted { ($0.firesAt, $0.reminderId) < ($1.firesAt, $1.reminderId) }
            .prefix(limit)
            .map { local($0, clock: clock) }
    }

    /// Every reminder the phone knows of, at any time: what decides whether a pending copy whose
    /// time has come is still the right one.
    public static func known(events: [EventInstance], queue: [MVQueuedEvent], timeZone: TimeZone) -> Set<String> {
        var names = Set(events.filter(\.reminds).flatMap { reminders(of: $0) }.map(\.reminderId))
        names.formUnion(
            queue.filter { $0.state == .waiting }.flatMap { reminders(of: $0, timeZone: timeZone) }.map(\.reminderId))
        return names
    }

    static func reminders(of event: EventInstance) -> [ReminderFacts] {
        let link = EventLinks.meetingLink(in: [event.url, event.location, event.description])?.url
        return event.reminders.compactMap { reminder in
            guard let id = reminder.id, let firesAt = reminder.firesAt else { return nil }
            return ReminderFacts(
                reminderId: id, firesAt: firesAt, objectId: event.objectId.uuidString.lowercased(),
                recurrenceId: event.recurrenceId, uid: event.uid, summary: event.summary, start: event.dtstart,
                end: event.dtend, allDay: event.allDay, place: event.location.map { String($0.prefix(200)) },
                link: link, heldChange: event.heldChange == .change)
        }
    }

    /// An event made on this phone: its first occurrence's reminders, timed from its start, an
    /// all-day one from its first day's midnight here, the offset read as wall-clock time there,
    /// which is the server's rule for the ids that replace these names.
    static func reminders(of queued: MVQueuedEvent, timeZone: TimeZone) -> [ReminderFacts] {
        let link = EventLinks.meetingLink(in: [queued.location, queued.notes])?.url
        return queued.reminderOffsets.map { offset in
            let firesAt =
                queued.allDay
                ? MVWallClock(day: MVCalendarDay(utcDayOf: queued.start), minutes: offset).instant(in: timeZone)
                : queued.start.addingTimeInterval(TimeInterval(offset * 60))
            return ReminderFacts(
                reminderId: ReminderName.local(uid: queued.uid, offsetMinutes: offset, firesAt: firesAt),
                firesAt: firesAt, objectId: nil, recurrenceId: nil, uid: queued.uid, summary: queued.summary,
                start: queued.start, end: queued.end, allDay: queued.allDay, place: queued.location, link: link)
        }
    }

    /// The own copy of one reminder, worded as its push would be when shown at the same moment.
    public static func local(_ facts: ReminderFacts, clock: PushBannerClock) -> MVLocalReminder {
        let deliverAt = facts.firesAt.addingTimeInterval(ReminderName.ownCopyDelay)
        return MVLocalReminder(
            identifier: facts.reminderId, deliverAt: deliverAt, title: facts.title,
            body: facts.body(shownAt: deliverAt, clock: clock), categoryIdentifier: facts.categoryIdentifier,
            threadIdentifier: thread, interruption: facts.interruption(shownAt: deliverAt), userInfo: facts.userInfo,
            shownEntry: ReminderShownEntry(name: facts.reminderId, firesAt: facts.firesAt, uid: facts.uid))
    }

    /// Remind in 10 min: the same reminder again under its own name, so it replaces the banner it
    /// came from rather than adding one, worded for the moment it shows.
    public static func snooze(_ facts: ReminderFacts, now: Date, clock: PushBannerClock) -> MVLocalReminder {
        let deliverAt = now.addingTimeInterval(600)
        return MVLocalReminder(
            identifier: facts.reminderId, deliverAt: deliverAt, title: facts.title,
            body: facts.body(shownAt: deliverAt, clock: clock), categoryIdentifier: facts.categoryIdentifier,
            threadIdentifier: thread, interruption: facts.interruption(shownAt: deliverAt), userInfo: facts.userInfo,
            shownEntry: nil)
    }

    /// "1 event is not saved yet", four hours after the oldest event still waiting was made (at
    /// once when that is past); `nil` while nothing waits.
    public static func queueNotice(queue: [MVQueuedEvent], now: Date, clock: PushBannerClock) -> MVLocalReminder? {
        let waiting = queue.filter { $0.state == .waiting }.sorted { $0.createdAt < $1.createdAt }
        guard let first = waiting.first else { return nil }
        let day = first.allDay ? MVCalendarDay(utcDayOf: first.start) : MVWallClock(first.start, in: clock.timeZone).day
        let title = QueueNoticeWords.title(count: waiting.count)
        let body = QueueNoticeWords.body(count: waiting.count, firstTitle: first.summary)
        return MVLocalReminder(
            identifier: queueNoticeIdentifier,
            deliverAt: max(first.createdAt.addingTimeInterval(queueNoticeDelay), now.addingTimeInterval(1)),
            title: title, body: body, categoryIdentifier: nil, threadIdentifier: thread, interruption: .active,
            userInfo: [
                PushNotificationKeys.kind: PushNotificationKeys.calendarQueueKind,
                PushNotificationKeys.day: day.description,
                queueNoticeWordsKey: "\(title)\n\(body)",
            ],
            shownEntry: nil)
    }

    /// The shown list's entry for the queue's notice handed over with `words`. It lives beside the
    /// reminders' entries so a later process knows the notice was already handed over: the same
    /// words sound once, whichever process asks again. No reminder id has this form.
    public static func queueNoticeEntryName(words: String) -> String { "\(queueNoticeIdentifier)|\(words)" }

    public static func isQueueNoticeEntry(_ entry: ReminderShownEntry) -> Bool {
        entry.name.hasPrefix("\(queueNoticeIdentifier)|")
    }

    public struct Changes: Equatable, Sendable {
        public var add: [MVLocalReminder]
        public var remove: [String]
    }

    /// From the own copies pending now to `wanted`.
    ///
    /// - Parameters:
    ///   - pending: Every pending own copy's identifier.
    ///   - known: Every reminder the phone knows of at any time (`known(events:queue:timeZone:)`).
    ///   - windowIsKnown: Whether the phone holds every day the window's reminders can belong to.
    ///     While it does not, a pending copy is only taken back when the phone knows it is wrong:
    ///     its reminder now fires at another time, its occurrence is on the phone without it
    ///     (`held`), or its event left the queue.
    ///   - held: The pending copies whose occurrence the phone holds (`held(pending:events:)`).
    public static func changes(
        pending: [String], wanted: [MVLocalReminder], known: Set<String>, held: Set<String>, queue: [MVQueuedEvent],
        windowIsKnown: Bool, now: Date
    ) -> Changes {
        let wantedIds = Set(wanted.map(\.identifier))
        let wantedKeys = Dictionary(
            wanted.compactMap { item in ReminderName.key(of: item.identifier).map { ($0, item.identifier) } },
            uniquingKeysWith: { first, _ in first })
        let waitingUids = Set(queue.filter { $0.state == .waiting }.map(\.uid))
        let remove = pending.filter { name in
            guard ReminderName.isOwn(name), !wantedIds.contains(name) else { return false }
            // A local copy of an event no longer waiting: the server's names take over.
            if let uid = ReminderName.localUid(of: name), !waitingUids.contains(uid) { return true }
            // Its time has come (the copy fires shortly after it, or it was snoozed): kept while
            // the reminder is still one the phone knows.
            if let firesAt = ReminderName.firesAt(of: name), firesAt <= now, known.contains(name) { return false }
            if windowIsKnown { return true }
            // Declined, cancelled or without this reminder now, in a month the phone holds.
            if held.contains(name), !known.contains(name) { return true }
            if let key = ReminderName.key(of: name), let moved = wantedKeys[key], moved != name { return true }
            return false
        }
        let pendingIds = Set(pending)
        return Changes(add: wanted.filter { !pendingIds.contains($0.identifier) }, remove: remove.sorted())
    }

    /// The pending own copies whose occurrence is among `events`, which the phone holds: such a
    /// copy is the phone's to judge by that occurrence alone, whether or not the rest of the window
    /// is on the phone.
    public static func held(pending: [(identifier: String, userInfo: [String: String])], events: [EventInstance])
        -> Set<String>
    {
        let occurrences = Set(events.map { occurrence($0.objectId.uuidString.lowercased(), $0.recurrenceId) })
        return Set(
            pending.compactMap { item in
                guard ReminderName.isOwn(item.identifier),
                    let objectId = item.userInfo[PushNotificationKeys.objectId],
                    occurrences.contains(
                        occurrence(objectId.lowercased(), item.userInfo[PushNotificationKeys.recurrenceId]))
                else { return nil }
                return item.identifier
            })
    }

    private static func occurrence(_ objectId: String, _ recurrenceId: String?) -> String {
        "\(objectId)|\(recurrenceId ?? "-")"
    }

    /// The reminders a notification on screen already shows, by the reminder id it carries: a push
    /// that arrived while the phone's clock was still before the reminder's time took the own copy
    /// back, and a rebuild before that time must not schedule it again.
    public static func onScreen(delivered: [(identifier: String, userInfo: [String: String])]) -> Set<String> {
        Set(
            delivered.compactMap { item in
                item.userInfo[PushNotificationKeys.kind] == PushNotificationKeys.reminderKind
                    ? item.userInfo[PushNotificationKeys.reminderId] : nil
            })
    }

    /// The own copies on screen whose event has ended, which nothing else takes back: the server
    /// withdraws only what it pushed.
    public static func ended(delivered: [(identifier: String, userInfo: [String: String])], now: Date) -> [String] {
        delivered.compactMap { item in
            guard ReminderName.isOwn(item.identifier),
                let end = item.userInfo[PushNotificationKeys.end].flatMap(PushWireDate.parse), end < now
            else { return nil }
            return item.identifier
        }
    }

    /// The own copies on screen whose event a read of the whole window no longer holds: deleted or
    /// declined elsewhere, which only a push would otherwise take back. A copy whose event moved
    /// keeps its key (the part before its firing) and stays; one the phone named itself for an
    /// event still waiting to be sent is left to the server's names.
    public static func gone(
        delivered: [(identifier: String, userInfo: [String: String])], known: Set<String>, windowIsKnown: Bool
    ) -> [String] {
        guard windowIsKnown else { return [] }
        let keys = Set(known.compactMap(ReminderName.key))
        return delivered.map(\.identifier).filter { name in
            ReminderName.isOwn(name) && ReminderName.localUid(of: name) == nil && !known.contains(name)
                && !(ReminderName.key(of: name).map(keys.contains) ?? false)
        }
    }

    /// The shown list after a rebuild: what was scheduled now, plus every earlier entry whose copy
    /// may have shown, until a day after its time: one still pending, or one whose time has passed
    /// and that this rebuild did not take back. A copy taken back before it could fire leaves the
    /// list with it, so a later push for that reminder shows as the reminder, never quietly.
    ///
    /// - Parameters:
    ///   - pending: The own copies pending once this rebuild is applied.
    ///   - takenBack: The own copies this rebuild took back.
    public static func shownList(
        previous: [ReminderShownEntry], scheduled: [MVLocalReminder], pending: Set<String>, takenBack: Set<String>,
        now: Date
    ) -> [ReminderShownEntry] {
        let fresh = scheduled.compactMap(\.shownEntry)
        let names = Set(fresh.map(\.name))
        let kept = previous.filter { entry in
            guard !names.contains(entry.name), entry.firesAt.addingTimeInterval(86400) > now,
                !takenBack.contains(entry.name)
            else { return false }
            return pending.contains(entry.name) || entry.firesAt <= now
        }
        return (kept + fresh).sorted { ($0.firesAt, $0.name) < ($1.firesAt, $1.name) }
    }
}
