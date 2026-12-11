import Foundation
import XCTest

@testable import MailVerdictKit

private actor Recorder {
    private(set) var requests: [OutboxCreateRequest] = []
    func record(_ request: OutboxCreateRequest) { requests.append(request) }
    private(set) var identities: [IdentityCreate] = []
    func recordIdentity(_ identity: IdentityCreate) { identities.append(identity) }
}

@MainActor
final class ComposerStoreTests: XCTestCase {

    private let accountId = ComposeReplyIdentityTests.accountId
    nonisolated static let createdIdentityId = UUID()

    private func outboxResponse() -> OutboxResponse {
        OutboxResponse(
            id: UUID(), accountId: accountId, kind: "send", status: "queued", fromAddr: nil, cc: nil, bcc: nil,
            subject: nil, error: nil, createdAt: Date(), updatedAt: Date())
    }

    private func dependencies(
        recorder: Recorder, message: MessageDetail? = nil, identities: [IdentityResponse] = [],
        failSubmit: Bool = false, recovery: ComposeRecoveryStore? = nil, quoteHTML: String = "<p>quoted</p>",
        quoteKeepingImages: (@Sendable (UUID, Bool) -> String)? = nil
    ) -> ComposerDependencies {
        let accountId = accountId
        let response = outboxResponse()
        return ComposerDependencies(
            listAccounts: { [ComposeFixtureFactory.account(id: accountId, imapUser: "me@example.com")] },
            listIdentities: { identities },
            getMessage: { _ in
                guard let message else { throw MVError.transport("no message") }
                return message
            },
            getQuote: { id, keep in MessageQuoteResponse(html: quoteKeepingImages?(id, keep) ?? quoteHTML) },
            getAttachment: { _, _ in (Data("png".utf8), "image/png", nil) },
            createOutbox: { request, _ in
                await recorder.record(request)
                try await Task.sleep(for: .milliseconds(20))
                if failSubmit { throw MVError.transport("offline") }
                return .sent(response)
            },
            createIdentity: { create in
                await recorder.recordIdentity(create)
                return IdentityResponse(
                    id: ComposerStoreTests.createdIdentityId, accountId: create.accountId, address: create.address,
                    displayName: nil, isDefault: false, createdAt: Date())
            },
            recovery: recovery)
    }

    /// Two taps landing before the first request returns must send one message, not two.
    func testSecondSubmitWhileFirstIsInFlightIsIgnored() async {
        let recorder = Recorder()
        let store = ComposerStore(
            intent: ComposeIntent(kind: .new(accountId: nil)), dependencies: dependencies(recorder: recorder))
        await store.load()
        store.addRecipient("bob@example.com", to: .to)

        async let first = store.submit(.send)
        async let second = store.submit(.send)
        let outcomes = await [first, second]

        let requestCount = await recorder.requests.count
        XCTAssertEqual(requestCount, 1)
        XCTAssertTrue(outcomes.contains(.sent))
        XCTAssertTrue(outcomes.contains(.ignored))
        let afterCompletion = await store.submit(.send)
        XCTAssertEqual(afterCompletion, .ignored, "a completed composer has nothing left to send")
    }

    func testSendWithoutRecipientIsRefusedWithAHint() async {
        let recorder = Recorder()
        let store = ComposerStore(
            intent: ComposeIntent(kind: .new(accountId: nil)), dependencies: dependencies(recorder: recorder))
        await store.load()
        store.updateRecipientText("not an address", for: .to)

        let withInvalidText = await store.submit(.send)
        XCTAssertEqual(withInvalidText, .blocked)
        XCTAssertEqual(store.recipientNotes[.to], "Not a valid email address: not an address")
        let requestCount = await recorder.requests.count
        XCTAssertEqual(requestCount, 0)

        store.updateRecipientText("", for: .to)
        let withNoRecipient = await store.submit(.send)
        XCTAssertEqual(withNoRecipient, .blocked)
        XCTAssertEqual(store.sendHint, "Add at least one recipient")
    }

