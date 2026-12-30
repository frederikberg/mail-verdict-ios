import Foundation
import MailVerdictKit
import Observation
import Push
import PushEnvelope
import SwiftUI
import UIKit

/// Where the app's connection lives.
///
/// One place builds the API client, so the request factory's guarantee — that base URL and
/// credential are owned in exactly one spot — cannot be lost by a second construction site.
///
/// Credentials are held here rather than read from the Keychain per request: a Keychain lookup on
/// every call is both slow and a second source of truth for what the app is currently signed in
/// as.
@Observable
@MainActor
final class AppEnvironment {

    /// The app's one environment.
    ///
    /// 🚨 Building one is not free and not repeatable: it opens the live stream and starts the
    /// intent ledger draining the actions stored for this server. SwiftUI evaluates a `@State`
    /// property's initial value every time the view struct is instantiated, which is far more
    /// often than once — so `@State var environment = AppEnvironment()` quietly accumulates live
    /// streams and ledgers, each of which outlives the instance SwiftUI discarded. Everything that
    /// needs the environment reads this.
    static let shared = AppEnvironment()

    private(set) var router: Router
    private(set) var connection: Connection?
    /// The token set the connection sends, kept so a sign-out can revoke it as it is by then.
    private var tokenHolder: MVOidcTokenHolder?
    /// What speaks for the sign-in held now, during set-up as well, so that a sign-out ends it from there too.
    private var apiClient: MVApiClient?
    /// The way from the sign-in to a phone that has its own way in; there while the gate is
    /// `.settingUpDevice`.
    private(set) var deviceSetup: MVDeviceSetupStore?
    /// The second proof of the connection in use, or of the one being set up. An event from another
    /// one is about a connection that is gone.
    private var deviceAccess: MVDeviceAccess?
    private let deviceKeys: any DeviceKeyStoring

    /// Set when the backend refused the stored credential, so the shell can offer a way back that
    /// is distinct from first launch.
    private(set) var lastAuthFailure: String?

    var backendURL: String {
        didSet { defaults.set(backendURL, forKey: Self.backendURLKey) }
    }

    /// The `NavigationStack`'s own path — restored from `MVPersistedPath` at launch (already
    /// stripped of any trailing reader, so cold launch is never deeper than the list) and saved
    /// back on every change by whoever owns the stack (`RootView`).
    var navigationPath: [Route]

    /// The composer's one sheet-presentation slot — `nil` means no composer is showing. Every
    /// entry point (compose buttons, Reply/Reply All/Forward, a `mailto:` link, a collapsed
    /// draft, Undo Send, "New Message to…") sets this rather than pushing a `Route`, since a
    /// composer is a modal, not a navigation destination.
    var presentedCompose: ComposeIntent?
    /// The view a shortcut asked the orders screen to show; the screen takes it and clears it.
    var requestedOrderView: OrderViewState?
    /// The chat whose message field should take the keyboard once it shows; the chat screen
    /// takes it and clears it.
    var focusesComposerOf: UUID?
    /// The kind the assistant's set-up form opens on when something asked for one (the calendar
    /// set-up page asks for calendars and contacts); the form takes it and clears it.
    var requestedSetupKind: AssistantSetupForm.Kind?

    /// Which root shows under the stack (Mailboxes, the calendar, the contacts list), whether the
    /// bottom bar shows, and where a path from outside lands.
    let shell: MVShell

    let toasts = MVToastStore()

    /// Device-local, applied to the whole window (Settings > Appearance) — `nil` means "follow
    /// the system", which is also the default before anyone has ever changed it. Stored rather
    /// than read through from `UserDefaults`, so the window and the picker see a change.
    var colorScheme: ColorScheme? {
        didSet { defaults.set(Self.string(from: colorScheme), forKey: Self.colorSchemeKey) }
    }

    /// Whether the dark theme also draws mail dark (Settings > Appearance > Dark Theme Also
    /// Darkens Mail) — device-local beside the theme, on until switched off. Off, every mail is
    /// shown in its original colours, which the reader's per-message switch can still change.
    var darkensMail: Bool {
        didSet { defaults.set(darkensMail, forKey: Self.darkensMailKey) }
    }

