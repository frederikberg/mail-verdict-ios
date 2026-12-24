import Foundation
import MailVerdictKit
import PushEnvelope

/// What the scheduler needs of the notification centre: `UNUserNotificationCenter` in the app, a
/// fake in tests.
public protocol MVLocalNotificationCenter: Sendable {
    /// Every pending request, with the `userInfo` it carries.
    func pending() async -> [(identifier: String, userInfo: [String: String])]
    func add(_ reminder: MVLocalReminder) async
    func removePending(_ identifiers: [String])
    func delivered() async -> [(identifier: String, userInfo: [String: String])]
    func removeDelivered(_ identifiers: [String])
}

/// Where the shown list lives for the notification extension: the shared Keychain group in the
/// app, memory in tests.
public protocol MVReminderShownStoring: Sendable {
    func load() -> [ReminderShownEntry]
    func save(_ entries: [ReminderShownEntry])
}

/// Keeps the phone's own copies equal to the reminders wanted now. One rebuild at a time; a
/// request while one runs asks for one more after it, with the newest input.
@MainActor
public final class MVReminderScheduler {
    /// What a rebuild works from: the calendar as the phone holds it, and what the phone may show.
    public struct Input: Sendable {
        public var events: [EventInstance]
        public var queue: [MVQueuedEvent]
        /// Every day the window's reminders can belong to is on the phone.
        public var windowIsKnown: Bool
        public var remindersOn: Bool
        /// The system lets the app notify at all.
        public var mayNotify: Bool

        public init(
            events: [EventInstance], queue: [MVQueuedEvent], windowIsKnown: Bool, remindersOn: Bool, mayNotify: Bool
        ) {
            self.events = events
            self.queue = queue
            self.windowIsKnown = windowIsKnown
            self.remindersOn = remindersOn
            self.mayNotify = mayNotify
        }
    }

    private let center: any MVLocalNotificationCenter
    private let shown: any MVReminderShownStoring
    private let clock: @Sendable () -> PushBannerClock
    private let now: @Sendable () -> Date
    private var running: Task<Void, Never>?
    private var next: Input??

    public init(
        center: any MVLocalNotificationCenter, shown: any MVReminderShownStoring,
        clock: @escaping @Sendable () -> PushBannerClock = { .current() },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.center = center
        self.shown = shown
        self.clock = clock
        self.now = now
    }

    /// Rebuilds from `input`; `nil` takes back everything the phone scheduled (the calendar does
    /// not show, or the person signed out). Returns once this input was applied.
    public func rebuild(_ input: Input?) async {
        next = .some(input)
        if let running { return await running.value }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            while let input = self.next {
                self.next = nil
                await self.apply(input)
            }
            self.running = nil
        }
        running = task
        await task.value
    }

    private func apply(_ input: Input?) async {
        let now = now()
        let clock = clock()
        let pendingRequests = await center.pending()
        let pending = pendingRequests.map(\.identifier)
        let own = pending.filter(ReminderName.isOwn)
        let delivered = await center.delivered()
        let stored = shown.load()
        let reminderEntries = stored.filter { !MVReminderPlan.isQueueNoticeEntry($0) }
        let noticeEntries = stored.filter(MVReminderPlan.isQueueNoticeEntry)

        guard let input, input.mayNotify else {
            center.removePending(own + pending.filter { $0 == MVReminderPlan.queueNoticeIdentifier })
            if input == nil {
                center.removeDelivered(
                    delivered.map(\.identifier).filter {
                        ReminderName.isOwn($0) || $0 == MVReminderPlan.queueNoticeIdentifier
                    })
                shown.save([])
            } else {
                // A notice taken back before its time was never heard, so it is handed over again
                // once the phone may notify; one that sounded stays sounded.
                shown.save(
                    MVReminderPlan.shownList(
                        previous: reminderEntries, scheduled: [], pending: [], takenBack: Set(own), now: now)
                        + noticeEntries.filter { $0.firesAt <= now })
            }
            return
        }

        let onScreen = MVReminderPlan.onScreen(delivered: delivered)
        let known = MVReminderPlan.known(events: input.events, queue: input.queue, timeZone: clock.timeZone)
        let wanted =
            input.remindersOn
            ? MVReminderPlan.wanted(events: input.events, queue: input.queue, now: now, clock: clock).filter {
                !onScreen.contains($0.identifier)
            } : []
        let changes =
            input.remindersOn
            ? MVReminderPlan.changes(
                pending: own, wanted: wanted,
                known: known,
                held: MVReminderPlan.held(pending: pendingRequests, events: input.events), queue: input.queue,
                windowIsKnown: input.windowIsKnown, now: now)
            : MVReminderPlan.Changes(add: [], remove: own)
        if !changes.remove.isEmpty { center.removePending(changes.remove) }
        for reminder in changes.add { await center.add(reminder) }

        // The queue's notice follows the queue, whether or not reminders are on: it is about the
        // person's own events, not a reminder. The same words are handed over once, recorded in the
        // stored list: past its time a notice shows at once, so handing it over again in a later
        // rebuild, or in the next process, would sound it again for as long as the event waits.
        var noticeEntry: ReminderShownEntry?
        if let notice = MVReminderPlan.queueNotice(queue: input.queue, now: now, clock: clock) {
            let words = notice.userInfo[MVReminderPlan.queueNoticeWordsKey] ?? ""
            let name = MVReminderPlan.queueNoticeEntryName(words: words)
            let sameWords: ((identifier: String, userInfo: [String: String])) -> Bool = {
                $0.identifier == MVReminderPlan.queueNoticeIdentifier
                    && $0.userInfo[MVReminderPlan.queueNoticeWordsKey] == words
            }
            noticeEntry = noticeEntries.first { $0.name == name }
            if noticeEntry == nil, !delivered.contains(where: sameWords), !pendingRequests.contains(where: sameWords) {
                await center.add(notice)
            }
            if noticeEntry == nil { noticeEntry = ReminderShownEntry(name: name, firesAt: notice.deliverAt, uid: nil) }
        } else {
            center.removePending([MVReminderPlan.queueNoticeIdentifier])
            if delivered.contains(where: { $0.identifier == MVReminderPlan.queueNoticeIdentifier }) {
                center.removeDelivered([MVReminderPlan.queueNoticeIdentifier])
            }
        }

        let ended = MVReminderPlan.ended(delivered: delivered, now: now)
        let gone = MVReminderPlan.gone(delivered: delivered, known: known, windowIsKnown: input.windowIsKnown)
        let leaving = Array(Set(ended + gone)).sorted()
        if !leaving.isEmpty { center.removeDelivered(leaving) }
        let takenBack = Set(changes.remove)
        let pendingAfter = Set(own).subtracting(takenBack).union(changes.add.map(\.identifier))
        shown.save(
            MVReminderPlan.shownList(
                previous: reminderEntries, scheduled: wanted, pending: pendingAfter, takenBack: takenBack, now: now)
                + (noticeEntry.map { [$0] } ?? []))
    }

    /// Remind in 10 min, on the reminder a notification carries.
    public func snooze(userInfo: [String: String]) async {
        guard let facts = ReminderFacts(userInfo: userInfo) else { return }
        await center.add(MVReminderPlan.snooze(facts, now: now(), clock: clock()))
    }
}