    /// A failed send leaves the composer open and sendable again, with the same idempotency key —
    /// a retry the server already received must not become a second message.
    func testFailedSendCanBeRetriedWithTheSameIdempotencyKey() async {
        let recorder = Recorder()
        let store = ComposerStore(
            intent: ComposeIntent(kind: .new(accountId: nil)),
            dependencies: dependencies(recorder: recorder, failSubmit: true))
        await store.load()
        store.addRecipient("bob@example.com", to: .to)

        let failed = await store.submit(.send)
        XCTAssertEqual(failed, .failed("Not sent: \(MVError.transport("offline").userMessage)"))
        XCTAssertEqual(store.phase, .editing)
        _ = await store.submit(.send)
        let keys = await recorder.requests.map(\.idempotencyKey)
        XCTAssertEqual(keys.count, 2)
        XCTAssertEqual(keys[0], keys[1])
    }

    /// A reply sends as the identity the original reached, from that account only, and counts as
    /// clean until someone edits it.
    func testReplyLoadsQuoteRecipientsAndMatchingIdentity() async {
        let alias = ComposeReplyIdentityTests.identity("alias@example.com")
        let other = ComposeReplyIdentityTests.identity("main@example.com", isDefault: true)
        let message = ComposeReplyIdentityTests.message(to: ["alias@example.com"])
        let store = ComposerStore(
            intent: ComposeIntent(kind: .reply(messageId: message.id)),
            dependencies: dependencies(recorder: Recorder(), message: message, identities: [other, alias]))
        await store.load()

        XCTAssertEqual(store.phase, .editing)
        XCTAssertEqual(store.recipients(.to), ["ann@example.com"])
        XCTAssertEqual(store.subject, "Re: Plans")
        XCTAssertEqual(store.quote?.html, "<p>quoted</p>")
        XCTAssertEqual(store.selectedFrom?.identityId, alias.id)
        XCTAssertEqual(store.inReplyTo, "<m2@example.com>")
        XCTAssertFalse(store.isDirty)
        store.editorDidChange(ComposeDocument(blocks: [ComposeBlock(.paragraph, [.text("Sure")])]))
        XCTAssertTrue(store.isDirty)
    }

    func testRecoverySnapshotIsOfferedToTheSameComposerAndClearedOnDiscard() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("compose-recovery-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let recovery = ComposeRecoveryStore(directory: directory)
        let deps = dependencies(recorder: Recorder(), recovery: recovery)

        let first = ComposerStore(intent: ComposeIntent(kind: .new(accountId: nil)), dependencies: deps)
        await first.load()
        first.addRecipient("bob@example.com", to: .to)
        first.addAttachments([ComposeAttachment(filename: "a.txt", contentType: "text/plain", data: Data("hi".utf8))])
        first.saveRecoverySnapshot()

        let second = ComposerStore(intent: ComposeIntent(kind: .new(accountId: nil)), dependencies: deps)
        await second.load()
        XCTAssertEqual(second.recoverable?.to, ["bob@example.com"])
        second.restoreRecovered()
        XCTAssertEqual(second.attachments.map(\.data), [Data("hi".utf8)])
        XCTAssertTrue(second.isDirty, "restored content exists nowhere else yet")
        second.discard()
        XCTAssertFalse(recovery.hasSnapshot(key: "new"))
    }

    /// The composer's own failure reaches the screen as its sentence, not a generic "the
    /// operation couldn't be completed".
    func testMissingUndoRestorationFailsWithAReadableMessage() async {
        let store = ComposerStore(
            intent: ComposeIntent(kind: .undoRestore(pendingSendId: UUID())),
            dependencies: dependencies(recorder: Recorder()))
        await store.load()
        XCTAssertEqual(store.phase, .loadFailed("The cancelled message could not be found."))
    }