    private let defaults: UserDefaults
    private let credentials: MVKeychainCredentialStore

    /// Everything that only exists once the app has somewhere to talk to. Grows with the
    /// mail/account stores as they are built; for now it is the plumbing those will sit on.
    struct Connection {
        let requestFactory: MVRequestFactory
        let apiClient: MVApiClient

        /// The one SSE connection for the whole app — every store subscribes to this instance
        /// rather than opening its own, since the backend's event ring has no notion of "this
        /// stream is for screen X".
        let liveEventHub: LiveEventHub

        /// Shared so every `AvatarView` reads from the same in-memory cache rather than each
        /// re-fetching the same sender's photo.
        let imageLoader: MVAuthenticatedImageLoader

        /// Which unified views contain a given folder — one instance for the whole app, updated
        /// by `MailboxesStore` on every load, so `placeResolver` below always resolves "was the
        /// last view unified" against the same membership data Mailboxes itself is showing,
        /// whichever screen asks.
        let membership: MailboxesUnifiedMembership

        /// The one place a message id becomes a path — a notification tap, a push tap and
        /// "Show in Folder" all resolve through this instance rather than each building its own,
        /// so the three can never land a message in different places for the same input.
        let placeResolver: MVMessagePlaceResolver

        /// Accounts, views, folders and photo indexes shared by every list and reader.
        let referenceCache: MVReferenceCache

        /// Conversations fetched ahead of the reader — on touch-down and for the rows on screen.
        let threadCache: MVThreadCache

        /// Every mail action on its way to the server — what the lists and the reader show on top
        /// of what they read.
        let intentLedger: MVIntentLedger

        /// The device's network path, from the same monitor the ledger waits on.
        let networkStatus: MVNetworkStatus

        /// Recently read conversations and list pages of this server, kept for reading offline.
        /// `nil` in a fixture run, so one screenshot's reads never show in the next.
        let offlineCache: MVOfflineCache?

        /// What the person began to write and has not sent, kept on this phone.
        let unsent: UnsentMailStore
        /// Opens a message the server gave up on as one of them.
        let unsentReopener: UnsentReopener

        /// Who is signed in and whether they administer the server; what decides which settings
        /// screens are offered.
        let me: MeStore

        /// Whether the assistant can answer, how many chats wait, and "Ask before changes": one
        /// value for Mailboxes, the reader and every chat.
        let assistant: AssistantStatusStore

        /// The person's calendar servers: whether the calendar and contacts areas show, and the
        /// servers' section. Read only where the areas are offered.
        let calendarServers: MVCalendarServersStore

        /// The number behind Mailboxes' bell, which the Mail tab's dot reads too.
        let deviceBadge: MVDeviceBadgeStore

        /// This phone's device session, and the unlocking behind every request.
        let deviceAccess: MVDeviceAccess
        /// Shows this phone's secret again, after Face ID, for the steps that could let somebody in.
        let prover: MVDeviceProver
        /// The person's ways in as the whole app needs them: a device waiting to be let in, the card.
        let waysIn: MVWaysInStore
        /// Which AI providers the person's mail may go to.
        let aiProviders: MVAiProvidersStore
        /// The line about mail still arriving after a restart of the server.
        let catchingUp: MVCatchingUp

        /// Whether the server can be reached, as every screen shows it.
        @MainActor var reachability: MVReachability {
            #if DEBUG
                // Fixture mode has no event stream; its failing one would read as unreachable.
                if MVFixtureLaunch.isEnabled() {
                    return FixtureStage.shared.reachability ?? catchingUp.shown ?? .online
                }
            #endif
            return MVReachability(
                pathAvailable: networkStatus.pathAvailable, stream: liveEventHub.visibleConnectionState,
                catchingUp: catchingUp.shown)
        }
    }

