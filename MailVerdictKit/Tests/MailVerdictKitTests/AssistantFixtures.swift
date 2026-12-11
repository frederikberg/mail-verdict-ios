import Foundation

@testable import MailVerdictKit

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// JSON for the assistant's shapes, as the server writes them.
enum AssistantFixtures {
    static let chatId = UUID(uuidString: "00000000-0000-0000-0000-0000000000c1")!

    static func uuid(_ n: Int) -> String {
        String(format: "00000000-0000-0000-0000-%012d", n)
    }

    /// The fields every item carries, with `kind` and the rest of its body.
    static func item(
        _ kind: String, id: Int, seq: Int, version: Int, chatId: UUID = chatId, fallback: String = "Fallback",
        body: String
    ) -> String {
        """
        {"id":"\(uuid(id))","chat_id":"\(chatId.uuidString)","seq":\(seq),"version":\(version),"run_id":null,
        "created_at":"2026-12-11T10:00:00Z","updated_at":"2026-12-11T10:00:00Z","fallback_text":"\(fallback)",
        "kind":"\(kind)"\(body.isEmpty ? "" : ",")\(body)}
        """
    }

    static func text(id: Int, seq: Int, version: Int, _ text: String = "Hello", streaming: Bool = false) -> String {
        item(
            "assistant_text", id: id, seq: seq, version: version, body: #""text":"\#(text)","streaming":\#(streaming)"#)
    }

    static func userMessage(id: Int, seq: Int, version: Int, _ text: String = "Hi") -> String {
        item("user_message", id: id, seq: seq, version: version, body: #""text":"\#(text)""#)
    }

    static func confirmation(id: Int, seq: Int, version: Int, state: String = "open", rows: [Int] = [101, 102])
        -> String
    {
        let rowsJSON = rows.map { #"{"id":"\#(uuid($0))","sentence":"Move mail \#($0)","total_count":1}"# }
            .joined(separator: ",")
        let actions =
            state == "open"
            ? #"[{"id":"approve","label":"Do all 2","style":"primary"},{"id":"approve_selected","label":"Do the ticked ones"},{"id":"decline","label":"None"}]"#
            : "[]"
        return item(
            "confirmation", id: id, seq: seq, version: version,
            body:
                #""state":"\#(state)","title":"Move 2 mails","rows":[\#(rowsJSON)],"selectable":true,"actions":\#(actions)"#
        )
    }

    /// A send preview proposing the account's own address, which has no identity row (`null`
    /// identity), with a second address of its own (`uuid(301)`) to choose instead.
    static func sendPreview(id: Int, seq: Int, version: Int, state: String = "open") -> String {
        let own = #"{"identity_id":null,"account_id":"\#(uuid(300))","address":"anna@example.org","name":"Anna"}"#
        let alias = #"{"identity_id":"\#(uuid(301))","account_id":"\#(uuid(300))","address":"info@example.org"}"#
        let actions =
            state == "open"
            ? #"[{"id":"send","label":"Send","style":"primary"},{"id":"edit","label":"Edit"},{"id":"keep","label":"Keep as draft"}]"#
            : "[]"
        return item(
            "send_preview", id: id, seq: seq, version: version,
            body: #"""
                "state":"\#(state)","account_id":"\#(uuid(300))","draft_message_id":"\#(uuid(302))",
                "from_identity":\#(own),"from_options":[\#(own),\#(alias)],
                "to":[{"address":"bob@example.org","known":false}],"subject":"Dinner","body_text":"See you at 8.",
                "actions":\#(actions)
                """#)
    }

    /// A receipt of one sent mail whose undo window ends at `undoUntil`.
    static func sendReceipt(
        id: Int, seq: Int, version: Int, status: String = "ok", canUndo: Bool = true,
        undoUntil: String = "2026-12-11T10:00:10Z"
    ) -> String {
        item(
            "receipt", id: id, seq: seq, version: version,
            body: #"""
                "rows":[{"id":"\#(uuid(401))","icon":"send","sentence":"Sent Dinner to bob@example.org",
                "status":"\#(status)","at":"2026-12-11T10:00:00Z","can_undo":\#(canUndo),
                "undo_until":"\#(undoUntil)"}]
                """#)
    }

    static func page(_ items: [String], version: Int, hasMore: Bool = false) -> String {
        #"{"items":[\#(items.joined(separator: ","))],"version":\#(version),"has_more":\#(hasMore)}"#
    }

    static func chatSummary(
        id: UUID = chatId, version: Int = 1, status: String = "idle", updatedAt: String = "2026-12-11T10:00:00Z",
        title: String = "Heater invoice"
    ) -> String {
        """
        {"id":"\(id.uuidString)","title":"\(title)","title_is_auto":true,"starter_kind":"blank","status":"\(status)",
        "waiting_item_id":null,"preview":"…","version":\(version),"created_at":"2026-12-11T09:00:00Z",
        "updated_at":"\(updatedAt)"}
        """
    }

    static func chatDetail(version: Int = 1, starterKind: String = "blank", origin: String = "null") -> String {
        """
        {"id":"\(chatId.uuidString)","title":"Heater invoice","title_is_auto":true,"starter_kind":"\(starterKind)",
        "status":"idle","waiting_item_id":null,"preview":"","version":\(version),
        "created_at":"2026-12-11T09:00:00Z","updated_at":"2026-12-11T10:00:00Z","starter":{"kind":"\(starterKind)"},
        "origin":\(origin),"secrets":[],"context_tokens":null,"compact_at_tokens":100000}
        """
    }

    static func decodeItem(_ json: String) throws -> AssistantItem {
        try JSONDecoder.mvDefault.decode(AssistantItem.self, from: Data(json.utf8))
    }

    static func ok(_ json: String) -> MVStubURLProtocol.Stub {
        .init(statusCode: 200, headers: ["Content-Type": "application/json"], body: Data(json.utf8))
    }

    static func status(_ code: Int, detail: String) -> MVStubURLProtocol.Stub {
        .init(
            statusCode: code, headers: ["Content-Type": "application/json"],
            body: Data(#"{"detail":"\#(detail)"}"#.utf8))
    }
}

extension URLRequest {
    /// The body as sent; a `URLProtocol` on Linux sees it as a stream.
    func assistantBody() -> Data {
        if let httpBody { return httpBody }
        guard let stream = httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }

    func assistantJSON() -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: assistantBody())) as? [String: Any] ?? [:]
    }
}
