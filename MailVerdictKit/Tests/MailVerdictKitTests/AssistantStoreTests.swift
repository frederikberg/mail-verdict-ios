import XCTest

@testable import MailVerdictKit

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@MainActor
final class AssistantChatStoreTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "assistant-tests-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        MVStubURLProtocol.reset()
    }

    private func client() -> MVApiClient {
        let factory = try! MVRequestFactory(
            baseURL: "https://stub.example.com", deviceName: "Test iPhone", authProvider: { .none })
        return MVApiClient(requestFactory: factory, urlSession: MVStubURLProtocol.makeSession())
    }

    private var chatPath: String { "/api/assistant/chats/\(AssistantFixtures.chatId.uuidString)" }

    private func loadedStore(items: [String] = [], version: Int = 1) async -> AssistantChatStore {
        MVStubURLProtocol.stubsByPath = [
            chatPath: AssistantFixtures.ok(AssistantFixtures.chatDetail(version: version)),
            chatPath + "/items": AssistantFixtures.ok(AssistantFixtures.page(items, version: version)),
        ]
        let store = AssistantChatStore(
            chatId: AssistantFixtures.chatId, apiClient: client(), drafts: AssistantDraftStore(defaults: defaults),
            timeZone: { "Europe/Berlin" })
        await store.load()
        return store
    }

    /// A refused message is not in the transcript, so the composer must still hold it, and the
    /// person must read why.
    func testARefusedMessageStaysInTheComposerAndSaysWhy() async {
        let store = await loadedStore()
        store.draft = "Archive everything from LinkedIn"
        MVStubURLProtocol.stubsByPath[chatPath + "/messages"] = AssistantFixtures.status(
            429, detail: "allowance_exhausted")
        await store.send()
        XCTAssertEqual(store.draft, "Archive everything from LinkedIn")
        XCTAssertNotNil(store.composerError)
        XCTAssertTrue(store.items.isEmpty)

        // Kept across a relaunch too.
        let reopened = AssistantChatStore(
            chatId: AssistantFixtures.chatId, apiClient: client(), drafts: AssistantDraftStore(defaults: defaults))
        XCTAssertEqual(reopened.draft, "Archive everything from LinkedIn")
    }

    func testATakenMessageLeavesTheComposerAndAppearsAsTheServersItem() async throws {
        let store = await loadedStore()
        store.draft = "  What needs my answer?  "
        MVStubURLProtocol.stubsByPath[chatPath + "/messages"] = AssistantFixtures.ok(
            #"{"chat":\#(AssistantFixtures.chatSummary(version: 2, status: "running")),"item":\#(AssistantFixtures.userMessage(id: 1, seq: 1, version: 2, "What needs my answer?"))}"#
        )
        await store.send()
        XCTAssertEqual(store.draft, "")
        XCTAssertEqual(store.items.map(\.id.uuidString), [AssistantFixtures.uuid(1)])
        XCTAssertTrue(store.isRunning)
        let body = try XCTUnwrap(MVStubURLProtocol.capturedRequests.last?.assistantJSON())
        XCTAssertEqual(body["text"] as? String, "What needs my answer?")
        XCTAssertEqual(body["timezone"] as? String, "Europe/Berlin")
        XCTAssertNotNil(body["client_id"] as? String)
    }

    /// A retry of the same text after a dropped answer carries the same client id, so the server
    /// answers with the message it already took instead of storing it twice.
    func testARetryOfTheSameMessageReusesItsClientId() async throws {
        let store = await loadedStore()
        store.draft = "Hello"
        MVStubURLProtocol.stubsByPath[chatPath + "/messages"] = .init(
            statusCode: 0, headers: [:], body: Data(), failure: .networkConnectionLost)
        await store.send()
        await store.send()
        let ids = MVStubURLProtocol.capturedRequests.filter { $0.url?.path.hasSuffix("/messages") ?? false }
            .map { $0.assistantJSON()["client_id"] as? String }
        XCTAssertEqual(ids.count, 2)
        XCTAssertEqual(Set(ids.compactMap { $0 }).count, 1)
    }

    func testDoTheTickedOnesNamesOnlyTheTickedRows() async throws {
        let store = await loadedStore(items: [AssistantFixtures.confirmation(id: 7, seq: 1, version: 1)])
        let item = try XCTUnwrap(store.waitingItem)
        let rowToUntick = try XCTUnwrap(UUID(uuidString: AssistantFixtures.uuid(101)))
        store.toggleTick(rowToUntick, in: item.id)
        let selected = try XCTUnwrap(item.actions.first { $0.id == "approve_selected" })
        MVStubURLProtocol.stubsByPath[chatPath + "/items/\(item.id.uuidString)/answer"] = AssistantFixtures.ok(
            AssistantFixtures.confirmation(id: 7, seq: 1, version: 2, state: "partly_approved"))
        await store.answer(item, with: selected)
        let body = try XCTUnwrap(MVStubURLProtocol.capturedRequests.last?.assistantJSON())
        XCTAssertEqual(body["decision"] as? String, "approve_selected")
        XCTAssertEqual(body["row_ids"] as? [String], [AssistantFixtures.uuid(102)])
        XCTAssertNil(store.waitingItem)
    }

    func testNothingTickedCannotBeApproved() async throws {
        let store = await loadedStore(items: [AssistantFixtures.confirmation(id: 7, seq: 1, version: 1)])
        let item = try XCTUnwrap(store.waitingItem)
        for row in [101, 102] { store.toggleTick(UUID(uuidString: AssistantFixtures.uuid(row))!, in: item.id) }
        let selected = try XCTUnwrap(item.actions.first { $0.id == "approve_selected" })
        let decline = try XCTUnwrap(item.actions.first { $0.id == "decline" })
        XCTAssertFalse(store.isEnabled(selected, on: item))
        XCTAssertTrue(store.isEnabled(decline, on: item))
    }

    /// Another device answered first: the item is read again and shows that answer, rather than
    /// an error on this one.
    func testAnAnswerAnotherDeviceBeatIsReadAgain() async throws {
        let store = await loadedStore(items: [AssistantFixtures.confirmation(id: 7, seq: 1, version: 1)])
        let item = try XCTUnwrap(store.waitingItem)
        MVStubURLProtocol.stubsByPath[chatPath + "/items/\(item.id.uuidString)/answer"] = AssistantFixtures.status(
            409, detail: "already_answered")
        MVStubURLProtocol.stubsByPath[chatPath + "/items"] = AssistantFixtures.ok(
            AssistantFixtures.page(
                [AssistantFixtures.confirmation(id: 7, seq: 1, version: 2, state: "approved")], version: 2))
        await store.answer(item, with: item.actions[0])
        for _ in 0..<200 where store.waitingItem != nil { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertNil(store.itemErrors[item.id])
        XCTAssertNil(store.waitingItem)
        XCTAssertTrue(
            MVStubURLProtocol.capturedRequests.contains { $0.url?.query?.contains("since_version=1") ?? false })
    }

    func testLiveItemsOfThisChatMergeAndOthersAreIgnored() async throws {
        let store = await loadedStore(items: [AssistantFixtures.text(id: 1, seq: 1, version: 1, "Hel", streaming: true)]
        )
        let other = UUID()
        store.apply([
            .assistantItem(
                chatId: AssistantFixtures.chatId,
                item: try AssistantFixtures.decodeItem(AssistantFixtures.text(id: 1, seq: 1, version: 2, "Hello"))),
            .assistantItem(
                chatId: other,
                item: try AssistantFixtures.decodeItem(
                    AssistantFixtures.text(id: 9, seq: 2, version: 3, "Not mine", streaming: false))),
        ])
        XCTAssertEqual(store.items.count, 1)
        guard case .assistantText(let text) = store.items[0].content else { return XCTFail() }
        XCTAssertEqual(text.text, "Hello")
    }

    /// The value goes to the secret route and nowhere the store keeps.
    func testASecretGoesOnlyToItsRouteAndTheStoreKeepsItsNameAlone() async throws {
        let store = await loadedStore()
        let sentinel = "pw-SENTINEL-93a1"
        MVStubURLProtocol.stubsByPath[chatPath + "/secrets/password"] = AssistantFixtures.ok(
            #"{"name":"password","state":"set","used_for":null,"created_at":"2026-12-11T10:00:00Z","expires_at":"2026-12-12T10:00:00Z"}"#
        )
        let saved = await store.saveSecret(name: "password", value: sentinel)
        XCTAssertTrue(saved)
        let request = try XCTUnwrap(MVStubURLProtocol.capturedRequests.last)
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.url?.path, chatPath + "/secrets/password")
        XCTAssertEqual(request.assistantJSON()["value"] as? String, sentinel)
        XCTAssertEqual(store.secrets.map(\.name), ["password"])
        XCTAssertFalse(String(reflecting: store.secrets).contains(sentinel))
        XCTAssertFalse(store.draft.contains(sentinel))
        XCTAssertFalse(defaults.dictionaryRepresentation().description.contains(sentinel))
    }

    /// An account without sender identities proposes its own address with a null identity; the
    /// preview must stay a card with its buttons, not fall back to its text.
    func testASendPreviewFromAnAddressWithoutAnIdentityKeepsItsButtons() async throws {
        let store = await loadedStore(items: [AssistantFixtures.sendPreview(id: 8, seq: 1, version: 1)])
        let item = try XCTUnwrap(store.waitingItem)
        guard case .sendPreview(let preview) = item.content else { return XCTFail("drawn as \(item.content)") }
        XCTAssertNil(preview.fromIdentity.identityId)
        XCTAssertEqual(item.actions.map(\.id), ["send", "edit", "keep"])
        XCTAssertNil(store.sender(of: item)?.identityId)

        MVStubURLProtocol.stubsByPath[chatPath + "/items/\(item.id.uuidString)/answer"] = AssistantFixtures.ok(
            AssistantFixtures.sendPreview(id: 8, seq: 1, version: 2, state: "sent"))
        await store.answer(item, with: item.actions[0])
        let body = try XCTUnwrap(MVStubURLProtocol.capturedRequests.last?.assistantJSON())
        XCTAssertEqual(body["decision"] as? String, "send")
        XCTAssertNil(body["from_identity_id"], "the proposed sender has no identity to name")
    }

    /// Choosing the other address names its identity; choosing back the one without an identity
    /// names none, and each choice is drawn anew.
    func testChoosingASenderNamesItsIdentityOnlyWhenItHasOne() async throws {
        let store = await loadedStore(items: [AssistantFixtures.sendPreview(id: 8, seq: 1, version: 1)])
        let item = try XCTUnwrap(store.waitingItem)
        guard case .sendPreview(let preview) = item.content else { return XCTFail() }
        let alias = try XCTUnwrap(preview.fromOptions.first { $0.identityId != nil })
        let own = try XCTUnwrap(preview.fromOptions.first { $0.identityId == nil })
        let proposedKey = store.renderKey(of: item)
        store.chooseSender(alias, for: item.id)
        XCTAssertNotEqual(store.renderKey(of: item), proposedKey)
        let aliasKey = store.renderKey(of: item)
        store.chooseSender(own, for: item.id)
        XCTAssertNotEqual(store.renderKey(of: item), aliasKey)

        let answerPath = chatPath + "/items/\(item.id.uuidString)/answer"
        MVStubURLProtocol.stubsByPath[answerPath] = AssistantFixtures.status(500, detail: "boom")
        await store.answer(item, with: item.actions[0])
        XCTAssertNil(MVStubURLProtocol.capturedRequests.last?.assistantJSON()["from_identity_id"])
        store.chooseSender(alias, for: item.id)
        await store.answer(item, with: item.actions[0])
        XCTAssertEqual(
            MVStubURLProtocol.capturedRequests.last?.assistantJSON()["from_identity_id"] as? String,
            AssistantFixtures.uuid(301))
    }

    func testADeletedChatSaysSo() async {
        let store = await loadedStore()
        store.apply([.assistantChatDeleted(AssistantFixtures.chatId)])
        XCTAssertTrue(store.isDeleted)
    }
}

