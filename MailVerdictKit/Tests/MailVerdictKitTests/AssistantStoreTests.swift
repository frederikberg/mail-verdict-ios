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

    /// The field empties the moment Send is pressed, however long the server takes, while the
    /// text stays saved on the device until the server has it; refused, it comes back ahead of
    /// anything typed since.
    func testTheComposerEmptiesAtOnceAndARefusalPutsTheTextBack() async throws {
        let store = await loadedStore()
        store.draft = "Archive everything from LinkedIn"
        var refusal = AssistantFixtures.status(503, detail: "assistant_unavailable")
        refusal.delay = 0.3
        MVStubURLProtocol.stubsByPath[chatPath + "/messages"] = refusal
        let sending = Task { await store.send() }
        while !store.isSending { await Task.yield() }
        XCTAssertEqual(store.draft, "", "the field is empty while the message is on its way")
        XCTAssertEqual(
            AssistantDraftStore(defaults: defaults).draft(for: AssistantFixtures.chatId),
            "Archive everything from LinkedIn", "and the text is still saved on the device")
        store.draft = "and Xing"
        await sending.value
        XCTAssertEqual(store.draft, "Archive everything from LinkedIn\nand Xing")
        XCTAssertNotNil(store.composerError)
        XCTAssertEqual(
            AssistantDraftStore(defaults: defaults).draft(for: AssistantFixtures.chatId),
            "Archive everything from LinkedIn\nand Xing")
    }

    func testATakenMessageLeavesTheComposerAndAppearsAsTheServersItem() async throws {
        let store = await loadedStore()
        store.draft = "  What needs my answer?  "
        MVStubURLProtocol.stubsByPath[chatPath + "/messages"] = AssistantFixtures.ok(
            #"{"chat":\#(AssistantFixtures.chatSummary(version: 2, status: "running")),"item":\#(AssistantFixtures.userMessage(id: 1, seq: 1, version: 2, "What needs my answer?"))}"#
        )
        await store.send()
        XCTAssertEqual(store.draft, "")
        XCTAssertEqual(AssistantDraftStore(defaults: defaults).draft(for: AssistantFixtures.chatId), "")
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

    // MARK: Attachments

    private func limits(types: [String] = ["image/jpeg", "application/pdf"], maxBytes: Int = 1_000_000)
        -> AssistantState
    {
        AssistantState(
            available: true, unavailableReason: nil, provider: "Provider", providerNoticePending: false,
            webLookup: false,
            allowance: AssistantAllowance(
                limited: false, usedFraction: 0, exhausted: false, resetsAt: Date(), usedEur: nil),
            ownKey: AssistantKeyStatus(configured: false, hint: nil, usedEur: nil),
            waitingChats: 0, maxAttachmentBytes: maxBytes, attachmentContentTypes: types, setupUnavailable: nil)
    }

    /// A picked file is uploaded to the chat at once and goes with the next message by its id;
    /// once the server took the message, the composer is empty of it.
    func testAPickedFileGoesWithTheNextMessage() async throws {
        let store = await loadedStore()
        MVStubURLProtocol.stubsByPath[chatPath + "/attachments"] = AssistantFixtures.ok(
            #"{"id":"\#(AssistantFixtures.uuid(40))","filename":"flyer.jpg","content_type":"image/jpeg","size_bytes":3}"#
        )
        await store.attach(filename: "flyer.jpg", contentType: "image/jpeg", data: Data([1, 2, 3]), limits: limits())
        XCTAssertEqual(store.attachments.map(\.attachmentId?.uuidString), [AssistantFixtures.uuid(40).uppercased()])
        let upload = try XCTUnwrap(MVStubURLProtocol.capturedRequests.last)
        XCTAssertEqual(upload.httpMethod, "POST")
        XCTAssertTrue(upload.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data") ?? false)
        XCTAssertTrue(String(decoding: upload.assistantBody(), as: UTF8.self).contains(#"filename="flyer.jpg""#))

        store.draft = "Add this to my calendar"
        MVStubURLProtocol.stubsByPath[chatPath + "/messages"] = AssistantFixtures.ok(
            #"{"chat":\#(AssistantFixtures.chatSummary(version: 2, status: "running")),"item":\#(AssistantFixtures.userMessage(id: 1, seq: 1, version: 2))}"#
        )
        await store.send()
        let body = try XCTUnwrap(MVStubURLProtocol.capturedRequests.last?.assistantJSON())
        XCTAssertEqual(
            (body["attachment_ids"] as? [String])?.map { $0.lowercased() }, [AssistantFixtures.uuid(40)])
        XCTAssertTrue(store.attachments.isEmpty)
    }

    /// A message the server refuses keeps its files with its text.
    func testARefusedMessageKeepsItsFiles() async throws {
        let store = await loadedStore()
        MVStubURLProtocol.stubsByPath[chatPath + "/attachments"] = AssistantFixtures.ok(
            #"{"id":"\#(AssistantFixtures.uuid(40))","filename":"a.pdf","content_type":"application/pdf","size_bytes":1}"#
        )
        await store.attach(filename: "a.pdf", contentType: "application/pdf", data: Data([1]), limits: limits())
        store.draft = "Read this"
        MVStubURLProtocol.stubsByPath[chatPath + "/messages"] = AssistantFixtures.status(429, detail: "x")
        await store.send()
        XCTAssertEqual(store.attachments.count, 1)
        XCTAssertEqual(store.draft, "Read this")
    }

    /// What the server would refuse is refused before anything is uploaded, saying why.
    func testAFileTheServerWouldRefuseIsNeverUploaded() async {
        let store = await loadedStore()
        let before = MVStubURLProtocol.capturedRequests.count
        await store.attach(filename: "a.zip", contentType: "application/zip", data: Data([1]), limits: limits())
        XCTAssertTrue(store.composerError?.contains("only images and PDFs") ?? false, store.composerError ?? "nil")
        await store.attach(
            filename: "big.jpg", contentType: "image/jpeg", data: Data(count: 2_000_001),
            limits: limits(maxBytes: 2_000_000))
        XCTAssertEqual(store.composerError, "big.jpg is too large to attach (at most 2 MB).")
        XCTAssertEqual(MVStubURLProtocol.capturedRequests.count, before)
        XCTAssertTrue(store.attachments.isEmpty)
    }

    func testAnUploadTheServerRefusesLeavesNoFileAndSaysWhy() async {
        let store = await loadedStore()
        MVStubURLProtocol.stubsByPath[chatPath + "/attachments"] = AssistantFixtures.status(413, detail: "too large")
        await store.attach(filename: "a.pdf", contentType: "application/pdf", data: Data([1]), limits: nil)
        XCTAssertTrue(store.attachments.isEmpty)
        XCTAssertTrue(store.composerError?.hasPrefix("a.pdf could not be attached") ?? false)
    }

    /// Switching technical details on re-measures exactly the items that gain the details button.
    func testTechnicalDetailsChangeTheDrawnItemsThatOfferThem() async throws {
        let store = await loadedStore(items: [
            AssistantFixtures.userMessage(id: 1, seq: 1, version: 1),
            AssistantFixtures.text(id: 2, seq: 2, version: 1),
        ])
        let before = store.items.map { store.renderKey(of: $0) }
        store.showsTechnicalDetails = true
        let after = store.items.map { store.renderKey(of: $0) }
        XCTAssertEqual(before[0], after[0])
        XCTAssertNotEqual(before[1], after[1])
    }

    func testADeletedChatSaysSo() async {
        let store = await loadedStore()
        store.apply([.assistantChatDeleted(AssistantFixtures.chatId)])
        XCTAssertTrue(store.isDeleted)
    }

    /// The server names a chat after its first exchange; the open chat takes the new title from
    /// the chat event.
    func testATitleTheServerSetsLaterReachesTheOpenChat() async throws {
        let store = await loadedStore()
        XCTAssertEqual(store.title, "Heater invoice")
        store.apply([
            .assistantChat(
                try JSONDecoder.mvDefault.decode(
                    ChatSummary.self,
                    from: Data(
                        AssistantFixtures.chatSummary(updatedAt: "2026-12-11T10:01:00Z", title: "Heater repair quote")
                            .utf8)))
        ])
        XCTAssertEqual(store.title, "Heater repair quote")
    }

    /// The window closed between drawing the button and pressing it: the server leaves the row
    /// as it was, and the person reads that the mail has gone.
    func testALateUndoOfASendSaysItWasAlreadySent() async throws {
        let store = await loadedStore(items: [AssistantFixtures.sendReceipt(id: 8, seq: 1, version: 1)])
        let item = try XCTUnwrap(store.items.first)
        MVStubURLProtocol.stubsByPath[chatPath + "/items/\(item.id.uuidString)/undo"] = AssistantFixtures.ok(
            AssistantFixtures.sendReceipt(id: 8, seq: 1, version: 2, canUndo: false))
        await store.undo(item, rowIds: [UUID(uuidString: AssistantFixtures.uuid(401))!])
        XCTAssertEqual(store.itemErrors[item.id], "Already sent. It can no longer be taken back.")
    }

    func testAnUndoneSendSaysNothingMore() async throws {
        let store = await loadedStore(items: [AssistantFixtures.sendReceipt(id: 8, seq: 1, version: 1)])
        let item = try XCTUnwrap(store.items.first)
        MVStubURLProtocol.stubsByPath[chatPath + "/items/\(item.id.uuidString)/undo"] = AssistantFixtures.ok(
            AssistantFixtures.sendReceipt(id: 8, seq: 1, version: 2, status: "undone", canUndo: false))
        await store.undo(item, rowIds: nil)
        XCTAssertNil(store.itemErrors[item.id])
    }

    func testASendsUndoIsOfferedOnlyInsideItsWindow() throws {
        let item = try AssistantFixtures.decodeItem(AssistantFixtures.sendReceipt(id: 8, seq: 1, version: 1))
        guard case .receipt(let receipt) = item.content else { return XCTFail() }
        let row = receipt.rows[0]
        let formatter = ISO8601DateFormatter()
        XCTAssertTrue(row.offersUndo(at: formatter.date(from: "2026-12-11T10:00:09Z")!))
        XCTAssertFalse(row.offersUndo(at: formatter.date(from: "2026-12-11T10:00:10Z")!))
    }

    func testASetupChatOnAServerWithoutAnEncryptionKeyPointsToTheForm() {
        XCTAssertEqual(
            AssistantErrorText.message(for: MVError.detail("no_encryption_key", statusCode: 503)),
            "This server cannot add accounts through the assistant. Set the account up by hand.")
    }
}

@MainActor
final class AssistantStatusStoreTests: XCTestCase {
    override func tearDown() async throws {
        MVStubURLProtocol.reset()
    }

    private func loadedStore(setupUnavailable: String) async -> AssistantStatusStore {
        let factory = try! MVRequestFactory(
            baseURL: "https://stub.example.com", deviceName: "Test iPhone", authProvider: { .none })
        MVStubURLProtocol.stub = AssistantFixtures.ok(
            #"{"available":true,"provider":"Example AI","provider_notice_pending":false,"web_lookup":false,"allowance":{"limited":false,"used_fraction":0,"exhausted":false,"resets_at":"2027-01-01T00:00:00Z","used_eur":null},"own_key":{"configured":false,"hint":null,"used_eur":null},"waiting_chats":0,"max_attachment_bytes":1000,"attachment_content_types":[],"setup_unavailable":\#(setupUnavailable)}"#
        )
        let store = AssistantStatusStore(
            apiClient: MVApiClient(requestFactory: factory, urlSession: MVStubURLProtocol.makeSession()))
        await store.loadState()
        return store
    }

    /// The assistant answers but cannot add accounts: adding one opens the form with the
    /// server's words.
    func testSetupUnavailableSendsAddingAnAccountToTheFormWithTheServersWords() async {
        let store = await loadedStore(
            setupUnavailable: #"{"reason":"no_encryption_key","text":"Accounts are added by hand here."}"#)
        XCTAssertTrue(store.isAvailable)
        XCTAssertFalse(store.canSetUpAccounts)
        XCTAssertEqual(store.setupUnavailableText, "Accounts are added by hand here.")
    }

    private static func state(provider: String?, pending: Bool) -> String {
        let name = provider.map { "\"\($0)\"" } ?? "null"
        return
            #"{"available":true,"provider":\#(name),"provider_notice_pending":\#(pending),"web_lookup":false,"allowance":{"limited":false,"used_fraction":0,"exhausted":false,"resets_at":"2027-01-01T00:00:00Z","used_eur":null},"own_key":{"configured":false,"hint":null,"used_eur":null},"waiting_chats":0,"max_attachment_bytes":1000,"attachment_content_types":[]}"#
    }

    private func statusStore() -> AssistantStatusStore {
        let factory = try! MVRequestFactory(
            baseURL: "https://stub.example.com", deviceName: "Test iPhone", authProvider: { .none })
        return AssistantStatusStore(
            apiClient: MVApiClient(requestFactory: factory, urlSession: MVStubURLProtocol.makeSession()))
    }

    /// A shortcut opens a chat straight away only while the server reports no pending notice; on
    /// a cold launch the state is read first.
    func testAChatOpensDirectlyOnlyAfterTheProviderNotice() async {
        MVStubURLProtocol.stubsByPath["/api/assistant"] = AssistantFixtures.ok(Self.state(provider: "A", pending: true))
        let pending = await statusStore().opensChatsDirectly()
        XCTAssertFalse(pending)
        MVStubURLProtocol.stubsByPath["/api/assistant"] = AssistantFixtures.ok(
            Self.state(provider: "A", pending: false))
        let acknowledged = await statusStore().opensChatsDirectly()
        XCTAssertTrue(acknowledged)
        MVStubURLProtocol.stubsByPath["/api/assistant"] = AssistantFixtures.status(503, detail: "down")
        let unknown = await statusStore().opensChatsDirectly()
        XCTAssertFalse(unknown, "an unknown state lands on the chat list")
        XCTAssertEqual(MVShortcutTarget.newAssistantChat.path, [.assistant], "the chat opens over the chat list")
    }

    /// The OK writes the provider that was shown, and the notice stays gone once the server
    /// agrees. When the admin then changes provider, the server's pending flag brings it back.
    func testTheProviderNoticeReturnsWhenTheProviderChanges() async throws {
        let store = statusStore()
        MVStubURLProtocol.stubsByPath["/api/assistant"] = AssistantFixtures.ok(Self.state(provider: "A", pending: true))
        MVStubURLProtocol.stubsByPath["/api/settings/assistant"] = AssistantFixtures.ok("{}")
        await store.loadState()
        XCTAssertTrue(store.showsProviderNotice)
        MVStubURLProtocol.stubsByPath["/api/assistant"] = AssistantFixtures.ok(
            Self.state(provider: "A", pending: false))
        await store.acknowledgeProviderNotice()
        XCTAssertFalse(store.showsProviderNotice)
        let write = try XCTUnwrap(MVStubURLProtocol.capturedRequests.first { $0.httpMethod == "PUT" })
        XCTAssertEqual(
            write.assistantJSON()["data"] as? [String: String], ["provider_notice_acknowledged_provider": "A"])
        MVStubURLProtocol.stubsByPath["/api/assistant"] = AssistantFixtures.ok(Self.state(provider: "B", pending: true))
        await store.loadState()
        XCTAssertTrue(store.showsProviderNotice)
    }

    private static let stateWithKey =
        #"{"available":true,"provider":"Example AI","provider_notice_pending":false,"web_lookup":false,"allowance":{"limited":false,"used_fraction":0,"exhausted":false,"resets_at":"2027-01-01T00:00:00Z","used_eur":null},"own_key":{"configured":true,"hint":"wxyz","used_eur":1.5},"waiting_chats":0,"max_attachment_bytes":1000,"attachment_content_types":[]}"#

    /// A stored key reaches the server as `{"key": …}` and the state is read again, so the allowance
    /// and the key's status follow what the server now says.
    func testSavingTheOwnKeySendsItOnceAndReadsTheStateAgain() async throws {
        let store = await loadedStore(setupUnavailable: "null")
        XCTAssertFalse(store.state?.ownKey.configured ?? true)
        MVStubURLProtocol.stubsByPath["/api/me/assistant-key"] = AssistantFixtures.ok(
            #"{"configured":true,"hint":"wxyz","used_eur":null}"#)
        MVStubURLProtocol.stubsByPath["/api/assistant"] = AssistantFixtures.ok(Self.stateWithKey)
        let saved = await store.saveOwnKey("sk-ant-wxyz")
        XCTAssertTrue(saved)
        XCTAssertEqual(store.state?.ownKey.hint, "wxyz")
        let put = try XCTUnwrap(MVStubURLProtocol.capturedRequests.first { $0.httpMethod == "PUT" })
        XCTAssertEqual(put.url?.path, "/api/me/assistant-key")
        XCTAssertEqual(put.assistantJSON()["key"] as? String, "sk-ant-wxyz")
    }

    /// A key Anthropic refuses is not stored: the state stays as it was and the person is told.
    func testARefusedOwnKeyChangesNothingAndSaysSo() async {
        let store = await loadedStore(setupUnavailable: "null")
        MVStubURLProtocol.stubsByPath["/api/me/assistant-key"] = AssistantFixtures.status(
            422, detail: "key_refused")
        let saved = await store.saveOwnKey("sk-ant-bad")
        XCTAssertFalse(saved)
        XCTAssertFalse(store.state?.ownKey.configured ?? true)
        XCTAssertEqual(store.ownKeyError, "Anthropic refused this key. Nothing was stored.")
    }

    /// A server whose assistant runs on a provider without personal keys refuses the key; the
    /// person is told why rather than shown a generic failure.
    func testAnOwnKeyTheServerDoesNotUseIsRefusedWithItsReason() async {
        let store = await loadedStore(setupUnavailable: "null")
        MVStubURLProtocol.stubsByPath["/api/me/assistant-key"] = AssistantFixtures.status(
            409, detail: "own_key_not_used")
        let saved = await store.saveOwnKey("sk-whatever")
        XCTAssertFalse(saved)
        XCTAssertEqual(
            store.ownKeyError, "This server's assistant does not use a key of your own, so none was stored.")
    }

    func testRemovingTheOwnKeyDeletesItAndReadsTheStateAgain() async throws {
        let store = await loadedStore(setupUnavailable: "null")
        MVStubURLProtocol.stubsByPath["/api/assistant"] = AssistantFixtures.ok(Self.stateWithKey)
        await store.loadState()
        XCTAssertTrue(store.state?.ownKey.configured ?? false)
        MVStubURLProtocol.stubsByPath["/api/me/assistant-key"] = AssistantFixtures.ok(
            #"{"configured":false,"hint":null,"used_eur":null}"#)
        MVStubURLProtocol.stubsByPath["/api/assistant"] = AssistantFixtures.ok(
            #"{"available":true,"provider":"Example AI","provider_notice_pending":false,"web_lookup":false,"allowance":{"limited":true,"used_fraction":0.1,"exhausted":false,"resets_at":"2027-01-01T00:00:00Z","used_eur":0.2},"own_key":{"configured":false,"hint":null,"used_eur":null},"waiting_chats":0,"max_attachment_bytes":1000,"attachment_content_types":[]}"#
        )
        let removed = await store.removeOwnKey()
        XCTAssertTrue(removed)
        XCTAssertEqual(MVStubURLProtocol.capturedRequests.filter { $0.httpMethod == "DELETE" }.count, 1)
        XCTAssertEqual(store.state?.allowance.limited, true)
        XCTAssertFalse(store.state?.ownKey.configured ?? true)
    }

    func testAnUnreadableOwnKeyExplainsWhyTheAssistantCannotAnswer() async {
        let store = await loadedStore(setupUnavailable: "null")
        MVStubURLProtocol.stubsByPath["/api/assistant"] = AssistantFixtures.ok(
            #"{"available":false,"unavailable_reason":"own_key_unreadable","provider":null,"provider_notice_pending":false,"web_lookup":false,"allowance":{"limited":false,"used_fraction":0,"exhausted":false,"resets_at":"2027-01-01T00:00:00Z","used_eur":null},"own_key":{"configured":true,"hint":null,"used_eur":null},"waiting_chats":0,"max_attachment_bytes":1000,"attachment_content_types":[]}"#
        )
        await store.loadState()
        XCTAssertTrue(store.unavailableText?.contains("own Anthropic key can no longer be read") ?? false)
    }

    func testWithoutSetupUnavailableAccountsAreAddedThroughTheAssistant() async {
        let store = await loadedStore(setupUnavailable: "null")
        XCTAssertTrue(store.canSetUpAccounts)
        XCTAssertNil(store.setupUnavailableText)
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

    /// The title the server gives a chat after its first exchange replaces the row's.
    func testATitleTheServerSetsLaterReachesTheRow() async throws {
        let list = store()
        let a = UUID()
        MVStubURLProtocol.stub = AssistantFixtures.ok(
            #"{"chats":[\#(AssistantFixtures.chatSummary(id: a, title: "New chat"))],"next_cursor":null}"#)
        await list.load()
        list.apply([.assistantChat(try summary(a, updatedAt: "2026-12-11T10:01:00Z", title: "Dinner on Friday"))])
        XCTAssertEqual(list.visibleChats.map(\.title), ["Dinner on Friday"])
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

@MainActor
final class AssistantNotesStoreTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "assistant-notes-tests-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        MVStubURLProtocol.reset()
    }

    private func store() -> AssistantNotesStore {
        let factory = try! MVRequestFactory(
            baseURL: "https://stub.example.com", deviceName: "Test iPhone", authProvider: { .none })
        return AssistantNotesStore(
            apiClient: MVApiClient(requestFactory: factory, urlSession: MVStubURLProtocol.makeSession()),
            owner: "user-a", defaults: defaults)
    }

    private func serve(_ body: String, assistant: String? = nil, at time: String) {
        func json(_ text: String) -> String { text.replacingOccurrences(of: "\n", with: #"\n"#) }
        let own = assistant.map { #","assistant_body":"\#(json($0))""# } ?? ""
        MVStubURLProtocol.stubsByPath["/api/assistant/notes"] = AssistantFixtures.ok(
            #"{"body":"\#(json(body))"\#(own),"updated_at":"\#(time)"}"#)
    }

    /// Typing is kept on the device until it is saved, then the stored notes are what shows.
    func testTypingSurvivesARelaunchUntilSaved() async throws {
        serve("The work calendar is read-only.", at: "2026-12-11T10:00:00Z")
        let notes = store()
        await notes.load()
        notes.setText("The work calendar is read-only.\nMy landlord is Mr Weber.", for: .person)
        XCTAssertTrue(notes.canSave)

        let relaunched = store()
        await relaunched.load()
        XCTAssertEqual(relaunched.text(.person), "The work calendar is read-only.\nMy landlord is Mr Weber.")

        serve("The work calendar is read-only.\nMy landlord is Mr Weber.", at: "2026-12-11T11:00:00Z")
        await relaunched.save()
        let put = try XCTUnwrap(MVStubURLProtocol.capturedRequests.last)
        XCTAssertEqual(put.httpMethod, "PUT")
        XCTAssertEqual(
            put.assistantJSON()["body"] as? String, "The work calendar is read-only.\nMy landlord is Mr Weber.")
        XCTAssertFalse(put.assistantJSON().keys.contains("assistant_body"), "the assistant's part is left alone")
        XCTAssertTrue(relaunched.drafts.isEmpty)
        XCTAssertFalse(relaunched.isDirty)
        XCTAssertTrue(store().drafts.isEmpty, "a saved draft is gone from the device")
    }

    /// The assistant writing to the notes while the person types keeps the typing and says so;
    /// discarding shows the assistant's version.
    func testTheAssistantWritingMeanwhileIsSaidAndTheTypingKept() async {
        serve("Old", assistant: "Likes short answers", at: "2026-12-11T10:00:00Z")
        let notes = store()
        await notes.load()
        notes.setText("Likes short answers in English", for: .assistant)
        XCTAssertFalse(notes.changedMeanwhile(.assistant))

        serve("Old", assistant: "Likes short answers\nDentist on Thursdays", at: "2026-12-11T10:05:00Z")
        await notes.load()
        XCTAssertTrue(notes.changedMeanwhile(.assistant))
        XCTAssertFalse(notes.changedMeanwhile(.person), "the person's own part did not change")
        XCTAssertEqual(notes.text(.assistant), "Likes short answers in English")

        notes.discard()
        XCTAssertEqual(notes.text(.assistant), "Likes short answers\nDentist on Thursdays")
        XCTAssertFalse(notes.changedMeanwhile(.assistant))
        XCTAssertFalse(notes.isDirty)
    }

    /// The two parts are two texts: the person's own and what the assistant wrote down; editing
    /// the assistant's sends only it.
    func testTheAssistantsOwnNotesAreTheirOwnPartAndSaveWithTheirOwnKey() async throws {
        serve("Write to me in English.", assistant: "Prefers the work calendar", at: "2026-12-11T10:00:00Z")
        let notes = store()
        await notes.load()
        XCTAssertEqual(notes.text(.person), "Write to me in English.")
        XCTAssertEqual(notes.text(.assistant), "Prefers the work calendar")
        notes.setText("", for: .assistant)
        XCTAssertTrue(notes.canSave)
        serve("Write to me in English.", assistant: "", at: "2026-12-11T10:01:00Z")
        await notes.save()
        let body = try XCTUnwrap(MVStubURLProtocol.capturedRequests.last).assistantJSON()
        XCTAssertFalse(body.keys.contains("body"), "the person's part was not edited, so it is not sent")
        XCTAssertEqual(body["assistant_body"] as? String, "")
        XCTAssertFalse(notes.isDirty)
    }

    func testNotesTooLongForTheServerCannotBeSaved() async {
        serve("", at: "2026-12-11T10:00:00Z")
        let notes = store()
        await notes.load()
        XCTAssertEqual(notes.text(.assistant), "", "a server without the assistant's part reads as empty")
        notes.setText(String(repeating: "a", count: AssistantNotesUpdate.maxLength + 1), for: .person)
        XCTAssertTrue(notes.isTooLong(.person))
        XCTAssertFalse(notes.canSave)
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

    func testTheNotesEventSaysTheNotesChanged() {
        XCTAssertEqual(map("assistant.notes", #"{"updated_at":"2026-12-11T10:00:00Z"}"#), .assistantNotes)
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
