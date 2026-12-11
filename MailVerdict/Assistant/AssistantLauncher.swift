import MailVerdictKit
import SwiftUI

extension AppEnvironment {
    /// Opens a new chat from a starter and shows it: New Chat, the reader's Assistant entries,
    /// "Add Rule". The server turns the starter into the assistant's instruction. An entry that
    /// asks for something specific (summarise, draft a reply, add to the calendar) opens with that
    /// request as the person's first message, so the assistant starts at once; every other chat
    /// waits for the person's first words, and one left without a word is removed by its screen.
    /// `focusingComposer` puts the keyboard up in the new chat's message field.
    func openAssistantChat(_ starter: ChatStarter, connection: Connection, focusingComposer: Bool = false) async {
        do {
            let chat = try await connection.apiClient.createChat(
                ChatCreateRequest(
                    starter: starter, text: AssistantPresentation.openingText(for: starter),
                    timezone: TimeZone.current.identifier, clientId: UUID().uuidString))
            if focusingComposer { focusesComposerOf = chat.id }
            navigationPath.append(.assistantChat(chat.id))
        } catch {
            toasts.show(.init(variant: .error, message: AssistantErrorText.message(for: error)))
        }
    }
}
