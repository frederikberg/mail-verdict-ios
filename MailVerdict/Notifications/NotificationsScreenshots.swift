import MailVerdictKit

#if DEBUG

    /// The bell's own screenshot entries.
    ///
    /// The fixture routes are registered on arrival (`prepare`), not when this array is built —
    /// see `MailboxesScreenshots`'s own note on why.
    enum NotificationsScreenshots {
        static let entries: [MVScreenshotEntry] = [
            MVScreenshotEntry(
                id: "notifications-mail-tab", destination: .route(.notifications),
                prepare: { _, _ in await loadFixtures() }
            ),
            // The bell's own way into a message the server could not send.
            MVScreenshotEntry(
                id: "notifications-unsent", destination: .route(.notifications),
                prepare: { _, _ in
                    NotificationsFixtures.registerIfNeeded()
                    NotificationsFixtures.registerUnsent()
                    guard let store = await poll({ NotificationsFixtures.activeStore }) else {
                        return await neverReady("the bell's store")
                    }
                    await store.load()
                    FixtureStage.shared.question = .bellSystemTab
                    if await poll({ store.notifications.count == 2 && store.systemAlerts.count == 1 ? true : nil })
                        == nil
                    {
                        await neverReady("the two entries and the archive alert")
                    }
                    try? await Task.sleep(for: .milliseconds(400))
                }
            ),
        ]

        @MainActor
        private static func neverReady(_ what: String) async {
            DebugLogBuffer.shared.append(.error, "screenshot", "not ready, missing \(what)")
            await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in }
        }

        @MainActor
        private static func loadFixtures() async {
            NotificationsFixtures.registerIfNeeded()
            guard let store = await poll({ NotificationsFixtures.activeStore }) else { return }
            await store.load()
            if store.errorMessage != nil { await store.load() }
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