@MainActor
final class AssistantChatListStoreTests: XCTestCase {

    override func tearDown() async throws {
        MVStubURLProtocol.reset()
    }

    private func store() -> AssistantChatListStore {
        let factory = try! MVRequestFactory(
            baseURL: "https://stub.example.com", deviceName: "Test iPhone", authProvider: { .none })
        return AssistantChatListStore(
            apiClient: MVApiClient(requestFactory: factory, urlSession: MVStubURLProtocol.makeSession()),
            now: { ISO8601DateFormatter().date(from: "2026-12-11T12:00:00Z")! })
    }

    private func summary(_ id: UUID, updatedAt: String, title: String = "Chat") throws -> ChatSummary {
        try JSONDecoder.mvDefault.decode(
            ChatSummary.self,
            from: Data(AssistantFixtures.chatSummary(id: id, updatedAt: updatedAt, title: title).utf8))
    }

    func testAChatWithNewActivityMovesToTheTop() async throws {
        let list = store()
        let a = UUID(), b = UUID()
        MVStubURLProtocol.stub = AssistantFixtures.ok(
            #"{"chats":[\#(AssistantFixtures.chatSummary(id: a, updatedAt: "2026-12-11T11:00:00Z")),\#(AssistantFixtures.chatSummary(id: b, updatedAt: "2026-12-01T11:00:00Z"))],"next_cursor":null}"#
        )
        await list.load()
        list.apply([.assistantChat(try summary(b, updatedAt: "2026-12-11T11:30:00Z"))])
        XCTAssertEqual(list.visibleChats.map(\.id), [b, a])
        XCTAssertEqual(list.sections(calendar: Calendar(identifier: .gregorian)).map(\.title), ["Today"])
        list.apply([.assistantChatDeleted(a)])
        XCTAssertEqual(list.visibleChats.map(\.id), [b])
    }

