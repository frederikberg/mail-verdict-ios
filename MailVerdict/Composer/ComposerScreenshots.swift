import MailVerdictKit
import SwiftUI

#if DEBUG

    /// The composer's screenshot entries: an empty new message, and a reply showing its quote card.
    ///
    /// The fixture routes are registered on arrival rather than up front — every feature's list
    /// is built at launch, so routes registered then would answer other screens' requests too.
    /// The composer may already have tried to load by then, so it loads again, and the capture
    /// waits for it to finish rather than catching its spinner.
    enum ComposerScreenshots {
        static let entries: [MVScreenshotEntry] = [
            MVScreenshotEntry(
                id: "composer-empty",
                destination: .compose(
                    ComposeIntent(
                        id: UUID(uuidString: "C0000000-0000-4000-8000-0000000000A1")!, kind: .new(accountId: nil))),
                prepare: { _, _ in await loadFixtures() }),
            MVScreenshotEntry(
                id: "composer-reply",
                destination: .compose(
                    ComposeIntent(
                        id: UUID(uuidString: "C0000000-0000-4000-8000-0000000000A2")!,
                        kind: .reply(messageId: ComposeFixtures.messageId))),
                prepare: { _, _ in await loadFixtures() }),
            // Another reply to this mail was cut off earlier.
            MVScreenshotEntry(
                id: "composer-unsent-offer",
                destination: .compose(
                    ComposeIntent(
                        id: UUID(uuidString: "C0000000-0000-4000-8000-0000000000A3")!,
                        kind: .reply(messageId: ComposeFixtures.messageId)))
            ) { _, connection in
                keepUnsent(connection)
                await loadFixtures(again: true)
            },
            MVScreenshotEntry(id: "composer-not-sent", destination: .compose(written)) { _, _ in
                await writeAndFail()
            },
            MVScreenshotEntry(id: "composer-close-offline", destination: .compose(written)) { _, _ in
                await writeAndFail()
                FixtureStage.shared.reachability = .offline
                FixtureStage.shared.question = .closeComposer
                try? await Task.sleep(for: .seconds(1))
            },
            // A mail the server cannot tell whether it sent, opened again: its text and file are back.
            MVScreenshotEntry(id: "composer-reopened", destination: .root) { environment, connection in
                await reopen(environment, connection)
            },
            MVScreenshotEntry(id: "composer-send-again", destination: .root) { environment, connection in
                await reopen(environment, connection)
                FixtureStage.shared.question = .sendComposer
                await require("the question before sending again") { FixtureStage.shared.asksToSendAgain }
                try? await Task.sleep(for: .milliseconds(600))
            },
            // A mail changed after its first sending got no answer: said, and asked about before a second one.
            MVScreenshotEntry(id: "composer-second-message", destination: .root) { environment, connection in
                keepSecondMessage(environment, connection)
                await require("the kept mail") {
                    guard let store = ComposerServices.shared.activeComposer else { return false }
                    return store.phase == .editing && store.earlierSent
                }
                try? await Task.sleep(for: .milliseconds(800))
                FixtureStage.shared.question = .sendComposer
                await require("the question before a second message") { FixtureStage.shared.asksToSendAgain }
                try? await Task.sleep(for: .milliseconds(600))
            },
        ]

        @MainActor
        private static func keepSecondMessage(_ environment: AppEnvironment, _ connection: AppEnvironment.Connection) {
            ComposeFixtures.register()
            let id = UUID(uuidString: "C0000000-0000-4000-8000-0000000000A5")!
            let text = ComposeDocument(blocks: [ComposeBlock(.paragraph, [.text("My train gets in at ten, not nine.")])]
            )
            try? connection.unsent.recovery.write(
                ComposeRecoveryContent(
                    to: ["jonas@example.com"], subject: "The trip in March", document: text, earlierSent: true),
                id: id, isKnown: true)
            environment.presentedCompose = ComposeIntent(id: id, kind: .unsent)
        }

        /// Opens the fixture's unsent message the way the notice's button does.
        @MainActor
        private static func reopen(_ environment: AppEnvironment, _ connection: AppEnvironment.Connection) async {
            ComposeFixtures.register()
            NotificationsFixtures.registerUnsentMessage()
            environment.reopenUnsent(NotificationsFixtures.unsureOutboxId)
            await require("the opened message with its file") {
                guard let store = ComposerServices.shared.activeComposer else { return false }
                return store.phase == .editing && store.unsentSource?.mayHaveArrived == true
                    && store.recipients(.to) == ["jonas@example.com"] && store.attachments.count == 1
            }
            try? await Task.sleep(for: .milliseconds(800))
        }

        /// A scene that does not reach what it pictures never reports ready, so the sweep fails on it.
        @MainActor
        private static func require(_ what: String, _ condition: @MainActor () -> Bool) async {
            if await poll({ condition() ? true : nil }) != nil { return }
            DebugLogBuffer.shared.append(.error, "screenshot", "not ready, missing \(what)")
            await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in }
        }

        private static let written = ComposeIntent(
            id: UUID(uuidString: "C0000000-0000-4000-8000-0000000000A4")!, kind: .new(accountId: nil))

        /// A mail with a recipient and a few words that the server did not take.
        @MainActor
        private static func writeAndFail() async {
            MVFixtureURLProtocol.register(method: "POST", path: "/api/outbox", status: 503) {
                Data(#"{"detail":"The server is restarting"}"#.utf8)
            }
            await loadFixtures()
            guard let store = ComposerServices.shared.activeComposer else { return }
            store.addRecipient("jonas@example.com", name: "Jonas Berg", to: .to)
            store.subject = "The trip in March"
            _ = await store.submit(.send)
            try? await Task.sleep(for: .milliseconds(500))
        }

        /// A reply and a new message that were never sent, as the phone keeps them.
        @MainActor
        static func keepUnsent(_ connection: AppEnvironment.Connection) {
            let text = ComposeDocument(blocks: [ComposeBlock(.paragraph, [.text("Yes, seven is perfect. Shall I")])])
            let recovery = connection.unsent.recovery
            try? recovery.write(
                ComposeRecoveryContent(
                    to: ["ann@example.com"], names: ["ann@example.com": "Ann Example"], subject: "Re: Dinner on Friday",
                    document: text, origin: .reply(messageId: ComposeFixtures.messageId)),
                id: UUID(uuidString: "C0000000-0000-4000-8000-0000000000B1")!, isKnown: true)
            try? recovery.write(
                ComposeRecoveryContent(to: ["jonas@example.com"], subject: "The trip in March", document: text),
                id: UUID(uuidString: "C0000000-0000-4000-8000-0000000000B2")!, isKnown: true)
            connection.unsent.refresh()
        }

        @MainActor
        private static func loadFixtures(again: Bool = false) async {
            ComposeFixtures.register()
            guard let store = await poll({ ComposerServices.shared.activeComposer }) else { return }
            _ = await poll { store.phase == .loading ? nil : true }
            if again || store.phase != .editing { await store.load() }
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