    /// Internal, not private — `FixtureBootstrap` seeds this default too, so a fixture-mode
    /// launch has a base URL to build `MVRequestFactory` from without restating the key.
    /// `nonisolated`: a plain immutable `String` carries no actor state, and `FixtureBootstrap`
    /// reads it from `MailVerdictApp.init()`, which runs before any actor context exists.
    nonisolated static let backendURLKey = "backendURL"
    private static let colorSchemeKey = "colorScheme"
    private static let darkensMailKey = "darkensMail"

    init(
        defaults: UserDefaults = .standard,
        credentials: MVKeychainCredentialStore = MVKeychainCredentialStore(),
        deviceKeys: any DeviceKeyStoring = MVDeviceKeyStores.standard()
    ) {
        self.defaults = defaults
        self.credentials = credentials
        self.deviceKeys = deviceKeys
        self.backendURL = defaults.string(forKey: Self.backendURLKey) ?? ""
        self.colorScheme = Self.colorScheme(from: defaults.string(forKey: Self.colorSchemeKey))
        self.darkensMail = defaults.object(forKey: Self.darkensMailKey) as? Bool ?? true
        self.router = Router(gate: .needsConfiguration)
        let shell = Self.makeShell(defaults: defaults)
        self.shell = shell
        self.navigationPath = MVPersistedPath.load(from: defaults, areasAreReachable: shell.areasAreReachable)

        #if DEBUG
            ShellDebugState.shared.noteEnvironmentCreated()
        #endif

        if credentials.read() != nil {
            connect()
        } else {
            // Signed out, or only a credential an earlier version stored (dropped by `read()`):
            // the share extension must not keep an address with nothing to go with it.
            credentials.writeBackendURL(nil)
        }
    }

    /// Store a finished sign-in and bring the connection up. Returns false if the Keychain
    /// refused the tokens or the URL is unusable.
    @discardableResult
    func signIn(backendURL url: String, tokens: MVOidcTokens) -> Bool {
        backendURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard credentials.write(tokens) else { return false }
        return connect(afterSignIn: true)
    }

    /// Called when a request comes back 401 or 403 — the stored credential cannot be used as-is,
    /// and clearing it is what moves the gate rather than leaving the app looking broken on every
    /// subsequent call. A login-proxy redirect (`MVError.proxyRequiresBrowserLogin`) is a
    /// different failure — the credential may be fine, the proxy in front of it just cannot take
    /// one — so it surfaces to whichever screen made the call instead of wiping the Keychain.
    func handleAuthenticationFailure(detail: String?) {
        connection?.liveEventHub.disconnect()
        connection?.intentLedger.stop()
        connection?.me.clear()
        let holder = tokenHolder
        clearPushLocally()
        credentials.write(nil)
        credentials.writeBackendURL(nil)
        connection = nil
        // Whoever signs in next may be somebody else; an open composer keeps its text on the way out.
        presentedCompose = nil
        deviceSetup = nil
        deviceAccess = nil
        apiClient = nil
        tokenHolder = nil
        finishSignOut(holder: holder, server: nil, subscriptionId: nil)
        lastAuthFailure = detail
        router.gate = .tokenRejected
    }

    /// Signs out on this phone at once, then tells the server what it can while the in-memory
    /// credential still works: delete this device's push registration, end this sign-in, and end
    /// the session at the provider. Offline, the phone is signed out all the same.
    func signOut() {
        let holder = tokenHolder
        let server = apiClient.map { ServerSignOut(api: $0) }
        let subscriptionId = PushRecordStore().load(serverOrigin: pushServerOrigin)?.subscriptionId
        connection?.liveEventHub.disconnect()
        connection?.intentLedger.stop()
        connection?.me.clear()
        // Signed out, no mail stays on the device; the instance ignores any save still on its way.
        if let offlineCache = connection?.offlineCache { Task { await offlineCache.discard() } }
        MVOfflineCache.removeAll(under: Self.offlineCacheBase)
        ContactsStoreHolder.shared.signedOut()
        CalendarStoreHolder.shared.signedOut()
        CalendarNotifications.shared.signedOut()
        shell.signedOut()
        clearPushLocally()
        // The way in stays on the phone for the next sign-in; only the session ends.
        try? deviceKeys.update(serverOrigin: pushServerOrigin) { $0.putAway() }
        credentials.write(nil)
        credentials.writeBackendURL(nil)
        connection = nil
        presentedCompose = nil
        deviceSetup = nil
        deviceAccess = nil
        apiClient = nil
        tokenHolder = nil
        finishSignOut(holder: holder, server: server, subscriptionId: subscriptionId)
        lastAuthFailure = nil
        router = Router(gate: .needsConfiguration)
    }

