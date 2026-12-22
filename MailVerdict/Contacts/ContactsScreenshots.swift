import Foundation
import MailVerdictKit

#if DEBUG

    /// The contacts screens' screenshot entries, named by the design's screen ids: the list (k1-1),
    /// a search (k1-3), the empty address book (k4-4), the first read under way, the list offline
    /// and after a failed refresh; a person's page at its top (k2-1) and its end (k2-2), someone who
    /// is not a contact (k2-4) and a contact of a read-only address book (k4-3).
    ///
    /// Which server each state meets is chosen when the address book store is made
    /// (`ContactsFixtures.backendAndStorage`), before the screen's first read, so no request of
    /// theirs reaches the fixture table unanswered.
    enum ContactsScreenshots {
        static let entries: [MVScreenshotEntry] = [
            MVScreenshotEntry(
                id: "k1-1", destination: .route(.contacts), prepare: { env, conn in await settleList(env, conn) }),
            MVScreenshotEntry(
                id: "k1-3", destination: .route(.contacts),
                prepare: { env, conn in
                    let store = await settleList(env, conn)
                    store.setQuery("web")
                    _ = await poll { store.recentHits.isEmpty ? nil : true }
                }),
            MVScreenshotEntry(
                id: "k4-4", destination: .route(.contacts), prepare: { env, conn in await settleList(env, conn) }),
            MVScreenshotEntry(
                id: "k1-loading", destination: .route(.contacts),
                prepare: { env, conn in
                    let store = ContactsStoreHolder.shared.store(for: conn, serverURL: env.backendURL)
                    await store.load()
                    _ = await poll { store.contacts.isEmpty ? nil : true }
                }),
            MVScreenshotEntry(
                id: "k1-offline", destination: .route(.contacts), prepare: { env, conn in await settleList(env, conn) }),
            MVScreenshotEntry(
                id: "k1-failed", destination: .route(.contacts), prepare: { env, conn in await settleList(env, conn) }),
            MVScreenshotEntry(
                id: "k2-1", destination: .route(.person(.contact(ContactsFixtures.lenaId))),
                prepare: { _, _ in await settlePerson() }),
            MVScreenshotEntry(
                id: "k2-2", destination: .route(.person(.contact(ContactsFixtures.lenaId))),
                prepare: { _, _ in
                    await settlePerson()
                    ContactsDebugState.shared.requestPersonScrollToEnd()
                    try? await Task.sleep(for: .milliseconds(600))
                }),
            MVScreenshotEntry(
                id: "k2-4",
                destination: .route(.person(.address(email: ContactsFixtures.tomEmail, name: "Tom Webster"))),
                prepare: { _, _ in await settlePerson() }),
            MVScreenshotEntry(
                id: "k4-3", destination: .route(.person(.contact(ContactsFixtures.readOnlyId))),
                prepare: { _, _ in await settlePerson() }),
        ]

        @MainActor
        @discardableResult
        private static func settleList(_ environment: AppEnvironment, _ connection: AppEnvironment.Connection) async
            -> MVContactsStore
        {
            let store = ContactsStoreHolder.shared.store(for: connection, serverURL: environment.backendURL)
            await store.load()
            await store.settle()
            // The list lays its rows out on the next turn of the main loop.
            try? await Task.sleep(for: .milliseconds(300))
            return store
        }

        @MainActor
        private static func settlePerson() async {
            guard let store = await poll({ ContactsFixtures.activePersonStore }) else { return }
            _ = await poll { store.isLoading || store.mail == .loading ? nil : true }
        }

        /// Up to five seconds, checked every 50 ms.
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
