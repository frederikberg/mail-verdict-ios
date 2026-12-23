import Foundation
import MailVerdictKit
import UIKit

#if DEBUG

    /// Where people and events lead from the mail screens, the composer and an assistant chat,
    /// pictured on the reader's, the composer's and the assistant's own fixtures: the menu behind a
    /// mail's sender with "Show Bob Keller" (x1-4), the Options menu (x1-2) and its tools with the
    /// Assistant submenu laid open, where New Event from This Mail and Add to Contacts are
    /// (x1-2-tools), the question a contact's phone number in a mail asks, naming her (x1-call), the
    /// same question for a number nobody has, with "Add to a Contact…" (x1-call-add), a recipient's
    /// page over the composer, what a chip's "Show <name>" opens (x1-composer-person), and an
    /// assistant chat scrolled to its answer with an event and a person chip (x1-assistant).
    ///
    /// Those run with the calendar and contacts switch on (`switchOnIds`, read by
    /// `ShellScreenshots.prepareLaunch`); x1-4-off and x1-call-off are the same two moments with it
    /// off, which must look exactly like the app without the two areas.
    enum ConnectionsScreenshots {
        static let switchOnIds: Set<String> = [
            "x1-4", "x1-2", "x1-2-tools", "x1-call", "x1-call-add", "x1-composer-person", "x1-assistant",
        ]

        /// Lena Hofmann's mobile in the contacts fixture.
        private static let lenasPhone = URL(string: "tel:+491715550142")!
        /// A number no contact of the fixture has.
        private static let strangersPhone = URL(string: "tel:+4930555012345")!
        /// The chat's answer holding a mail, an event and a person chip.
        private static let answerWithChips = UUID(uuidString: "a5515700-0000-4000-8000-000000000003")!

        static let entries: [MVScreenshotEntry] = [
            reader("x1-4") { reader, _, _ in reader.showSenderMenu() },
            reader("x1-4-off") { reader, _, _ in reader.showSenderMenu() },
            reader("x1-2") { reader, _, _ in reader.showOptionsPreview() },
            reader("x1-2-tools") { reader, _, _ in reader.showOptionsTools() },
            reader("x1-call") { reader, env, conn in
                // The question names whose number it is from the book on the phone: read it first.
                let book = ContactsStoreHolder.shared.store(for: conn, serverURL: env.backendURL)
                await book.refresh()
                reader.showPhoneQuestion(lenasPhone)
            },
            reader("x1-call-add") { reader, env, conn in
                let book = ContactsStoreHolder.shared.store(for: conn, serverURL: env.backendURL)
                await book.refresh()
                reader.showPhoneQuestion(strangersPhone)
            },
            reader("x1-call-off") { reader, _, _ in reader.showPhoneQuestion(lenasPhone) },
            MVScreenshotEntry(
                id: "x1-composer-person",
                destination: .compose(
                    ComposeIntent(
                        id: UUID(uuidString: "C0000000-0000-4000-8000-0000000000B1")!,
                        kind: .mailto(MailtoLink(to: ["lena.hofmann@example.com"])))),
                prepare: { env, conn in
                    ComposeFixtures.register()
                    _ = ContactsStoreHolder.shared.store(for: conn, serverURL: env.backendURL)
                    guard let composer = await poll({ ComposerServices.shared.activeComposer }) else {
                        return await neverReady()
                    }
                    _ = await poll { composer.phase == .loading ? nil : true }
                    if composer.phase != .editing { await composer.load() }
                    ContactsDebugState.shared.requestPersonOverComposer("lena.hofmann@example.com")
                    guard let person = await poll({ ContactsFixtures.activePersonStore }) else {
                        return await neverReady()
                    }
                    _ = await poll { person.isLoading || person.mail == .loading ? nil : true }
                    // The sheet finishes sliding up.
                    try? await Task.sleep(for: .milliseconds(700))
                }),
            MVScreenshotEntry(
                id: "x1-assistant", destination: .route(.assistantChat(AssistantFixtureCorpus.chatId)),
                prepare: { _, _ in
                    // The transcript measures every row before it draws; give it a moment.
                    try? await Task.sleep(for: .milliseconds(800))
                    guard await scrollTranscript(to: answerWithChips) else { return await neverReady() }
                    try? await Task.sleep(for: .milliseconds(300))
                }),
        ]

        /// The fixture conversation in the reader, loaded, then `show` on it. A reader that never
        /// paints never reports ready, so the sweep fails on it instead of taking a picture of an
        /// empty reader: the first reader of a sweep waits for a cold web process, which takes
        /// longer than one `waitUntilLoaded` allows, so it is given a second.
        private static func reader(
            _ id: String,
            show:
                @escaping @MainActor @Sendable (ReaderViewController, AppEnvironment, AppEnvironment.Connection) async
                -> Void
        ) -> MVScreenshotEntry {
            MVScreenshotEntry(
                id: id,
                destination: .route(.reader(ReaderFixtures.context(opening: ReaderFixtures.conversationRowId))),
                prepare: { env, conn in
                    var loaded = await ReaderDebugHook.waitUntilLoaded()
                    if !loaded { loaded = await ReaderDebugHook.waitUntilLoaded() }
                    guard loaded, let reader = ReaderDebugHook.active else { return await neverReady() }
                    await show(reader, env, conn)
                    try? await Task.sleep(for: .milliseconds(800))
                })
        }

        /// Puts one transcript row at the top the way a tap on the status bar lets go of the end:
        /// the transcript stops following its end first, so it does not scroll back down.
        @MainActor
        private static func scrollTranscript(to itemId: UUID) async -> Bool {
            guard let table = await poll({ AssistantDebugState.shared.transcriptTable }),
                let source = table.dataSource as? UITableViewDiffableDataSource<Int, UUID>,
                let path = await poll({ source.indexPath(for: itemId) })
            else { return false }
            _ = table.delegate?.scrollViewShouldScrollToTop?(table)
            table.scrollToRow(at: path, at: .top, animated: false)
            return true
        }

        /// Never returns, so the screen never reports ready and the sweep's own wait fails the
        /// run, as `ReaderScreenshots` does.
        @MainActor
        private static func neverReady() async {
            while true { try? await Task.sleep(for: .seconds(3600)) }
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
