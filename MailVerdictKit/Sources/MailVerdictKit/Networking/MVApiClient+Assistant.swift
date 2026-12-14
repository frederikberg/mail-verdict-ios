import Foundation

// The assistant's routes (`/api/assistant`, mail_verdict/api/assistant.py and
// api/assistant_secrets.py). A secret's value travels in two requests only: `createChat`'s
// `secrets` and `setChatSecret`. No response this file decodes carries one.
extension MVApiClient {

    public func getAssistantState() async throws -> AssistantState {
        try await send(path: "/api/assistant")
    }

    /// Newest activity first; `query` keeps the chats whose title contains it.
    public func listChats(query: String? = nil, cursor: String? = nil, limit: Int = 50) async throws -> ChatList {
        var items = [URLQueryItem(name: "limit", value: String(limit))]
        if let query, !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        if let cursor { items.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await send(path: "/api/assistant/chats", query: items)
    }

    public func createChat(_ request: ChatCreateRequest) async throws -> ChatDetail {
        try await send(path: "/api/assistant/chats", method: "POST", body: try Self.encodeBody(request))
    }

    public func getChat(id: UUID) async throws -> ChatDetail {
        try await send(path: "/api/assistant/chats/\(id)")
    }

    public func renameChat(id: UUID, title: String) async throws -> ChatSummary {
        try await send(
            path: "/api/assistant/chats/\(id)", method: "PATCH",
            body: try Self.encodeBody(ChatUpdateRequest(title: title)))
    }

    public func deleteChat(id: UUID) async throws {
        try await sendNoContent(path: "/api/assistant/chats/\(id)", method: "DELETE")
    }

    /// With neither `sinceVersion` nor `beforeSeq`: the newest `limit` items. `beforeSeq` pages
    /// back from there; `sinceVersion` returns every item added or changed after that version.
    public func listChatItems(
        chatId: UUID, sinceVersion: Int? = nil, beforeSeq: Int? = nil, limit: Int = 100
    ) async throws -> ItemsPage {
        var items = [URLQueryItem(name: "limit", value: String(limit))]
        if let sinceVersion { items.append(URLQueryItem(name: "since_version", value: String(sinceVersion))) }
        if let beforeSeq { items.append(URLQueryItem(name: "before_seq", value: String(beforeSeq))) }
        return try await send(path: "/api/assistant/chats/\(chatId)/items", query: items)
    }

    public func postChatMessage(chatId: UUID, _ request: MessageCreateRequest) async throws -> MessageAccepted {
        try await send(
            path: "/api/assistant/chats/\(chatId)/messages", method: "POST", body: try Self.encodeBody(request))
    }

    public func stopChat(id: UUID) async throws -> ChatSummary {
        try await send(path: "/api/assistant/chats/\(id)/stop", method: "POST")
    }

    public func compactChat(id: UUID) async throws -> ChatSummary {
        try await send(path: "/api/assistant/chats/\(id)/compact", method: "POST")
    }

    public func answerChatItem(chatId: UUID, itemId: UUID, _ request: ItemAnswerRequest) async throws -> AssistantItem {
        try await send(
            path: "/api/assistant/chats/\(chatId)/items/\(itemId)/answer", method: "POST",
            body: try Self.encodeBody(request))
    }

    public func undoChatReceipt(chatId: UUID, itemId: UUID, rowIds: [UUID]?) async throws -> AssistantItem {
        try await send(
            path: "/api/assistant/chats/\(chatId)/items/\(itemId)/undo", method: "POST",
            body: try Self.encodeBody(ItemUndoRequest(rowIds: rowIds)))
    }

    public func listChatSecrets(chatId: UUID) async throws -> [ChatSecret] {
        try await send(path: "/api/assistant/chats/\(chatId)/secrets")
    }

    /// Stores a value under `name` for this chat. The answer names the secret and its state only.
    public func setChatSecret(chatId: UUID, name: String, value: String) async throws -> ChatSecret {
        try await send(
            path: "/api/assistant/chats/\(chatId)/secrets/\(Self.pathSegment(name))", method: "PUT",
            body: try Self.encodeBody(SecretSetRequest(value: value)))
    }

    public func removeChatSecret(chatId: UUID, name: String) async throws {
        try await sendNoContent(
            path: "/api/assistant/chats/\(chatId)/secrets/\(Self.pathSegment(name))", method: "DELETE")
    }

    /// Uploads an image or a PDF to name in a later message's `attachmentIds`. A `413` is larger
    /// than `AssistantState.maxAttachmentBytes`, a `415` not one of its `attachmentContentTypes`.
    public func uploadChatAttachment(chatId: UUID, data: Data, filename: String, contentType: String)
        async throws -> AssistantAttachmentInfo
    {
        try await sendMultipart(
            path: "/api/assistant/chats/\(chatId)/attachments",
            parts: [MVMultipartPart(name: "file", data: data, filename: filename, contentType: contentType)])
    }

    /// The bytes of a file attached to a message of this chat.
    public func getChatAttachment(chatId: UUID, attachmentId: UUID) async throws -> (
        data: Data, contentType: String?, suggestedFilename: String?
    ) {
        try await sendRaw(path: "/api/assistant/chats/\(chatId)/attachments/\(attachmentId)")
    }

    /// The calls behind an item, the model and its token counts.
    public func getChatItemDetails(chatId: UUID, itemId: UUID) async throws -> ItemDetails {
        try await send(path: "/api/assistant/chats/\(chatId)/items/\(itemId)/details")
    }

    public func getAssistantNotes() async throws -> AssistantNotes {
        try await send(path: "/api/assistant/notes")
    }

    /// Replaces the person's part of the notes, and the assistant's part when `update` carries it.
    public func putAssistantNotes(_ update: AssistantNotesUpdate) async throws -> AssistantNotes {
        try await send(path: "/api/assistant/notes", method: "PUT", body: try Self.encodeBody(update))
    }

    /// Stores the person's own Anthropic key, after the server has asked Anthropic whether it works;
    /// a refused key is not stored (422, detail `key_refused`).
    public func putAssistantKey(_ update: AssistantKeyUpdate) async throws -> AssistantKeyStatus {
        try await send(path: "/api/me/assistant-key", method: "PUT", body: try Self.encodeBody(update))
    }

    public func deleteAssistantKey() async throws -> AssistantKeyStatus {
        try await send(path: "/api/me/assistant-key", method: "DELETE")
    }

    /// One contact, for a contact chip's sheet.
    public func getContact(id: UUID) async throws -> ContactResponse {
        try await send(path: "/api/contacts/\(id)")
    }

    /// A name or id that is one path segment (a secret's name, a rule's id). Anything outside
    /// `[A-Za-z0-9_-]` is percent-encoded rather than sent as a different path.
    static func pathSegment(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_")))
            ?? value
    }
}
