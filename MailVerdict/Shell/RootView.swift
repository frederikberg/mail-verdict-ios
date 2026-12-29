import MailVerdictKit
import SwiftUI

/// The app's outermost screen: the gate, and — once connected — the one `NavigationStack` every
/// pushed `Route` lives on.
struct RootView: View {
    @State private var environment = AppEnvironment.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        content
            .preferredColorScheme(environment.colorScheme)
            .onChange(of: scenePhase) { _, newPhase in
                environment.handleScenePhaseChange(to: newPhase)
            }
            .pushCoordination(environment)
    }

    @ViewBuilder
    private var content: some View {
        switch environment.router.gate {
        case .needsConfiguration:
            SignInView(environment: environment, reason: .firstLaunch)
        case .tokenRejected:
            SignInView(environment: environment, reason: .rejected(environment.lastAuthFailure))
        case .settingUpDevice:
            if let store = environment.deviceSetup {
                DeviceSetupScreen(environment: environment, store: store).id(ObjectIdentifier(store))
            }
        case .ready:
            if let connection = environment.connection {
                ConnectedShell(environment: environment, connection: connection)
            } else {
                // `ready` without a connection should be unreachable; showing sign-in is the only
                // state a user can act on, and a blank screen is the alternative.
                SignInView(environment: environment, reason: .firstLaunch)
            }
        }
    }
}

