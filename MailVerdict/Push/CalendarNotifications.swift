import Foundation
import MailVerdictKit
import Observation
import Push
import PushEnvelope
import UserNotifications

/// The calendar's notifications on this phone: its own copies of the next 48 hours of reminders,
/// the two device switches and their copy on the server, and the answer a notification's Accept
/// or Decline opens. Every decision is made in the `Push` package (`MVReminderPlan`,
/// `MVReminderScheduler`, `MVCalendarNotificationSettings`); this wires them to the calendar
/// store, the notification centre and the shell.
///
/// Nothing here acts while the calendar does not show: such a phone schedules nothing, sends
/// nothing new to the server and is sent nothing new.
@MainActor
@Observable
final class CalendarNotifications {
    static let shared = CalendarNotifications()

    /// This server's switches; `nil` while signed out.
    private(set) var settings: MVCalendarNotificationSettings?
    /// An Accept or Decline tapped on a notification, for the event page it opened.
    var pendingAnswer: (key: MVEventKey, accept: Bool)?

    @ObservationIgnored private var settingsOrigin: String?
    @ObservationIgnored private weak var environment: AppEnvironment?
    private let scheduler = MVReminderScheduler(
        center: SystemNotificationCenter(), shown: KeychainShownList())
    @ObservationIgnored private weak var watchedStore: MVCalendarStore?
    @ObservationIgnored private var rebuildTask: Task<Void, Never>?
    @ObservationIgnored private var zoneObserver: (any NSObjectProtocol)?

    /// Set once the phone scheduled anything, so a phone that never did is never asked to clear.
    private static let scheduledKey = "mv.reminders.scheduled"

    var calendarShown: Bool {
        #if DEBUG
            if MVFixtureLaunch.isEnabled() { return false }
        #endif
        return environment?.shell.areasAreReachable == true
    }

    // MARK: Lifecycle

    func attach(_ environment: AppEnvironment) {
        self.environment = environment
        guard let connection = environment.connection else {
            settings = nil
            settingsOrigin = nil
            return
        }
        let origin = PushCoordinator.serverOrigin(environment)
        if settingsOrigin != origin {
            settingsOrigin = origin
            let made = MVCalendarNotificationSettings(
                dependencies: .init(
                    backend: connection.apiClient, records: PushRecordStore(), serverOrigin: origin,
                    defaults: .standard,
                    authorization: { await PushCoordinator.shared.authorization() },
                    requestAuthorization: { await PushCoordinator.shared.requestAuthorization() }))
            made.onChange = { [weak self] in self?.rebuildSoon(delay: .zero) }
            settings = made
        }
        observeZone()
    }

    /// On every foreground and every silent wake. A wake reads the calendar from the server first:
    /// the app was not listening while it was suspended.
    func refresh(readServer: Bool) async {
        guard let settings, let environment, let connection = environment.connection else { return }
        await settings.refreshState()
        guard calendarShown else {
            if UserDefaults.standard.bool(forKey: Self.scheduledKey) {
                await scheduler.rebuild(nil)
                UserDefaults.standard.set(false, forKey: Self.scheduledKey)
            }
            return
        }
        await settings.syncServer(calendarShown: true)
        let store = CalendarStoreHolder.shared.store(for: connection, serverURL: environment.backendURL)
        watch(store)
        if settings.remindersOn {
            if readServer { await store.refresh() } else { await store.load() }
        }
        await rebuild(store)
    }

    /// After a registration: the server's row follows the person's choice and the phone's zone.
    func syncServer() async {
        await settings?.syncServer(calendarShown: calendarShown)
    }

    /// The zone the registration carries: only a phone that shows the calendar tells the server.
    var registrationTimeZone: String? {
        calendarShown ? TimeZone.current.identifier : nil
    }

    func signedOut() {
        settings?.forget()
        settings = nil
        settingsOrigin = nil
        pendingAnswer = nil
        rebuildTask?.cancel()
        guard UserDefaults.standard.bool(forKey: Self.scheduledKey) else { return }
        UserDefaults.standard.set(false, forKey: Self.scheduledKey)
        let scheduler = scheduler
        Task { await scheduler.rebuild(nil) }
    }

    #if DEBUG
        /// A fixture run's choice for this phone, read as if the app had just started with it.
        func installFixture(_ choice: MVCalendarNotificationSettings.Choice, environment: AppEnvironment) async {
            let origin = PushCoordinator.serverOrigin(environment)
            if let data = try? JSONEncoder().encode(choice) {
                UserDefaults.standard.set(data, forKey: MVCalendarNotificationSettings.storageKey(origin))
            }
            settingsOrigin = nil
            attach(environment)
            await settings?.refreshState()
        }
    #endif