    /// Undo within the window sends nothing at all.
    func testUndoingADeleteSendsNoDelete() async throws {
        let list = store()
        let a = UUID()
        MVStubURLProtocol.stub = AssistantFixtures.ok(
            #"{"chats":[\#(AssistantFixtures.chatSummary(id: a))],"next_cursor":null}"#)
        await list.load()
        _ = list.delete(a)
        XCTAssertTrue(list.visibleChats.isEmpty)
        list.undoDelete(a)
        XCTAssertEqual(list.visibleChats.map(\.id), [a])
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertFalse(MVStubURLProtocol.capturedRequests.contains { $0.httpMethod == "DELETE" })
    }
}

final class AssistantLiveMappingTests: XCTestCase {
    private func map(_ name: String, _ json: String) -> MVLiveInvalidation {
        LiveEventHub.mapRecord(MVSseRecord(id: "1-1", name: name, data: json))
    }

    func testAnItemEventCarriesTheWholeItem() throws {
        let json =
            #"{"chat_id":"\#(AssistantFixtures.chatId.uuidString)","item":\#(AssistantFixtures.text(id: 1, seq: 1, version: 4, "Hi"))}"#
        guard case .assistantItem(let chatId, let item) = map("assistant.item", json) else { return XCTFail() }
        XCTAssertEqual(chatId, AssistantFixtures.chatId)
        XCTAssertEqual(item.version, 4)
    }