/// Everything behind the connection gate: the navigation stack rooted at the shell's root
/// (Mailboxes, or with the calendar and contacts areas whichever of the three is on show), the
/// composer sheet, and the overlays that sit above both.
private struct ConnectedShell: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// The window's whole height, its safe areas included.
    @State private var windowHeight: CGFloat = 0

    var body: some View {
        ZStack {
            NavigationStack(path: Bindable(environment).navigationPath) {
                ShellRoot(environment: environment, connection: connection)
                    .navigationDestination(for: Route.self) { route in
                        destination(for: route)
                    }
            }
            .modifier(CalendarQuickSheetPresenter(environment: environment, connection: connection))
            .modifier(LetDeviceInPresenter(environment: environment, connection: connection))
            .onChange(of: environment.navigationPath) { _, path in
                // A path someone set to an area's root shows that area rather than pushing it.
                if let normalized = environment.shell.normalized(path) {
                    environment.navigationPath = normalized
                    return
                }
                environment.persistNavigationPath()
            }
            .onChange(of: ShortcutInbox.shared.pending, initial: true) { _, target in
                guard let target else { return }
                ShortcutInbox.shared.pending = nil
                environment.open(target)
            }

            ToastOverlay(store: environment.toasts, lift: overlayLift)

            UndoSendCapsule(environment: environment, connection: connection, lift: overlayLift)
        }
        .environment(\.mvImageLoader, connection.imageLoader)
        .environment(\.mvApiClient, connection.apiClient)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
        } action: { height in
            windowHeight = height
        }
        .onChange(of: isShortWindow, initial: true) { _, short in environment.shell.isShortWindow = short }
        .sheet(item: Bindable(environment).presentedCompose) { intent in
            ComposerScreen(intent: intent, environment: environment, connection: connection)
        }
        .task {
            ReaderWebKit.prewarm(
                resources: MVReaderResourceLoader(api: connection.apiClient, offlineCache: connection.offlineCache))
        }
        // A cold start: deletes held when the app was last closed are sent.
        .task { await environment.sendLeftoverDeletes() }
        #if DEBUG
            .task {
                navigateToFixtureScreenshotTargetIfNeeded()
            }
        #endif
    }

    private var isShortWindow: Bool {
        MVShortWindow.isShort(height: Double(windowHeight), verticalSizeClassIsCompact: verticalSizeClass == .compact)
    }

    /// What floats at the bottom (a toast, the undo-send capsule) sits above whatever has buttons there:
    /// the shell's bar, where that is the slot the root screens keep for it, or a screen's own.
    private var overlayLift: CGFloat {
        if environment.shell.barShows(path: environment.navigationPath) { return CGFloat(environment.shell.barHeight) }
        return standsOverToolbar ? Self.toolbarHeight : 0
    }

    /// The height of the system's bottom bar above the safe area, which floats over the content.
    private static let toolbarHeight: CGFloat = 56

    /// The screens with buttons at the bottom edge: a message there would lie on the next tap.
    private var standsOverToolbar: Bool {
        switch environment.navigationPath.last {
        case .list, .reader: return true
        case nil: return environment.shell.shownArea == .mail && environment.shell.mailboxesKeepsItsBar
        default: return false
        }
    }

    #if DEBUG
        /// Fixture mode's own navigation trigger — `-MVFixtureScreen <id>` names a
        /// `ScreenshotRegistry` entry, and a `.route`/`.compose` entry needs this push or sheet
        /// presentation before its destination screen can ever appear and report itself ready.
        /// `.root` needs nothing: Mailboxes is already on screen. Never reports readiness
        /// itself — that stays the destination screen's own job (`View.screenshotReady*`), so a
        /// navigation that silently fails to land still times out `/screen/current` instead of
        /// lying about it.
        private func navigateToFixtureScreenshotTargetIfNeeded() {
            guard MVFixtureLaunch.isEnabled(), let targetId = MVFixtureLaunch.targetScreenId() else { return }
            DebugLogBuffer.shared.append(.info, "navigation", "fixture target resolved: \(targetId)")
            guard let entry = ScreenshotRegistry.entry(id: targetId) else {
                DebugLogBuffer.shared.append(
                    .info, "navigation", "fixture target '\(targetId)': no matching registry entry")
                return
            }
            DebugLogBuffer.shared.append(
                .info, "navigation", "fixture target '\(targetId)': entry found, destination=\(entry.destination)")
            FixtureOrientation.turn(landscape: entry.landscape || MVFixtureLaunch.isLandscape())
            switch entry.destination {
            case .root, .area:
                // Mailboxes is on screen already; an area's root was restored at launch, the way a
                // cold start restores it (`ShellScreenshots.prepareLaunch`).
                break
            case .route(let route):
                environment.navigationPath = [route]
                DebugLogBuffer.shared.append(
                    .info, "navigation",
                    "fixture target '\(targetId)': navigationPath set to \(environment.navigationPath)")
            case .compose(let intent):
                environment.presentedCompose = intent
            case .deviceSetup:
                environment.showDeviceSetupForScreenshot()
            }
        }
    #endif

    @ViewBuilder
    private func destination(for route: Route) -> some View {
        switch route {
        case .list(let scope, let aroundMessageId):
            MailListScreen(
                scope: scope, aroundMessageId: aroundMessageId, environment: environment, connection: connection)
        case .reader(let context):
            ReaderScreen(context: context, environment: environment, connection: connection)
        case .search(let initialQuery):
            SearchScreen(initialQuery: initialQuery, environment: environment, connection: connection)
        case .mailSearch(let context):
            SearchScreen(initialQuery: nil, initialContext: context, environment: environment, connection: connection)
        case .spamReview:
            SpamReviewScreen(environment: environment, connection: connection)
        case .orders:
            OrdersScreen(environment: environment, connection: connection)
        case .order(let orderId):
            OrderDetailScreen(orderId: orderId, environment: environment, connection: connection)
        case .notifications:
            NotificationsScreen(environment: environment, connection: connection)
        case .settings:
            SettingsScreen(environment: environment, connection: connection)
        case .settingsCategory(let category):
            SettingsCategoryScreen(category: category, environment: environment, connection: connection)
        case .unifiedViews:
            #if DEBUG
                let _ = DebugLogBuffer.shared.append(.info, "navigation", "destination(for:) building .unifiedViews")
            #endif
            UnifiedViewsScreen(environment: environment, connection: connection)
        case .accountOrder:
            AccountOrderScreen(environment: environment, connection: connection)
        case .notificationSettings:
            NotificationSettingsScreen(environment: environment, connection: connection)
        case .accounts:
            AccountsScreen(environment: environment, connection: connection)
        case .account(let accountId):
            #if DEBUG
                let _ = DebugLogBuffer.shared.append(
                    .info, "navigation", "destination(for:) building .account(\(accountId))")
            #endif
            AccountDetailScreen(accountId: accountId, environment: environment, connection: connection)
        case .folderOrder(let accountId):
            FolderOrderScreen(accountId: accountId, environment: environment, connection: connection)
        case .imageExceptions(let accountId):
            ImageExceptionsScreen(accountId: accountId, environment: environment, connection: connection)
        case .identities(let accountId):
            IdentitiesScreen(accountId: accountId, environment: environment, connection: connection)
        case .rules:
            RulesScreen(environment: environment, connection: connection)
        case .security:
            SecurityScreen(environment: environment, connection: connection)
        case .operatorView:
            OperatorViewScreen(environment: environment, connection: connection)
        case .accessKeys:
            AccessKeysScreen(environment: environment, connection: connection)
        case .assistant:
            AssistantChatListScreen(environment: environment, connection: connection)
        case .assistantChat(let chatId):
            AssistantChatScreen(chatId: chatId, environment: environment, connection: connection)
        case .assistantSetup:
            AssistantSetupScreen(environment: environment, connection: connection)
        case .assistantSettings:
            AssistantSettingsScreen(environment: environment, connection: connection)
        case .contacts where allows(route):
            ContactsScreen(environment: environment, connection: connection)
        case .contactsSearch where allows(route):
            ContactsScreen(environment: environment, connection: connection, placement: .search)
        case .person(let ref) where allows(route):
            PersonScreen(ref: ref, environment: environment, connection: connection)
        case .contactGroup(let name) where allows(route):
            ContactGroupScreen(name: name, environment: environment, connection: connection)
        case .calendar where allows(route):
            CalendarScreen(environment: environment, connection: connection)
        case .calendarEvent(let key) where allows(route):
            CalendarEventPage(key: key, environment: environment, connection: connection)
        case .calendarSetup where allows(route):
            AreasSetupScreen(environment: environment, connection: connection)
        case .calendarServers where allows(route):
            CalendarServersScreen(environment: environment, connection: connection)
        case .calendarInvitations where allows(route):
            CalendarInvitationsScreen(environment: environment, connection: connection)
        case .calendarSearch where allows(route):
            CalendarSearchScreen(environment: environment, connection: connection)
        case .calendarSettings where allows(route):
            CalendarSettingsScreen(environment: environment, connection: connection)
        case .calendarPage(let id) where allows(route):
            CalendarPageScreen(calendarId: id, environment: environment, connection: connection)
        case .calendar, .calendarEvent, .calendarInvitations, .calendarSearch, .calendarSettings,
            .calendarPage, .calendarSetup, .contacts, .contactsSearch, .person, .contactGroup, .addressBooks,
            .calendarServers:
            // A destination of the two areas the gate refuses here (no longer offered, the last
            // calendar server gone) draws nothing; the shell takes it off the path.
            EmptyView()
        }
    }

    /// The calendar and contacts screens draw only where the gate allows: with the areas reachable
    /// (the set-up page: offered), or in a fixture run.
    private func allows(_ route: Route) -> Bool {
        #if DEBUG
            let fixtureMode = MVFixtureLaunch.isEnabled()
        #else
            let fixtureMode = false
        #endif
        return environment.shell.allows(route, fixtureMode: fixtureMode)
    }
}
