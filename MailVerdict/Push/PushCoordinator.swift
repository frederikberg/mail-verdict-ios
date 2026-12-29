import Foundation
import MailVerdictKit
import Push
import PushEnvelope
import SwiftUI
import UIKit
import UserNotifications

/// The app side of native push in one place: what the app delegate, the notification centre's
/// callbacks, the shell and the settings screen all call.
///
/// Every decision — when to register, what to withdraw, where a tap leads — is made in the `Push`
/// package, where it is tested on Linux. This holds what needs UIKit or `UserNotifications`, and
/// the wiring between them.
@MainActor
final class PushCoordinator {
    static let shared = PushCoordinator()

    private let records = PushRecordStore()
    /// The shell's environment once it exists. A background launch — a silent read-sync wake, Mark
    /// as Read on a notification — has none and builds a short-lived one, which reads the same
    /// stored server URL and credential the shell would.
    private weak var attachedEnvironment: AppEnvironment?
    /// This launch's APNs token, handed over after `registerForRemoteNotifications()`.
    private var apnsToken: String?
    private var pendingTap: (target: PushTapTarget, userInfo: [String: String])?
    private var isRefreshing = false
    private var settings: (origin: String, store: NotificationSettingsStore)?
    /// Stands in for the shell while none is attached. Its live-event stream and its intent ledger
    /// are both closed at once: background work needs only the API client, a stream nobody reads
    /// would stay open, and a second ledger would deliver — and re-count the attempts of — the same
    /// stored actions the shell's own ledger is delivering.
    private var backgroundEnvironment: AppEnvironment?
    private weak var subscribedHub: LiveEventHub?
    private var hubToken: MVSubscriptionToken?

    #if DEBUG
        /// Fixture mode's stand-in for the system permission, which a simulator run cannot grant.
        var fixtureAuthorization: PushAuthorization?
    #endif

    private struct Context {
        let origin: String
        let backend: MVApiClient
    }

    private func context() -> Context? {
        let environment = attachedEnvironment ?? makeBackgroundEnvironment()
        guard let connection = environment.connection else { return nil }
        return Context(origin: Self.serverOrigin(environment), backend: connection.apiClient)
    }

    private func makeBackgroundEnvironment() -> AppEnvironment {
        if let backgroundEnvironment { return backgroundEnvironment }
        let environment = AppEnvironment()
        environment.connection?.liveEventHub.disconnect()
        environment.connection?.intentLedger.stop()
        backgroundEnvironment = environment
        return environment
    }

    static func serverOrigin(_ environment: AppEnvironment) -> String {
        PushServerOrigin.origin(of: environment.backendURL) ?? environment.backendURL
    }

    // MARK: Lifecycle

    /// Re-asks APNs for this install's token when notifications are on and permitted. Never shows
    /// a prompt, so it is safe on every launch; the token's arrival is what may refresh.
    func applicationDidLaunch() async {
        PushKeychain.migrateFromLegacyGroupIfNeeded()
        let categories = Set([Self.mailCategory()] + Self.calendarCategories())
        UNUserNotificationCenter.current().setNotificationCategories(categories)
        guard await authorization() == .authorized, let context = context(),
            records.load(serverOrigin: context.origin)?.isEnabled == true
        else {
            return
        }
        UIApplication.shared.registerForRemoteNotifications()
    }

    /// Called again whenever the shell's connection changes, since a new connection brings a new
    /// live-event hub to listen to.
    func attach(_ environment: AppEnvironment) {
        attachedEnvironment = environment
        backgroundEnvironment = nil
        CalendarNotifications.shared.attach(environment)
        let hub = environment.connection?.liveEventHub
        if hub !== subscribedHub {
            if let subscribedHub, let hubToken { subscribedHub.unsubscribe(hubToken) }
            subscribedHub = hub
            hubToken = hub?.subscribe(self)
        }
        consumePendingTap()
        publishDebugState()
    }

    func didBecomeActive() async {
        await reconcile()
        await refreshIfNeeded()
        await CalendarNotifications.shared.refresh(readServer: false)
    }