    private var pushServerOrigin: String { PushServerOrigin.origin(of: backendURL) ?? backendURL }

    /// The phone's own copy of the push registration: the content key the notification extension
    /// opens alerts with, the record, and the APNs registration. A push that still arrives is
    /// unreadable.
    private func clearPushLocally() {
        PushLocalSignOut.clear(
            serverOrigin: pushServerOrigin, records: PushRecordStore(),
            installations: PushKeychainInstallationStore())
        UIApplication.shared.unregisterForRemoteNotifications()
    }

    /// What is left of a sign-out once the phone itself is clear: the server steps, then the
    /// provider. The provider gets the token set as it is by then, since the server steps may
    /// have renewed it and the refresh token they replaced no longer revokes anything. Not
    /// waited for, and kept alive in the background for as long as iOS allows.
    private func finishSignOut(holder: MVOidcTokenHolder?, server: ServerSignOut?, subscriptionId: UUID?) {
        guard let holder else { return }
        let assertion = BackgroundAssertion()
        assertion.task = UIApplication.shared.beginBackgroundTask(withName: "MailVerdict.signOut") {
            MainActor.assumeIsolated { assertion.end() }
        }
        Task { @MainActor in
            await server?.run(subscriptionId: subscriptionId, timeout: 5)
            try? await MVOidcClient().revoke(holder.tokens)
            assertion.end()
        }
    }

    /// The stream's refusal says nothing about why, so one ordinary request is asked: when the
    /// server answers it with a reason, that reason ends the session (and is what the sign-in
    /// screen shows); when it does not, the stream's own verdict stands.
    private func handleStreamRefusal() {
        guard let client = connection?.apiClient else { return }
        Task { @MainActor [weak self] in
            _ = try? await client.getMe()
            guard let self, self.connection != nil else { return }
            self.handleAuthenticationFailure(detail: "Your sign-in has ended.")
        }
    }

    /// Opens a message the server could not send, or may have sent, in the composer. A composer already
    /// open is never replaced: the message is then among the unsent mails.
    func reopenUnsent(_ outboxId: UUID) {
        guard let connection else { return }
        Task { @MainActor in
            switch await connection.unsentReopener.reopen(outboxId: outboxId) {
            case .open(let intent):
                if presentedCompose == nil, self.connection?.unsentReopener === connection.unsentReopener {
                    presentedCompose = intent
                }
            case .refused(let why): toasts.show(MVToast(variant: .error, message: why))
            case .ignored: break
            }
        }
    }

    /// Lands on a shortcut's target. A composer already open stays: it is modal and may hold unsent
    /// text, so a new message never replaces it and everything else arrives underneath it.
    func open(_ target: MVShortcutTarget) {
        // Into the calendar or contacts only while they show; otherwise the set-up page or the
        // reason, and the app as it was underneath.
        if target.area != nil {
            if let path = shell.landInArea(target) {
                navigationPath = path
            } else if connection != nil, let fallback = shell.areaShortcutFallback {
                openAreaShortcutFallback(fallback)
            }
            return
        }
        if case .orders(let view) = target { requestedOrderView = view }
        if let path = target.path {
            land(on: path)
        } else if presentedCompose == nil {
            presentedCompose = ComposeIntent(kind: .new(accountId: nil))
        }
        // The chat list underneath first: Back leads there, and it is where a failed start or the
        // provider notice not yet acknowledged is shown.
        if target == .newAssistantChat, let connection {
            Task {
                guard await connection.assistant.opensChatsDirectly(), navigationPath == [.assistant] else { return }
                await openAssistantChat(.blank, connection: connection, focusingComposer: true)
            }
        }
    }

