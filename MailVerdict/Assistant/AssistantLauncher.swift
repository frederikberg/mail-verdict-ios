import MailVerdictKit
import SwiftUI

extension AppEnvironment {
    /// Opens a new chat from a starter and shows it: New Chat, "Ask About This Mail", "Add Rule".
    /// The server turns the starter into the assistant's instruction; the chat waits for the
    /// person's first words. A chat left without a word is removed again by its screen.
    func openAssistantChat(_ starter: ChatStarter, connection: Connection) async {
        do {
            let chat = try await connection.apiClient.createChat(
                ChatCreateRequest(starter: starter, timezone: TimeZone.current.identifier, clientId: UUID().uuidString))
            navigationPath.append(.assistantChat(chat.id))
        } catch {
            toasts.show(.init(variant: .error, message: AssistantErrorText.message(for: error)))
        }
    }
}
