import MailVerdictKit
import Push
import PushEnvelope
import SwiftUI

/// The bell — Mail and System tabs.
struct NotificationsScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: NotificationsStore
    @State private var accounts: [AccountResponse] = []
    @State private var tab: Tab = .mail

    private enum Tab: String, CaseIterable {
        case mail = "Mail"
        case system = "System"
    }

    init(environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.environment = environment
        self.connection = connection
        self._store = State(initialValue: NotificationsStore(apiClient: connection.apiClient))
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                ForEach(Tab.allCases, id: \.rawValue) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding()

            content
        }
        .navigationTitle("Notifications")
        .toolbar {
            if hasSomethingToDismissInCurrentTab {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Dismiss All") { Task { await dismissAllInCurrentTab() } }
                }
            }
        }
        .task {
            #if DEBUG
                NotificationsFixtures.activeStore = store
            #endif
            store.subscribeToLive(connection.liveEventHub)
            accounts = (try? await connection.apiClient.listAccounts()) ?? []
            await store.load()
        }
        .onDisappear { store.unsubscribeFromLive(connection.liveEventHub) }
        #if DEBUG
            .onChange(of: FixtureStage.shared.question) { _, question in
                if question == .bellSystemTab { tab = .system }
            }
            .screenshotReady(route: .notifications, environment: environment, connection: connection)
        #endif
    }

    private var hasSomethingToDismissInCurrentTab: Bool {
        switch tab {
        case .mail: return !store.mailAlerts.isEmpty
        case .system: return !store.notifications.isEmpty || !store.systemAlerts.isEmpty
        }
    }

    private func dismissAllInCurrentTab() async {
        switch tab {
        case .mail: await store.dismissAllMailAlerts()
        case .system: await store.dismissAllSystem()
        }
    }

    @ViewBuilder
    private var content: some View {
        if store.isLoading && store.mailAlerts.isEmpty && store.notifications.isEmpty {
            ProgressView()
        } else {
            switch tab {
            case .mail: mailTab
            case .system: systemTab
            }
        }
    }

    private var mailTab: some View {
        Group {
            if store.mailAlerts.isEmpty {
                EmptyStateView(systemImage: MVSymbols.bell, message: "Nothing yet")
            } else {
                List {
                    ForEach(store.mailAlerts) { alert in
                        Button {
                            openAlert(alert)
                        } label: {
                            AlertRow(alert: alert, accountName: accountName(for: alert.accountId))
                        }
                        .foregroundStyle(.primary)
                        .swipeActions {
                            Button("Dismiss") { Task { await store.dismissAlert(alert.id) } }
                        }
                    }
                }
            }
        }
    }

    private var systemTab: some View {
        Group {
            if store.systemAlerts.isEmpty && store.notifications.isEmpty {
                EmptyStateView(systemImage: MVSymbols.bell, message: "Nothing to report")
            } else {
                List {
                    ForEach(store.systemAlerts) { alert in
                        Button {
                            openAlert(alert)
                        } label: {
                            AlertRow(alert: alert, accountName: accountName(for: alert.accountId))
                        }
                        .foregroundStyle(.primary)
                        .swipeActions {
                            Button("Dismiss") { Task { await store.dismissAlert(alert.id) } }
                        }
                    }
                    ForEach(store.notifications) { notification in
                        SystemNotificationRow(
                            notification: notification, accountName: accountName(for: notification.accountId),
                            open: { environment.reopenUnsent($0) }
                        )
                        .swipeActions {
                            Button("Dismiss") {
                                Task {
                                    await store.acknowledgeNotification(
                                        accountId: notification.accountId, notificationId: notification.id
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func accountName(for accountId: UUID?) -> String? {
        guard accounts.count > 1, let accountId else { return nil }
        return accounts.first { $0.id == accountId }?.name
    }

    private func openAlert(_ alert: AlertResponse) {
        Task {
            // A waiting chat opens its chat and stays: the server resolves the alert when the
            // chat stops waiting. Other kinds name no native destination beyond their message.
            if alert.kind == PushNotificationKeys.assistantWaitingKind {
                switch PushTapTarget(alert: alert) {
                case .assistantChat(let chatId): environment.navigationPath.append(.assistantChat(chatId))
                default: environment.navigationPath.append(.assistant)
                }
                return
            }
            guard let resolution = await store.resolveAndDismiss(alert, resolver: connection.placeResolver)
            else {
                openPage(of: alert)
                return
            }
            switch resolution {
            case .route(let routes):
                environment.navigationPath.append(contentsOf: routes)
            case .notFound(let toastMessage):
                environment.toasts.show(MVToast(variant: .error, message: toastMessage))
            }
        }
    }

    /// A row naming no message leads where its address says, as a tap on its push does.
    private func openPage(of alert: AlertResponse) {
        let target = PushTapTarget(alert: alert)
            .resolved(calendarShown: CalendarNotifications.shared.calendarShown, userInfo: [:])
        switch target {
        case .mailboxes: environment.navigationPath = []
        case .calendarDay, .contacts, .accounts:
            if let day = target.calendarDay {
                CalendarStoreHolder.shared.store(for: connection, serverURL: environment.backendURL).open(day)
            }
            environment.navigationPath.append(contentsOf: target.path ?? [])
        default: break
        }
    }
}

private struct AlertRow: View {
    let alert: AlertResponse
    let accountName: String?

    private var isSystem: Bool { !NotificationsSupport.isMailAlertKind(alert.kind) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(alert.title ?? "(no subject)").font(.subheadline).lineLimit(isSystem ? 3 : 1)
                Spacer()
                Text(MVDateFormat.relativeDate(alert.deliveredAt ?? alert.createdAt)).font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let body = alert.body {
                // A system alert's sentence is the message itself; a mail's is a preview.
                Text(body).font(.caption).foregroundStyle(.secondary).lineLimit(isSystem ? 6 : 1)
            }
            if let accountName {
                Chip(text: accountName, tint: .secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct SystemNotificationRow: View {
    let notification: NotificationResponse
    let accountName: String?
    let open: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(NotificationsSupport.title(of: notification)).font(.subheadline)
                Spacer()
                Text(MVDateFormat.relativeDate(notification.createdAt)).font(.caption).foregroundStyle(.secondary)
            }
            if let subject = NotificationsSupport.subject(of: notification) {
                Text("“\(subject)”").font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            if let error = mvMailServerProblem(errorClass: notification.errorClass, text: notification.error) {
                Text(error).font(.caption).foregroundStyle(notification.headline == nil ? .red : .secondary)
            }
            if MVUnsentNotice.isUnsentMail(notification), let outboxId = notification.outboxId {
                Button {
                    open(outboxId)
                } label: {
                    Text("Open").fontWeight(.semibold).frame(minWidth: 44, minHeight: 32, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .font(.subheadline)
                .buttonStyle(.borderless)
                .accessibilityIdentifier("notification-open-unsent")
            }
            if NotificationsSupport.showsUnappliedNote(for: notification) {
                Text("The app still shows this change, but the mail server does not have it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let accountName {
                Chip(text: accountName, tint: .secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