    /// Whether the server offers the calendar and contacts areas, from each answer to who is signed
    /// in; a server that stops offering them takes them off the screen.
    private func serverAnswered(_ me: MeResponse) {
        if let path = shell.serverAnswered(features: me.features, path: navigationPath) { navigationPath = path }
    }

    private func openAreaShortcutFallback(_ fallback: MVAreaShortcutFallback) {
        switch fallback {
        case .path(let path): navigationPath = path
        case .notice(let message): toasts.show(MVToast(variant: .info, message: message))
        }
    }

    /// Replaces the stack with a path from outside it (a shortcut, a push tap), in the area the path
    /// belongs to. With the calendar and contacts areas unreachable this is the path exactly.
    func land(on path: [Route]) {
        navigationPath = shell.land(on: path)
        if presentedCompose != nil {
            toasts.show(MVToast(variant: .info, message: "Opened behind this message", duration: 4))
        }
    }

    /// Persists `navigationPath` — called from `RootView`'s own `.onChange`, not automatically
    /// on every mutation, so a rapid sequence of pushes during one navigation gesture writes once
    /// rather than once per frame.
    func persistNavigationPath() {
        MVPersistedPath.save(navigationPath, areasAreReachable: shell.areasAreReachable, to: defaults)
    }

    /// The live stream closes in the background and reconnects the moment the app is back. Left
    /// open, it would die unobserved while the retry backoff grows toward its cap, and the list
    /// would read "Connecting…" for up to that long after returning.
    func handleScenePhaseChange(to phase: ScenePhase) {
        switch phase {
        case .background:
            connection?.liveEventHub.pause()
            finishActionsInBackground()
            sendHeldDeletesInBackground()
        case .active:
            connection?.liveEventHub.resume()
            connection?.intentLedger.resume()
            // A role change announces nothing on the stream.
            if let me = connection?.me { Task { await me.load() } }
            // Neither does a server that would like the keys, or a device that asked meanwhile.
            if let waysIn = connection?.waysIn { Task { await waysIn.load() } }
            Task { await self.sendLeftoverDeletes() }
        default: break
        }
    }

    /// Leaving the screen ends the Undo of every delete still held for it: each is sent now, kept
    /// running in the background for as long as iOS allows. One the app does not get to send stays
    /// on the phone and goes on the next start (`sendLeftoverDeletes`).
    private func sendHeldDeletesInBackground() {
        guard CalendarStoreHolder.shared.holdsDeletes else { return }
        let assertion = BackgroundAssertion()
        assertion.task = UIApplication.shared.beginBackgroundTask(withName: "MailVerdict.deletes") {
            MainActor.assumeIsolated { assertion.end() }
        }
        let toasts = toasts
        Task { @MainActor in
            for failure in await CalendarStoreHolder.shared.sendHeldDeletes() {
                toasts.show(MVToast(variant: .error, message: failure, duration: 0))
            }
            assertion.end()
        }
    }

    /// The deletes held when the app last ended (closed from the app switcher, or ended by iOS
    /// inside their Undo time) are sent once it is in front again; a refusal stays on screen.
    func sendLeftoverDeletes() async {
        guard let connection else { return }
        let failures = await CalendarStoreHolder.shared.sendLeftoverDeletes(for: connection, serverURL: backendURL)
        for failure in failures { toasts.show(MVToast(variant: .error, message: failure, duration: 0)) }
    }

    /// Keeps the app running for as long as iOS allows while actions are still on their way, so
    /// an archive right before locking the phone reaches the server rather than waiting for the
    /// next launch.
    private func finishActionsInBackground() {
        guard let ledger = connection?.intentLedger, ledger.hasOpenIntents else { return }
        let assertion = BackgroundAssertion()
        assertion.task = UIApplication.shared.beginBackgroundTask(withName: "MailVerdict.actions") {
            MainActor.assumeIsolated { assertion.end() }
        }
        Task { @MainActor in
            await ledger.waitUntilIdle()
            assertion.end()
        }
    }

