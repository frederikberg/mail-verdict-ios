import MailVerdictKit

#if DEBUG

    /// Mailboxes' own screenshot entries.
    ///
    /// The fixture routes are registered on arrival (`prepare`), not when this array is built —
    /// every feature's list is evaluated at launch, so routes registered there would answer
    /// other screens' requests on the same paths (`/api/accounts`, most concretely) in every
    /// screenshot launch, not only this one's.
    enum MailboxesScreenshots {
        static let entries: [MVScreenshotEntry] = [
            MVScreenshotEntry(id: "mailboxes", destination: .root, prepare: { _, _ in await loadFixtures() }),
            MVScreenshotEntry(
                id: "mailboxes-first-open", destination: .root,
                prepare: { _, _ in await loadFixtures(noAccounts: true) }),
            MVScreenshotEntry(id: "mailboxes-unsent", destination: .root) { _, connection in
                await loadFixtures()
                ComposerScreenshots.keepUnsent(connection)
                try? await Task.sleep(for: .milliseconds(400))
            },
            MVScreenshotEntry(id: "mailboxes-unsent-remove", destination: .root) { _, connection in
                await loadFixtures()
                ComposerScreenshots.keepUnsent(connection)
                FixtureStage.shared.question = .removeUnsent
                try? await Task.sleep(for: .seconds(1))
            },
            // What the server could not send, and what it may have sent.
            MVScreenshotEntry(id: "mailboxes-unsent-notice", destination: .root) { _, _ in
                NotificationsFixtures.registerUnsent()
                await loadFixtures()
                // Both notices offer Open; a scene without them must fail.
                for _ in 0..<100
                where MailboxesFixtures.activeStore?.unsentNotices.filter({ $0.outboxId != nil }).count != 2 {
                    try? await Task.sleep(for: .milliseconds(50))
                }
                if MailboxesFixtures.activeStore?.unsentNotices.filter({ $0.outboxId != nil }).count != 2 {
                    DebugLogBuffer.shared.append(.error, "screenshot", "not ready, missing the two unsent notices")
                    await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in }
                }
                try? await Task.sleep(for: .milliseconds(400))
            },
            // Opened for the first time without a connection.
            MVScreenshotEntry(id: "mailboxes-nothing-known", destination: .root) { _, _ in
                await loadFixtures()
                MailboxesFixtures.activeStore?.forgetForScreenshot(error: "The server does not answer right now.")
                FixtureStage.shared.reachability = .offline
                try? await Task.sleep(for: .milliseconds(400))
            },
            // The counts of the last time, and that they are.
            MVScreenshotEntry(id: "mailboxes-offline", destination: .root) { _, _ in
                await loadFixtures()
                FixtureStage.shared.reachability = .offline
                try? await Task.sleep(for: .milliseconds(400))
            },
        ]

        @MainActor
        private static func loadFixtures(noAccounts: Bool = false) async {
            if noAccounts {
                MailboxesFixtures.registerNoAccountsIfNeeded()
            } else {
                MailboxesFixtures.registerIfNeeded()
            }
            guard let store = await poll({ MailboxesFixtures.activeStore }) else { return }
            await store.load()
            if store.loadError != nil { await store.load() }
        }

        /// Up to five seconds, checked every 50 ms — Mailboxes is the root screen, mounted before
        /// any navigation, so its own `.task` (which sets `MailboxesFixtures.activeStore`) races
        /// this entry's `prepare` with no ordering guarantee between them.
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