    /// A reopened draft asks the quote for its own inline images and downloads the attachment each
    /// `cid:` reference names, so the image goes out again as an inline attachment.
    func testReopenedDraftCarriesItsInlineImagesBack() async {
        let attachmentId = UUID()
        var message = ComposeReplyIdentityTests.message()
        message = MessageDetail(
            id: message.id, accountId: message.accountId, folderId: message.folderId, threadId: message.threadId,
            subject: "Draft", fromAddr: "me@example.com", toAddrs: .array(["ann@example.com"]),
            receivedAt: message.receivedAt, isDraft: true, snippet: nil, messageId: nil, ccAddrs: nil, bccAddrs: nil,
            replyTo: nil, inReplyTo: nil, references: nil, bodyText: "hi", bodyHtml: nil, sizeBytes: nil,
            createdAt: Date(),
            attachments: [
                AttachmentSummary(
                    id: attachmentId, filename: "logo.png", contentType: "image/png", sizeBytes: 3, contentId: "logo1")
            ], verdict: nil)
        let recorder = Recorder()
        let store = ComposerStore(
            intent: ComposeIntent(kind: .draft(messageId: message.id)),
            dependencies: dependencies(
                recorder: recorder, message: message,
                quoteKeepingImages: { _, keep in keep ? "<p>hi <img src=\"cid:logo1\"></p>" : "<p>hi</p>" }))
        await store.load()

        XCTAssertEqual(store.inlineImages["logo1"]?.filename, "logo.png")
        XCTAssertEqual(store.document.referencedContentIds, ["logo1"])
        store.addRecipient("ann@example.com", to: .to)
        _ = await store.submit(.draft)
        let request = await recorder.requests.first
        XCTAssertEqual(request?.inlineAttachmentContentIds, ["logo1"])
    }

    /// With identities, the server sends a message naming none as the default identity, so the
    /// account's own address becomes an identity the moment it is picked to send from.
    func testSendingFromTheAccountsOwnAddressAddsItAsAnIdentityOnce() async {
        let recorder = Recorder()
        let store = ComposerStore(
            intent: ComposeIntent(kind: .new(accountId: nil)),
            dependencies: dependencies(
                recorder: recorder,
                identities: [ComposeReplyIdentityTests.identity("alias@example.com", isDefault: true)])
        )
        await store.load()
        let own = store.fromOptions.first { $0.createsIdentity }
        XCTAssertEqual(own?.address, "me@example.com")
        store.selectedFromKey = own?.key
        store.addRecipient("bob@example.com", to: .to)
        _ = await store.submit(.send)

        let created = await recorder.identities
        XCTAssertEqual(created.map(\.address), ["me@example.com"])
        let request = await recorder.requests.first
        XCTAssertEqual(request?.identityId, ComposerStoreTests.createdIdentityId)
    }

    /// Picking the account's own address and saving a draft adds nothing to the account's addresses,
    /// and the menu entry says what a send would add.
    func testSavingADraftFromTheAccountsOwnAddressAddsNoIdentity() async {
        let recorder = Recorder()
        let store = ComposerStore(
            intent: ComposeIntent(kind: .new(accountId: nil)),
            dependencies: dependencies(
                recorder: recorder,
                identities: [ComposeReplyIdentityTests.identity("alias@example.com", isDefault: true)])
        )
        await store.load()
        let own = store.fromOptions.first { $0.createsIdentity }
        XCTAssertEqual(own?.menuLabel, "me@example.com (adds it to your addresses)")
        XCTAssertEqual(store.fromOptions.first { !$0.createsIdentity }?.menuLabel, "alias@example.com")
        store.selectedFromKey = own?.key
        _ = await store.submit(.draft)

        let created = await recorder.identities
        XCTAssertTrue(created.isEmpty)
        let request = await recorder.requests.first
        XCTAssertNil(request?.identityId)
    }
}