    // MARK: Actions on a notification

    func snooze(userInfo: [String: String]) async {
        await scheduler.snooze(userInfo: userInfo)
    }

    // MARK: Rebuilding

    /// Any change to the calendar the phone holds (a sync, a live event, a write, the queue)
    /// rebuilds the window, folded over a second.
    private func watch(_ store: MVCalendarStore) {
        guard watchedStore !== store else { return }
        watchedStore = store
        arm(store)
    }

    private func arm(_ store: MVCalendarStore) {
        withObservationTracking {
            _ = store.cache
            _ = store.queue
            _ = store.heldDeletes
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.watchedStore === store else { return }
                self.arm(store)
                self.rebuildSoon(delay: .seconds(1))
            }
        }
    }

    private func rebuildSoon(delay: Duration) {
        rebuildTask?.cancel()
        rebuildTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, let store = self.watchedStore else { return }
            await self.rebuild(store)
        }
    }

    private func rebuild(_ store: MVCalendarStore) async {
        guard let settings, calendarShown else { return }
        let now = Date()
        let input = MVReminderScheduler.Input(
            events: store.remindableEvents, queue: store.queue,
            windowIsKnown: store.hasLoadedCopy && Self.windowIsKnown(store.cache, now: now),
            remindersOn: settings.remindersOn, mayNotify: settings.authorization == .authorized)
        await scheduler.rebuild(input)
        UserDefaults.standard.set(true, forKey: Self.scheduledKey)
    }

    /// The months a reminder in the window can belong to: its event starts at most two weeks after
    /// the window ends, the furthest ahead the server reads for reminders.
    private static func windowIsKnown(_ cache: MVCalendarCache, now: Date) -> Bool {
        let zone = TimeZone.current
        let first = MVWallClock(now, in: zone).day.calendarMonth
        let last = MVWallClock(now.addingTimeInterval(MVReminderPlan.horizon + 14 * 86400), in: zone).day.calendarMonth
        var month = first
        while month <= last {
            if !cache.isKnown(month) { return false }
            month = month.adding(months: 1)
        }
        return true
    }

    /// "On the day at 09:00" means 09:00 where the person is now: the server is told at once.
    private func observeZone() {
        guard zoneObserver == nil else { return }
        zoneObserver = NotificationCenter.default.addObserver(
            forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in
                await CalendarNotifications.shared.refresh(readServer: false)
            }
        }
    }
}

/// The notification centre as the scheduler sees it.
private struct SystemNotificationCenter: MVLocalNotificationCenter {
    func pending() async -> [(identifier: String, userInfo: [String: String])] {
        await UNUserNotificationCenter.current().pendingNotificationRequests().map { request in
            (identifier: request.identifier, userInfo: Self.strings(request.content.userInfo))
        }
    }

    func add(_ reminder: MVLocalReminder) async {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.body
        content.sound = .default
        if let category = reminder.categoryIdentifier { content.categoryIdentifier = category }
        if let thread = reminder.threadIdentifier { content.threadIdentifier = thread }
        content.interruptionLevel = Self.level(reminder.interruption)
        content.userInfo = reminder.userInfo
        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: max(1, reminder.deliverAt.timeIntervalSinceNow), repeats: false)
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: reminder.identifier, content: content, trigger: trigger))
    }

    func removePending(_ identifiers: [String]) {
        guard !identifiers.isEmpty else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func delivered() async -> [(identifier: String, userInfo: [String: String])] {
        await UNUserNotificationCenter.current().deliveredNotifications().map { notification in
            (identifier: notification.request.identifier, userInfo: Self.strings(notification.request.content.userInfo))
        }
    }

    /// The string pairs a notification carries; everything this code writes there is a string.
    private static func strings(_ userInfo: [AnyHashable: Any]) -> [String: String] {
        var info: [String: String] = [:]
        for (key, value) in userInfo {
            if let key = key as? String, let value = value as? String { info[key] = value }
        }
        return info
    }

    func removeDelivered(_ identifiers: [String]) {
        guard !identifiers.isEmpty else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    private static func level(_ interruption: PushInterruption) -> UNNotificationInterruptionLevel {
        switch interruption {
        case .passive: return .passive
        case .active: return .active
        case .timeSensitive: return .timeSensitive
        }
    }
}

/// The shown list, where the notification extension reads it.
private struct KeychainShownList: MVReminderShownStoring {
    func load() -> [ReminderShownEntry] { ReminderShownKeychain.load() }
    func save(_ entries: [ReminderShownEntry]) { ReminderShownKeychain.save(entries) }
}
