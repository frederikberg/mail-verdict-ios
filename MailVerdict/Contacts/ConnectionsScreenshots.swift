import Foundation
import MailVerdictKit

#if DEBUG

    /// Where people and events lead from the mail screens, the composer and an assistant chat,
    /// pictured on the reader's, the composer's and the assistant's own fixtures: the menu behind a
    /// mail's sender with "Show Bob Keller" (x1-4), the Options menu (x1-2), the question a phone
    /// number in a mail asks with "Add to a Contact…" (x1-call), a recipient's page over the
    /// composer, what a chip's "Show Contact" opens (x1-composer-person), and an assistant chat whose
    /// event and contact chips open their pages (x1-assistant).
    ///
    /// Those run with the calendar and contacts switch on (`switchOnIds`, read by
    /// `ShellScreenshots.prepareLaunch`); x1-4-off and x1-call-off are the same two moments with it
    /// off, which must look exactly like the app without the two areas.
    enum ConnectionsScreenshots {
        static let switchOnIds: Set<String> = ["x1-4", "x1-2", "x1-call", "x1-composer-person", "x1-assistant"]

        private static let phone = URL(string: "tel:+491715550142")!

        static let entries: [MVScreenshotEntry] = [
            reader("x1-4") { $0.showSenderMenu() },
            reader("x1-4-off") { $0.showSenderMenu() },
            reader("x1-2") { $0.showOptionsPreview() },
            reader("x1-call") { $0.showPhoneQuestion(phone) },
            reader("x1-call-off") { $0.showPhoneQuestion(phone) },
            MVScreenshotEntry(
                id: "x1-composer-person",
                destination: .compose(
                    ComposeIntent(
                        id: UUID(uuidString: "C0000000-0000-4000-8000-0000000000B1")!,
                        kind: .mailto(MailtoLink(to: ["lena.hofmann@example.com"])))),
                prepare: { env, conn in
                    ComposeFixtures.register()
                    _ = ContactsStoreHolder.shared.store(for: conn, serverURL: env.backendURL)
                    guard let composer = await poll({ ComposerServices.shared.activeComposer }) else { return }
                    _ = await poll { composer.phase == .loading ? nil : true }
                    if composer.phase != .editing { await composer.load() }
                    ContactsDebugState.shared.requestPersonOverComposer("lena.hofmann@example.com")
                    guard let person = await poll({ ContactsFixtures.activePersonStore }) else { return }
                    _ = await poll { person.isLoading || person.mail == .loading ? nil : true }
                    // The sheet finishes sliding up.
                    try? await Task.sleep(for: .milliseconds(700))
                }),
            MVScreenshotEntry(
                id: "x1-assistant", destination: .route(.assistantChat(AssistantFixtureCorpus.chatId)),
                prepare: { _, _ in
                    // The transcript measures every row before it draws; give it a moment.
                    try? await Task.sleep(for: .milliseconds(800))
                }),
        ]

        /// The fixture conversation in the reader, loaded, then `show` on it.
        private static func reader(_ id: String, show: @escaping @MainActor @Sendable (ReaderViewController) -> Void)
            -> MVScreenshotEntry
        {
            MVScreenshotEntry(
                id: id,
                destination: .route(.reader(ReaderFixtures.context(opening: ReaderFixtures.conversationRowId))),
                prepare: { _, _ in
                    guard await ReaderDebugHook.waitUntilLoaded(), let reader = ReaderDebugHook.active else { return }
                    show(reader)
                    try? await Task.sleep(for: .milliseconds(800))
                })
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
