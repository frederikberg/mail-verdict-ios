import Foundation
import MailVerdictKit

#if DEBUG

    /// The assistant's screenshot entries: the chat list, a chat holding one item of every kind
    /// (and one of a kind no app knows yet), the same chat with the keyboard up, the add-account
    /// form, and the assistant's settings
    /// with the allowance and the notes. The routes are part of the
    /// shell baseline (`AssistantFixtureCorpus.register()` in `FixtureBootstrap`), so each screen
    /// loads them on its own first read.
    enum AssistantScreenshots {
        static let entries: [MVScreenshotEntry] = [
            MVScreenshotEntry(id: "assistant-list", destination: .route(.assistant)),
            MVScreenshotEntry(
                id: "assistant-chat", destination: .route(.assistantChat(AssistantFixtureCorpus.chatId)),
                prepare: { _, _ in
                    // The transcript measures every row before it draws; give it a moment.
                    try? await Task.sleep(for: .milliseconds(800))
                }),
            MVScreenshotEntry(
                id: "assistant-chat-keyboard", destination: .route(.assistantChat(AssistantFixtureCorpus.chatId)),
                prepare: { environment, _ in
                    // The same request a New Assistant Chat shortcut makes: the composer focused
                    // once the chat has loaded, with the keyboard up over the transcript.
                    environment.focusesComposerOf = AssistantFixtureCorpus.chatId
                    try? await Task.sleep(for: .milliseconds(2000))
                }),
            // Each kind of card a person answers, with its buttons in view.
            card("assistant-chat-approve", item: 5),
            card("assistant-chat-send", item: 6),
            card("assistant-chat-rule", item: 7),
            MVScreenshotEntry(id: "assistant-setup", destination: .route(.assistantSetup)),
            MVScreenshotEntry(id: "assistant-settings", destination: .route(.assistantSettings)),
        ]

        private static func card(_ id: String, item: Int) -> MVScreenshotEntry {
            MVScreenshotEntry(
                id: id, destination: .route(.assistantChat(AssistantFixtureCorpus.chatId)),
                prepare: { _, _ in
                    try? await Task.sleep(for: .milliseconds(800))
                    let row = UUID(uuidString: "a5515700-0000-4000-8000-\(String(format: "%012d", item))")!
                    guard await ConnectionsScreenshots.scrollTranscript(to: row) else {
                        return await ConnectionsScreenshots.neverReady()
                    }
                    try? await Task.sleep(for: .milliseconds(300))
                })
        }
    }

#endif