    @MainActor
    private final class DeviceAccessSource {
        weak var access: MVDeviceAccess?
    }

    /// One background task, ended exactly once — by the ledger going idle or by iOS's own deadline.
    @MainActor
    private final class BackgroundAssertion {
        var task = UIBackgroundTaskIdentifier.invalid

        func end() {
            guard task != .invalid else { return }
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
    }

    /// With `afterSignIn` the person may be another one than before, so whose way in this phone holds is
    /// asked before anything else. A launch takes the one in use as it is: nothing is asked and
    /// nothing waits.
    @discardableResult
    private func connect(afterSignIn: Bool = false) -> Bool {
        // The token set lives in one holder the request factory reads at send time, so a renewed
        // access token reaches the next request without a Keychain lookup; the refresher stores
        // each renewal and is shared by the API client and the live stream.
        guard let tokens = credentials.read() else { return false }
        let holder = MVOidcTokenHolder(tokens)
        tokenHolder = holder
        let refresher = credentials.tokenRefresher(holder: holder)
        // Which connection an event is about, known only once the access exists.
        let source = DeviceAccessSource()
        let access = MVDeviceAccess(
            serverOrigin: pushServerOrigin, store: deviceKeys, unlocker: KeyUnlocker(urlSession: .mvDefault),
            onEvent: { [weak self, source] event in
                Task { @MainActor [weak self] in self?.deviceAccessChanged(event, from: source.access) }
            })
        source.access = access
        guard
            let factory = try? MVRequestFactory(
                baseURL: backendURL, deviceName: MVThisDevice.name(), authProvider: { holder.tokens },
                deviceSession: { access.session })
        else { return false }

        // Weak, and hopped to the main actor: the callback fires from whatever task made the
        // request, and a strong reference here would be a retain cycle through the client the
        // connection holds.
        let client = MVApiClient(
            requestFactory: factory,
            onAuthenticationFailure: { [weak self] error in
                Task { @MainActor [weak self] in
                    self?.handleAuthenticationFailure(detail: error.userMessage)
                }
            },
            credentialRefresher: refresher, deviceAccess: access)
        deviceAccess = access
        apiClient = client

        if afterSignIn || needsDeviceSetup {
            beginDeviceSetup(client: client, access: access)
            return true
        }
        deviceSetup = nil

        let liveEventHub = LiveEventHub(
            requestFactory: factory, credentialRefresher: refresher,
            onAuthenticationFailure: { [weak self] in
                self?.handleStreamRefusal()
            }, deviceAccess: access)
        liveEventHub.connect()

        let membership = MailboxesUnifiedMembership()
        MailboxesDiskCache.removeSnapshot(in: Self.cachesDirectory)
        let offlineCache = Self.offlineCache(serverURL: backendURL)
        let referenceCache = MVReferenceCache(backend: client, offlineCache: offlineCache)
        // The cache feeds the reader alone, which draws adaptive bodies.
        let threadCache = MVThreadCache(fetch: { try await client.getThread(messageId: $0, appearance: .adaptive) })
        // Held weakly by the hub; the connection owns both for as long as it exists.
        liveEventHub.subscribe(referenceCache)
        liveEventHub.subscribe(threadCache)
        // The outgoing connection's own hub keeps retrying its stream for as long as something
        // holds it, so replacing a connection without closing it leaves a second live stream
        // nothing reads.
        connection?.liveEventHub.disconnect()
        connection?.intentLedger.stop()
        let connectivity = MVNetworkPathConnectivity()
        connectivity.observe { [weak liveEventHub] online in
            if online { liveEventHub?.networkPathRestored() }
        }
        let intentLedger = MVIntentLedger(
            transport: client, persistence: Self.intentPersistence(serverURL: backendURL),
            connectivity: connectivity, toasts: toasts)
        let me = MeStore(apiClient: client)
        let unsentFolders = UnsentMailFolders(base: Self.unsentMailBase, serverURL: backendURL)
        let unsent = UnsentMailStore(
            recovery: unsentFolders.store(
                for: (try? deviceKeys.ring(serverOrigin: pushServerOrigin))?.current?.userId))
        me.onAnswer = { [weak self] answer in
            self?.serverAnswered(answer)
            unsentFolders.recognise(userId: answer.userId, email: answer.email)
            unsent.refresh()
        }
        me.subscribeToLive(liveEventHub)
        Task { await me.load() }
        let assistant = AssistantStatusStore(apiClient: client)
        assistant.subscribeToLive(liveEventHub)
        Task { await assistant.load() }
        let calendarServers = MVCalendarServersStore(backend: client)
        let deviceBadge = MVDeviceBadgeStore(
            apiClient: client, copy: offlineCache?.deviceBadgeCopy,
            deviceSubscription: { [weak self] in
                self.flatMap { PushCoordinator.shared.registeredSubscriptionId(for: $0) }
            })
        deviceBadge.subscribeToLive(liveEventHub)
        Task { await deviceBadge.load() }
        let prover = MVDeviceProver(
            api: client, store: deviceKeys, serverOrigin: pushServerOrigin, confirm: PresenceCheck.confirm)
        let waysIn = MVWaysInStore(
            api: client, prover: prover, access: access, serverOrigin: pushServerOrigin, defaults: defaults)
        waysIn.subscribeToLive(liveEventHub)
        Task { await waysIn.load() }
        let aiProviders = MVAiProvidersStore(api: client) { await assistant.loadState() }
        aiProviders.subscribeToLive(liveEventHub)
        Task { await aiProviders.load() }
        let catchingUp = MVCatchingUp()
        liveEventHub.subscribe(catchingUp)
        connection = Connection(
            requestFactory: factory, apiClient: client, liveEventHub: liveEventHub,
            imageLoader: MVAuthenticatedImageLoader(apiClient: client), membership: membership,
            placeResolver: MVMessagePlaceResolver(apiClient: client, membershipLookup: membership),
            referenceCache: referenceCache, threadCache: threadCache, intentLedger: intentLedger,
            networkStatus: MVNetworkStatus(connectivity: connectivity),
            offlineCache: offlineCache, unsent: unsent,
            unsentReopener: UnsentReopener(store: unsent, dependencies: .live(client: client)), me: me,
            assistant: assistant, calendarServers: calendarServers,
            deviceBadge: deviceBadge, deviceAccess: access, prover: prover, waysIn: waysIn,
            aiProviders: aiProviders, catchingUp: catchingUp)
        lastAuthFailure = nil
        // Every launch with a stored credential comes through here, so an install that predates
        // the share extension publishes its address on first launch after the update.
        credentials.writeBackendURL(backendURL)
        router.gate = .ready
        return true
    }