    /// The server's silent read-sync push, which the server also sends when an event with a
    /// reminder in the next two days changed, and the first step after a restart that locked it. The
    /// push says nothing about which, and unlocking a server that does not need it changes nothing, so
    /// that comes first every time.
    func backgroundWake() async {
        let environment = attachedEnvironment ?? makeBackgroundEnvironment()
        if case .unlocked = await environment.connection?.deviceAccess.unlock() { serverWasUnlocked() }
        await reconcile()
        // A wake that launched the app has no shell yet: the calendar is read with the stand-in.
        if attachedEnvironment == nil { CalendarNotifications.shared.attach(makeBackgroundEnvironment()) }
        await CalendarNotifications.shared.refresh(readServer: true)
    }

    /// Takes back the notice that asked for this phone: it is settled.
    func serverWasUnlocked() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [UnlockWake.collapseId])
    }

    // MARK: Registration

    func beginRegistration() {
        UIApplication.shared.registerForRemoteNotifications()
    }

    func didReceive(apnsToken token: String) {
        apnsToken = token
        publishDebugState()
        Task { await refreshIfNeeded() }
    }

    func registrationFailed(_ message: String) {
        guard let context = context(), var record = records.load(serverOrigin: context.origin), record.isEnabled,
            !record.isRegistered
        else {
            return
        }
        record.lastError = message
        records.save(record, serverOrigin: context.origin)
        publishDebugState()
        Task { await settings?.store.reload() }
    }

    /// Registers when `PushRefreshPolicy` says so, which on most calls it does not.
    func refreshIfNeeded() async {
        guard !isRefreshing, let token = apnsToken, let context = context(),
            var record = records.load(serverOrigin: context.origin),
            PushRefreshPolicy.needsRefresh(record, apnsToken: token, now: Date())
        else {
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }

        let service = PushRegistrationService(backend: context.backend, installations: PushKeychainInstallationStore())
        do {
            record = try await service.register(
                apnsToken: token, serverOrigin: context.origin, record: record,
                timeZone: CalendarNotifications.shared.registrationTimeZone)
        } catch {
            record.lastError = (error as? PushRegistrationFailure)?.userMessage ?? error.mvUserMessage
        }
        // Turned off while the registration was in flight: that choice stands.
        guard records.load(serverOrigin: context.origin)?.isEnabled == true else { return }
        records.save(record, serverOrigin: context.origin)
        publishDebugState()
        await settings?.store.reload()
        await CalendarNotifications.shared.syncServer()
    }

    func unregister(_ record: PushRegistrationRecord, origin: String, backend: MVApiClient) async throws {
        try await PushRegistrationService(backend: backend, installations: PushKeychainInstallationStore())
            .unregister(serverOrigin: origin, record: record)
        try? await UNUserNotificationCenter.current().setBadgeCount(0)
        publishDebugState()
    }

    // MARK: Permission

    func authorization() async -> PushAuthorization {
        #if DEBUG
            if let fixtureAuthorization { return fixtureAuthorization }
        #endif
        let current = await UNUserNotificationCenter.current().notificationSettings()
        switch current.authorizationStatus {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        default: return .authorized
        }
    }

    func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]))
            ?? false
    }

    // MARK: Settings screen

    /// One store per server, shared by the screen and its fixture-mode screenshot step.
    func settingsStore(environment: AppEnvironment, connection: AppEnvironment.Connection) -> NotificationSettingsStore
    {
        let origin = Self.serverOrigin(environment)
        if let settings, settings.origin == origin { return settings.store }

        let backend = connection.apiClient
        let store = NotificationSettingsStore(
            dependencies: .init(
                backend: backend, records: records, serverOrigin: origin,
                authorization: { await PushCoordinator.shared.authorization() },
                requestAuthorization: { await PushCoordinator.shared.requestAuthorization() },
                beginRegistration: { PushCoordinator.shared.beginRegistration() },
                unregister: { record in
                    try await PushCoordinator.shared.unregister(record, origin: origin, backend: backend)
                },
                deviceName: { MVThisDevice.name() },
                renamed: { name in
                    MVThisDevice.remember(name)
                    try? await backend.renameThisSetUpDevice(to: name)
                }
            ))
        settings = (origin, store)
        return store
    }

    /// This phone was renamed in Security: the notification devices and everything sent from now on
    /// call it the same.
    func renamedInSecurity(to name: String, environment: AppEnvironment, connection: AppEnvironment.Connection) async {
        MVThisDevice.remember(name)
        if let subscriptionId = registeredSubscriptionId(for: environment) {
            _ = try? await connection.apiClient.updateSubscription(id: subscriptionId, .label(name))
        }
        await settings?.store.reload()
    }

    // MARK: Delivered notifications

    private static func mailCategory() -> UNNotificationCategory {
        // No `.foreground`: marking read runs in the background with the stored credential, and
        // the server's read-sync then clears the same banner on every other device.
        let markRead = UNNotificationAction(
            identifier: PushNotificationKeys.markReadAction, title: "Mark as Read", options: [])
        return UNNotificationCategory(
            identifier: PushNotificationKeys.mailCategory, actions: [markRead], intentIdentifiers: [], options: [])
    }

    /// The calendar's categories, registered with the mail's in the one call that replaces the set.
    /// Their buttons open the app where something is chosen (a meeting, the maps app, the reply
    /// confirmation); Remind in 10 min stays in the background.
    private static func calendarCategories() -> [UNNotificationCategory] {
        let later = UNNotificationAction(
            identifier: PushNotificationKeys.remindLaterAction, title: "Remind in 10 min", options: [])
        let join = UNNotificationAction(
            identifier: PushNotificationKeys.joinAction, title: "Join", options: [.foreground])
        let directions = UNNotificationAction(
            identifier: PushNotificationKeys.directionsAction, title: "Directions", options: [.foreground])
        let accept = UNNotificationAction(
            identifier: PushNotificationKeys.acceptAction, title: "Accept", options: [.foreground])
        let decline = UNNotificationAction(
            identifier: PushNotificationKeys.declineAction, title: "Decline", options: [.foreground])
        func category(_ id: String, _ actions: [UNNotificationAction]) -> UNNotificationCategory {
            UNNotificationCategory(identifier: id, actions: actions, intentIdentifiers: [], options: [])
        }
        return [
            category(PushNotificationKeys.reminderJoinCategory, [join, later]),
            category(PushNotificationKeys.reminderDirectionsCategory, [directions, later]),
            category(PushNotificationKeys.reminderCategory, [later]),
            category(PushNotificationKeys.invitationCategory, [accept, decline]),
        ]
    }

    /// Withdraws banners whose alert is gone and sets the badge from the server.
    func reconcile() async {
        guard let context = context() else { return }
        let record = records.load(serverOrigin: context.origin)
        let center = UNUserNotificationCenter.current()
        let delivered = await center.deliveredNotifications().map {
            DeliveredNotification(identifier: $0.request.identifier, userInfo: $0.request.content.userInfo)
        }
        let outcome = await PushReconciler(backend: context.backend).reconcile(
            delivered: delivered, notificationsEnabled: record?.isEnabled == true,
            subscriptionId: record?.subscriptionId)
        if !outcome.identifiersToRemove.isEmpty {
            center.removeDeliveredNotifications(withIdentifiers: outcome.identifiersToRemove)
        }
        if let badge = outcome.badge {
            try? await center.setBadgeCount(badge)
        }
        if outcome.subscriptionLost { await forgetLostSubscription(record?.subscriptionId, origin: context.origin) }
    }

    /// The server dropped this device's row, or it is someone else's now: registering again is
    /// the only way pushes resume, and `PushRefreshPolicy` registers a record without an id.
    private func forgetLostSubscription(_ lost: UUID?, origin: String) async {
        guard var record = records.load(serverOrigin: origin), record.subscriptionId == lost else { return }
        record.subscriptionId = nil
        records.save(record, serverOrigin: origin)
        publishDebugState()
        await refreshIfNeeded()
    }

    /// This device's subscription while registered with `environment`'s server: what scopes the
    /// bell in Mailboxes to the number the icon shows.
    func registeredSubscriptionId(for environment: AppEnvironment) -> UUID? {
        guard let record = records.load(serverOrigin: Self.serverOrigin(environment)), record.isRegistered else {
            return nil
        }
        return record.subscriptionId
    }

    /// APNs is the one source of banners — the app never raises its own from live events — so
    /// the only thing to decide in front is whether this one would announce what is on screen.
    /// The badge a push carries is the number when it was sent, so in front the icon is set from
    /// the server's current one instead.
    func presentationOptions(messageId: UUID?, chatId: UUID?) -> UNNotificationPresentationOptions {
        Task { await reconcile() }
        let path = attachedEnvironment?.navigationPath ?? []
        return PushPresentation.shouldPresent(messageId: messageId, chatId: chatId, navigationPath: path)
            ? [.banner, .list, .sound] : []
    }

    /// Parked until the shell has a connection to navigate on: a tap that launched the app arrives
    /// before there is a navigation stack, or even a signed-in user.
    func handleTap(userInfo: [String: String]) {
        pendingTap = (PushTapTarget(userInfo: userInfo), userInfo)
        consumePendingTap()
        Task { await refreshIfNeeded() }
    }

    /// A button on a calendar notification. Accept and Decline land like a tap on the event and
    /// leave the answer for its page, which opens the reply confirmation.
    func handleAction(_ action: PushNotificationAction, userInfo: [String: String]) async {
        switch action {
        case .markRead:
            await markRead(userInfo: userInfo)
        case .remindLater:
            await CalendarNotifications.shared.snooze(userInfo: userInfo)
        case .open(let url):
            _ = await UIApplication.shared.open(url)
        case .answer(let key, let accept):
            CalendarNotifications.shared.pendingAnswer = (key, accept)
            handleTap(userInfo: userInfo)
        }
    }

    func markRead(userInfo: [String: String]) async {
        guard let messageId = userInfo[PushNotificationKeys.messageId].flatMap(UUID.init(uuidString:)),
            let context = context()
        else {
            return
        }
        _ = try? await context.backend.markRead(messageId: messageId)
        await reconcile()
    }

    private func consumePendingTap() {
        guard let pending = pendingTap, let environment = attachedEnvironment,
            let connection = environment.connection
        else {
            return
        }
        pendingTap = nil
        let target = pending.target.resolved(
            calendarShown: CalendarNotifications.shared.calendarShown, userInfo: pending.userInfo)
        if let path = target.path {
            // Back from the event's page shows the calendar on its day.
            if let day = target.calendarDay {
                CalendarStoreHolder.shared.store(for: connection, serverURL: environment.backendURL).open(day)
            }
            // An invitation that reached no calendar: the list opens on its row.
            if let row = target.invitationsRow {
                CalendarListsHolder.shared.invitations(for: connection, serverURL: environment.backendURL).reveal(row)
            }
            environment.land(on: path)
            return
        }
        guard case .message(let messageId) = target else { return }
        Task {
            switch await connection.placeResolver.resolve(messageId: messageId) {
            case .route(let path):
                environment.land(on: path)
            case .notFound(let message):
                environment.toasts.show(MVToast(variant: .info, message: message))
            }
        }
    }

    // MARK: Debug

    private func publishDebugState() {
        #if DEBUG
            let context = context()
            let record = context.flatMap { records.load(serverOrigin: $0.origin) }
            let formatter = ISO8601DateFormatter()
            PushDebugState.shared.update(
                PushDebugSnapshot(
                    serverOrigin: context?.origin, enabled: record?.isEnabled ?? false,
                    registered: record?.isRegistered ?? false, hasAPNsToken: apnsToken != nil,
                    ticketExpiresAt: record?.ticketExpiresAt.map(formatter.string(from:)),
                    lastUpsertAt: record?.lastUpsertAt.map(formatter.string(from:)), lastError: record?.lastError,
                    pendingTap: pendingTap.map { "\($0.target)" }))
        #endif
    }
}

/// The shell's one hook into push: hands over its environment, and reports the app coming to the
/// front, where delivered banners are reconciled and a stale registration refreshed.
struct PushCoordination: ViewModifier {
    let environment: AppEnvironment
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task {
                PushCoordinator.shared.attach(environment)
                await PushCoordinator.shared.didBecomeActive()
            }
            .onChange(of: environment.connection == nil) { _, _ in
                PushCoordinator.shared.attach(environment)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { ReminderBackgroundRefresh.schedule() }
                guard phase == .active else { return }
                Task { await PushCoordinator.shared.didBecomeActive() }
            }
    }
}

extension View {
    func pushCoordination(_ environment: AppEnvironment) -> some View {
        modifier(PushCoordination(environment: environment))
    }
}
