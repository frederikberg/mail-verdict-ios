import Foundation
import MailVerdictKit

#if DEBUG

    /// The assistant's screenshot entries: the chat list, a chat holding one item of every kind
    /// (and one of a kind no app knows yet), the add-account form, and the assistant's settings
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
            MVScreenshotEntry(id: "assistant-setup", destination: .route(.assistantSetup)),
            MVScreenshotEntry(id: "assistant-settings", destination: .route(.assistantSettings)),
        ]
    }

#endif