    /// A payload this app cannot read still makes the chat read itself again.
    func testAnUnreadablePayloadStillNamesItsChat() {
        let json = #"{"chat_id":"\#(AssistantFixtures.chatId.uuidString)","item":{"surprise":true}}"#
        XCTAssertEqual(map("assistant.item", json), .assistantStale(chatId: AssistantFixtures.chatId))
        XCTAssertEqual(map("assistant.chat", "{}"), .assistantStale(chatId: nil))
    }

    func testTheNotesEventIsIgnored() {
        XCTAssertEqual(map("assistant.notes", #"{"updated_at":"2026-12-11T10:00:00Z"}"#), .ignored(.assistantNotes))
    }

    func testChatSecretsAndDeletionEventsMap() {
        let id = AssistantFixtures.chatId.uuidString
        XCTAssertEqual(
            map("assistant.chat_deleted", #"{"chat_id":"\#(id)"}"#), .assistantChatDeleted(AssistantFixtures.chatId))
        let secrets =
            #"{"chat_id":"\#(id)","secrets":[{"name":"password","state":"used","used_for":"Gmail","created_at":"2026-12-11T10:00:00Z","expires_at":"2026-12-12T10:00:00Z"}]}"#
        guard case .assistantSecrets(_, let list) = map("assistant.secrets", secrets) else { return XCTFail() }
        XCTAssertEqual(list.first?.usedFor, "Gmail")
    }
}