    /// Whether the way in this phone holds is anything but in use. A Keychain that does not answer is no
    /// reason to set anybody up: the requests find out by themselves.
    private var needsDeviceSetup: Bool {
        guard let ring = try? deviceKeys.ring(serverOrigin: pushServerOrigin) else { return false }
        return ring.current?.stage != .ready
    }

    /// Puts the set-up in front. What is on the phone stays: saved mail, waiting actions and the place
    /// the person was at are theirs again as soon as this phone is let in.
    private func beginDeviceSetup(client: MVApiClient, access: MVDeviceAccess) {
        connection?.liveEventHub.disconnect()
        connection?.intentLedger.stop()
        connection = nil
        deviceSetup = MVDeviceSetupStore(
            api: client, keys: deviceKeys, access: access, serverURL: backendURL, serverOrigin: pushServerOrigin,
            deviceName: MVThisDevice.name())
        lastAuthFailure = nil
        router.gate = .settingUpDevice
    }

    /// This phone is let in: the mailbox opens.
    func deviceSetupFinished(newlySetUp: Bool) {
        connect()
        if newlySetUp { connection?.waysIn.wasJustSetUp() }
    }

    /// Opens a mailbox set aside earlier with its Mail Key, from the Security page.
    func openEarlierMailbox(_ parked: UnlockState.Parked) {
        guard let connection, let deviceAccess else { return }
        beginDeviceSetup(client: connection.apiClient, access: deviceAccess)
        deviceSetup?.openEarlier(parked)
    }

