import Foundation
import Observation

/// One event's page. It draws at once from what the calendar store already holds (the List read
/// the whole event), then asks the server for the event alone and keeps the answer: a newer copy
/// replaces the one in the calendar store, so the List shows it too; a 404 means the event was
/// deleted while the page was open. An event made on this phone and still waiting is shown from
/// the queue, and followed to the server's copy once it is accepted.
@Observable
@MainActor
public final class MVEventPageStore {
    public enum Phase: Equatable, Sendable {
        /// Nothing about the event is on the phone yet; the server is being asked.
        case loading
        case shown(MVEventPage)
        case deleted
        /// Nothing on the phone and the server could not answer: unreachable, or failed with a
        /// message.
        case unavailable(MVCalendarStore.Failure)
    }

    public let key: MVEventKey
    public let calendarStore: MVCalendarStore
    /// What the phone's own reminder check says; the page states it under the reminders.
    public var reminderObstacle: MVReminderObstacle?

    private let backend: any MVCalendarBackend
    private var fetched: EventInstance?
    private var fetchedAt: Date?
    private var isDeleted = false
    /// The title of the event as last shown, for the page that says it was deleted.
    public private(set) var deletedTitle: String?
    private var lastFailure: MVCalendarStore.Failure?
    private var hasAsked = false
    private var refreshTask: Task<Void, Never>?
    private let clockSource: @Sendable () -> Date

    public init(
        key: MVEventKey, calendarStore: MVCalendarStore, backend: any MVCalendarBackend,
        reminderObstacle: MVReminderObstacle? = nil, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.key = key
        self.calendarStore = calendarStore
        self.backend = backend
        self.reminderObstacle = reminderObstacle
        clockSource = now
    }

    /// The uid of a queued event, from its key.
    private var queuedUid: String? {
        key.objectId.hasPrefix("queued:") ? String(key.objectId.dropFirst("queued:".count)) : nil
    }

    /// What the page is about now: the queue's entry, else the calendar store's copy (the server's
    /// copy of a queued event once it was accepted), else what the server answered here.
    public var subject: MVEventPageSubject? {
        guard !isDeleted else { return nil }
        if let uid = queuedUid {
            if let queued = calendarStore.queue.first(where: { $0.uid == uid }) { return .queued(queued) }
            return calendarStore.cache.events.values.first { $0.uid == uid }.map(MVEventPageSubject.event)
        }
        if let event = calendarStore.event(key) ?? fetched { return .event(event) }
        return nil
    }

    public var phase: Phase {
        if isDeleted { return .deleted }
        if let subject { return .shown(page(subject)) }
        // A queued event that left the queue without reaching the List was discarded.
        if queuedUid != nil { return .deleted }
        if hasAsked, refreshTask == nil, let lastFailure { return .unavailable(lastFailure) }
        return .loading
    }

    /// The last read of the event could not reach the server: the page says "Offline", and
    /// nothing that needs the server is offered as if it could happen now.
    public var isOffline: Bool { lastFailure == .unreachable }

    private func page(_ subject: MVEventPageSubject) -> MVEventPage {
        let calendarId: UUID
        switch subject {
        case .event(let event): calendarId = event.calendarId
        case .queued(let queued): calendarId = queued.calendarId
        }
        return MVEventPage.build(
            MVEventPageInput(
                subject: subject, calendar: calendarStore.calendar(calendarId),
                ownAddress: calendarStore.drawRules.addressByCalendar[calendarId], now: calendarStore.now,
                clock: calendarStore.clock, showsDeclined: calendarStore.showsDeclined,
                offlineCopySavedAt: lastFailure == .unreachable ? copySavedAt(subject) : nil,
                reminderObstacle: reminderObstacle, calendars: calendarStore.calendars,
                refreshFailedOverCopyAt: lastFailure != nil && lastFailure != .unreachable ? copySavedAt(subject) : nil)
        )
    }

    /// When the copy on screen was saved: the month it was read with, or this page's own read.
    private func copySavedAt(_ subject: MVEventPageSubject) -> Date? {
        guard case .event(let event) = subject else { return nil }
        if calendarStore.event(key) != nil {
            let month = MVEventPage.firstDay(
                start: event.dtstart, allDay: event.allDay, timeZone: calendarStore.clock.timeZone
            ).calendarMonth
            if let saved = calendarStore.cache.months[month]?.savedAt { return saved }
        }
        return fetchedAt
    }

    /// Asks the server for the event; one request at a time. Returns once it has answered.
    public func refresh() async {
        if let refreshTask { return await refreshTask.value }
        guard queuedUid == nil, let objectId = UUID(uuidString: key.objectId) else { return }
        hasAsked = true
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let event = try await self.backend.event(
                    objectId: objectId, recurrenceId: self.key.recurrenceId, timeZone: self.calendarStore.clock.timeZone
                )
                self.fetched = event
                self.fetchedAt = self.clockSource()
                self.lastFailure = nil
                self.calendarStore.take(event)
            } catch {
                if !error.mvIsCancellation {
                    if (error as? MVError)?.statusCode == 404 {
                        if case .event(let shown) = self.subject {
                            self.deletedTitle = MVCalendarListBuilder.title(shown.summary)
                        }
                        self.isDeleted = true
                        self.calendarStore.forget(self.key)
                    } else {
                        self.lastFailure = MVCalendarStore.Failure(error)
                    }
                }
            }
            self.refreshTask = nil
        }
        refreshTask = task
        await task.value
    }

    /// The calendar store no longer holds the event (a removal from another device, or a month
    /// read again without it): the server says whether it is gone or only moved.
    public func calendarCopyChanged() async {
        guard queuedUid == nil, calendarStore.event(key) == nil, !isDeleted else { return }
        await refresh()
    }

    public func discardQueued(uid: String) async {
        await calendarStore.discardQueued(uid: uid)
    }

    public func showDeclined() {
        calendarStore.showsDeclined = true
    }

    /// The way back from Show declined events, on the same line.
    public func hideDeclined() {
        calendarStore.showsDeclined = false
    }
}
