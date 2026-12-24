import Foundation
import MailVerdictKit

#if DEBUG

    /// The shell's screenshot entries: the bar on each root (s1-1 Mailboxes, s1-calendar,
    /// s1-contacts), the contacts root scrolled to its end over the bar (s1-contacts-end) and with
    /// the server unreachable, its capsule over the bar (s1-contacts-offline), the bar gone while
    /// selecting contacts (s1-contacts-select), the first time it
    /// shows with its toast (s1-toast), the set-up row on Mailboxes without a calendar server
    /// (s1-10), the set-up page with the assistant and with the web (c9-1-assistant, c9-1-web), and
    /// the calendar servers' section with a healthy server, one that refused the sign-in, one that
    /// did not show the account, one that is down and one that never connected (c8-4-servers). On
    /// its side, the calendar under the bar turned rail: the List (s1-calendar-landscape), Day
    /// (s1-calendar-landscape-day) and Week (s1-calendar-landscape-week). The Mail tab's dot while
    /// something waits behind the bell: beside the Calendar tab's number (s1-mail-dot-calendar), on
    /// the contacts (s1-mail-dot-contacts) and on the rail (s1-mail-dot-landscape).
    ///
    /// These run with the calendar and contacts switch on, which every other entry leaves off, so
    /// the mail screens' own pictures stay those of the app as released. The switch, the area on
    /// show and whether a calendar server exists are set at launch (`prepareLaunch`), the same way
    /// a cold start restores them, so the root never redraws under the screenshot; the server list
    /// is registered then too, but only for these ids, since nothing else may answer it.
    enum ShellScreenshots {
        static let entries: [MVScreenshotEntry] = [
            MVScreenshotEntry(
                id: "s1-1", destination: .area(.mail),
                prepare: { env, conn in
                    await loadMailboxes()
                    await loadCalendar(env, conn)
                }),
            MVScreenshotEntry(
                id: "s1-toast", destination: .area(.mail),
                prepare: { env, _ in
                    await loadMailboxes()
                    _ = await poll { env.toasts.current != nil ? true : nil }
                }),
            MVScreenshotEntry(
                id: "s1-calendar", destination: .area(.calendar),
                prepare: { env, conn in await loadCalendar(env, conn) }),
            onItsSide("s1-calendar-landscape", .list),
            onItsSide("s1-calendar-landscape-day", .day),
            onItsSide("s1-calendar-landscape-week", .week),
            MVScreenshotEntry(
                id: "s1-mail-dot-calendar", destination: .area(.calendar),
                prepare: { env, conn in
                    await lightMailDot(conn)
                    await loadCalendar(env, conn)
                }),
            MVScreenshotEntry(
                id: "s1-mail-dot-contacts", destination: .area(.contacts),
                prepare: { env, conn in
                    await lightMailDot(conn)
                    _ = await settleContacts(env, conn)
                }),
            MVScreenshotEntry(
                id: "s1-mail-dot-landscape", destination: .area(.calendar), landscape: true,
                prepare: { env, conn in
                    await lightMailDot(conn)
                    await loadCalendar(env, conn)
                    try? await Task.sleep(for: .milliseconds(800))
                }),
            MVScreenshotEntry(
                id: "s1-contacts", destination: .area(.contacts),
                prepare: { env, conn in _ = await settleContacts(env, conn) }),
            MVScreenshotEntry(
                id: "s1-contacts-end", destination: .area(.contacts),
                prepare: { env, conn in
                    _ = await settleContacts(env, conn)
                    ContactsDebugState.shared.requestListScroll(to: nil)
                    try? await Task.sleep(for: .milliseconds(400))
                }),
            MVScreenshotEntry(
                id: "s1-contacts-offline", destination: .area(.contacts),
                prepare: { env, conn in _ = await settleContacts(env, conn) }),
            MVScreenshotEntry(
                id: "s1-contacts-select", destination: .area(.contacts),
                prepare: { env, conn in
                    let store = await settleContacts(env, conn)
                    guard let selection = await poll({ ContactsFixtures.activeSelection }) else { return }
                    selection.begin(with: store.contacts.first?.id)
                    try? await Task.sleep(for: .milliseconds(400))
                }),
            MVScreenshotEntry(
                id: "s1-10", destination: .area(.mail),
                prepare: { _, conn in
                    await loadMailboxes()
                    _ = await poll { conn.calendarServers.hasCalendarServer }
                }),
            MVScreenshotEntry(
                id: "c9-1-assistant", destination: .route(.calendarSetup),
                prepare: { _, conn in await conn.assistant.loadState() }),
            MVScreenshotEntry(
                id: "c9-1-web", destination: .route(.calendarSetup),
                prepare: { _, conn in await conn.assistant.loadState() }),
            MVScreenshotEntry(
                id: "c8-4-servers", destination: .route(.calendarServers),
                prepare: { _, conn in
                    registerServers(servers(state: .withFailing))
                    await conn.calendarServers.load()
                }),
        ]

        private enum Servers { case empty, corpus, withFailing }

        /// The calendar area in `view`, the phone turned on its side at launch.
        private static func onItsSide(_ id: String, _ view: MVCalendarView) -> MVScreenshotEntry {
            MVScreenshotEntry(
                id: id, destination: .area(.calendar), landscape: true,
                prepare: { env, conn in
                    await loadCalendar(env, conn)
                    let store = CalendarStoreHolder.shared.store(for: conn, serverURL: env.backendURL)
                    CalendarViewsHolder.shared.choice.select(view, store: store)
                    try? await Task.sleep(for: .milliseconds(300))
                    await store.settle()
                    try? await Task.sleep(for: .milliseconds(800))
                })
        }

        /// Called while the app environment is built, before anything is read: sets the shell's
        /// stored state for this launch's id and answers what the shell asks at once. Returns
        /// whether the calendar and contacts switch is on for this launch.
        @MainActor
        static func prepareLaunch(defaults: UserDefaults) -> Bool {
            let area: MVRootArea
            let servers: Servers
            var announced = true
            switch MVFixtureLaunch.targetScreenId() {
            case "s1-1": (area, servers) = (.mail, .corpus)
            case "s1-toast": (area, servers, announced) = (.mail, .corpus, false)
            case "s1-calendar", "s1-calendar-landscape", "s1-calendar-landscape-day", "s1-calendar-landscape-week",
                "s1-mail-dot-calendar", "s1-mail-dot-landscape":
                (area, servers) = (.calendar, .corpus)
            case "s1-contacts", "s1-contacts-select", "s1-contacts-end", "s1-contacts-offline", "s1-mail-dot-contacts":
                (area, servers) = (.contacts, .corpus)
            case "s1-10", "c9-1-assistant": (area, servers) = (.mail, .empty)
            case "c9-1-web":
                (area, servers) = (.mail, .empty)
                let state = Data(
                    AssistantFixtureCorpus.state.replacingOccurrences(
                        of: #""available":true,"unavailable_reason":null"#,
                        with: #""available":false,"unavailable_reason":"no_provider_key""#
                    ).utf8)
                MVFixtureURLProtocol.register(method: "GET", path: "/api/assistant") { state }
            case "c8-4-servers": (area, servers) = (.mail, .withFailing)
            case let id? where ConnectionsScreenshots.switchOnIds.contains(id): (area, servers) = (.mail, .corpus)
            default: return false
            }
            MVShell.remember(area: area, hasCalendarServer: servers != .empty, barAnnounced: announced, in: defaults)
            registerServers(Self.servers(state: servers))
            return true
        }

        private static func servers(state: Servers) -> [DavAccountResponse] {
            let corpus = CalendarContactsFixtureCorpus.make().davAccounts
            switch state {
            case .empty: return []
            case .corpus: return corpus
            case .withFailing:
                let now = Date()
                let since = now.addingTimeInterval(-5 * 60 * 60)
                func collection(_ name: String, _ kind: String, synced: Bool) -> DavCollectionSummary {
                    DavCollectionSummary(
                        id: UUID(), kind: kind, displayName: name, syncTier: "hot", initialSyncDone: synced,
                        totalCount: synced ? 40 : 0, backfillTotal: nil, lastSyncedAt: synced ? since : nil)
                }
                let climbing = DavAccountResponse(
                    id: UUID(uuidString: "5e7e0000-0000-4000-8000-0000000000c1")!, name: "Climbing club",
                    discoveryUrl: "https://dav.climbing.example.org/", username: "sam", isActive: true,
                    state: "error", stateError: "401 Unauthorized", lastPolledAt: since,
                    collections: [collection("Club", "calendar", synced: true)], createdAt: since,
                    updatedAt: since)
                let office = DavAccountResponse(
                    id: UUID(uuidString: "5e7e0000-0000-4000-8000-0000000000c2")!, name: "Office",
                    discoveryUrl: "https://dav.office.example.net/", username: "sam", isActive: true,
                    state: "error", stateError: "getaddrinfo ENOTFOUND dav.office.example.net", lastPolledAt: nil,
                    collections: [], createdAt: now, updatedAt: now)
                let attic = DavAccountResponse(
                    id: UUID(uuidString: "5e7e0000-0000-4000-8000-0000000000c3")!, name: "Attic",
                    discoveryUrl: "https://dav.attic.example.org/", username: "sam", isActive: true,
                    state: "error", stateError: "fetch failed", lastPolledAt: since,
                    collections: [collection("Family", "calendar", synced: true)], createdAt: since,
                    updatedAt: since)
                let lab = DavAccountResponse(
                    id: UUID(uuidString: "5e7e0000-0000-4000-8000-0000000000c4")!, name: "Lab",
                    discoveryUrl: "https://dav.lab.example.org/", username: "sam", isActive: true,
                    state: "error", stateError: "Could not discover current-user-principal", lastPolledAt: since,
                    collections: [collection("Lab", "calendar", synced: true)], createdAt: since,
                    updatedAt: since)
                return [corpus[0], climbing, lab, attic, office]
            }
        }

        private static func registerServers(_ accounts: [DavAccountResponse]) {
            let data = (try? JSONEncoder.mvDefault.encode(accounts)) ?? Data("[]".utf8)
            MVFixtureURLProtocol.register(method: "GET", path: "/api/dav-accounts") { data }
        }

        @MainActor
        private static func loadMailboxes() async {
            MailboxesFixtures.registerIfNeeded()
            guard let store = await poll({ MailboxesFixtures.activeStore }) else { return }
            await store.load()
            if store.loadError != nil { await store.load() }
        }

        /// Something waiting behind the bell, read by the one store the bell and the Mail tab share.
        @MainActor
        private static func lightMailDot(_ connection: AppEnvironment.Connection) async {
            MVFixtureURLProtocol.register(method: "GET", path: "/api/alerts/badge") {
                Data(#"{"count":3}"#.utf8)
            }
            await connection.deviceBadge.load()
        }

        /// The calendar's copy and first range, which also gives the tab its badge.
        @MainActor
        private static func loadCalendar(_ environment: AppEnvironment, _ connection: AppEnvironment.Connection) async {
            let store = CalendarStoreHolder.shared.store(for: connection, serverURL: environment.backendURL)
            await store.load()
            try? await Task.sleep(for: .milliseconds(400))
        }

        @MainActor
        private static func settleContacts(_ environment: AppEnvironment, _ connection: AppEnvironment.Connection)
            async -> MVContactsStore
        {
            let store = ContactsStoreHolder.shared.store(for: connection, serverURL: environment.backendURL)
            await store.load()
            await store.settle()
            try? await Task.sleep(for: .milliseconds(300))
            return store
        }

        @MainActor
        private static func poll<Value>(_ probe: @MainActor () -> Value?) async -> Value? {
            for _ in 0..<100 {
                if let value = probe() { return value }
                try? await Task.sleep(for: .milliseconds(50))
            }
            return nil
        }
    }

#endif