    /// Back to the mailbox that was open, which nothing has touched so far.
    func leaveEarlierMailbox() { connect() }

    /// What the connection learnt about the server's keys.
    private func deviceAccessChanged(_ event: MVDeviceAccessEvent, from access: MVDeviceAccess?) {
        guard let access, access === deviceAccess, let connection else { return }
        switch event {
        case .locked, .unlocked:
            Task { await connection.catchingUp.follow(event, api: connection.apiClient) }
            if event == .unlocked {
                connection.liveEventHub.readEverythingAgain()
                PushCoordinator.shared.serverWasUnlocked()
            }
        case .refused:
            // Removed from another device. The sign-in is fine, so nobody is signed out.
            beginDeviceSetup(client: connection.apiClient, access: access)
        }
    }

    #if DEBUG
        /// A fixture run's way to the set-up screens, over a connection that stays.
        func showDeviceSetupForScreenshot() {
            guard let connection else { return }
            deviceSetup = MVDeviceSetupStore(
                api: connection.apiClient, keys: deviceKeys, access: connection.deviceAccess, serverURL: backendURL,
                serverOrigin: pushServerOrigin, deviceName: "iPhone")
            router.gate = .settingUpDevice
        }
    #endif

    /// The shell remembers its area and what this phone was told in the app's own defaults. A
    /// fixture run starts from nothing each launch, so one screenshot's area never opens the next,
    /// and only the shell's own screenshots turn the calendar and contacts switch on.
    private static func makeShell(defaults: UserDefaults) -> MVShell {
        #if DEBUG
            if MVFixtureLaunch.isEnabled(), let fixture = UserDefaults(suiteName: "fixture-shell") {
                fixture.removePersistentDomain(forName: "fixture-shell")
                let switchIsOn = ShellScreenshots.prepareLaunch(defaults: fixture)
                return MVShell(defaults: fixture, switchIsOn: switchIsOn)
            }
        #endif
        return MVShell(defaults: defaults)
    }

    /// Application Support, so outstanding actions survive a relaunch; a fixture run keeps them in
    /// memory, so one screenshot's actions never replay into the next.
    private static func intentPersistence(serverURL: String) -> any MVIntentPersistence {
        #if DEBUG
            if MVFixtureLaunch.isEnabled() { return MVMemoryIntentPersistence() }
        #endif
        let directory =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return MVFileIntentPersistence(directory: directory, serverURL: serverURL)
    }

    /// Application Support and never a cache: these texts exist nowhere else. They stay on sign-out, for
    /// the same person's next sign-in.
    private static var unsentMailBase: URL {
        #if DEBUG
            if MVFixtureLaunch.isEnabled() {
                return FileManager.default.temporaryDirectory
                    .appendingPathComponent("fixture-unsent-\(ProcessInfo.processInfo.processIdentifier)")
            }
        #endif
        let support =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("unsent-mail", isDirectory: true)
    }

    private static var cachesDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    /// Caches, so the system may reclaim it under storage pressure; one directory per server.
    private static var offlineCacheBase: URL {
        cachesDirectory.appendingPathComponent("offline", isDirectory: true)
    }

    private static func offlineCache(serverURL: String) -> MVOfflineCache? {
        #if DEBUG
            // Fixture mode keeps its copies in a throwaway directory, so a screen that shows what
            // is saved on the device can seed it and nothing outlives the simulator.
            if MVFixtureLaunch.isEnabled() {
                return MVOfflineCache(
                    directory: FileManager.default.temporaryDirectory
                        .appendingPathComponent("fixture-offline", isDirectory: true))
            }
        #endif
        return MVOfflineCache(directory: MVOfflineCache.directory(base: offlineCacheBase, serverURL: serverURL))
    }

    private static func colorScheme(from stored: String?) -> ColorScheme? {
        switch stored {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    private static func string(from colorScheme: ColorScheme?) -> String? {
        switch colorScheme {
        case .light: return "light"
        case .dark: return "dark"
        default: return nil
        }
    }
}
