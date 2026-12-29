import Foundation
import XCTest

@testable import MailVerdictKit

/// Whatever ends a composer, what was typed in it is still on the phone, under a name the person knows.
@MainActor
final class UnsentMailTests: XCTestCase {

    /// The server's side of one test: reachable or not, and what it was sent.
    private actor Server {
        var online = true
        private(set) var requests: [OutboxCreateRequest] = []
        private(set) var attemptedKeys: [UUID?] = []
        func go(online: Bool) { self.online = online }
        func check() throws { if !online { throw URLError(.notConnectedToInternet) } }
        func take(_ request: OutboxCreateRequest) throws {
            attemptedKeys.append(request.idempotencyKey)
            try check()
            requests.append(request)
        }
    }

    private nonisolated(unsafe) var directory: URL!
    private let server = Server()
    private let accountId = ComposeReplyIdentityTests.accountId
    private let alias = ComposeReplyIdentityTests.identity("alias@example.com")

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("unsent-\(UUID())")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private var recovery: ComposeRecoveryStore { ComposeRecoveryStore(directory: directory) }

    private func composer(
        _ intent: ComposeIntent, message: MessageDetail? = nil, book: ComposeAddressBook? = nil
    ) -> ComposerStore {
        let server = server
        let account = ComposeFixtureFactory.account(id: accountId, imapUser: "me@example.com")
        let alias = alias
        let response = OutboxResponse(
            id: UUID(), accountId: accountId, kind: "send", status: "queued", fromAddr: nil, cc: nil, bcc: nil,
            subject: nil, error: nil, createdAt: Date(), updatedAt: Date())
        return ComposerStore(
            intent: intent,
            dependencies: ComposerDependencies(
                listAccounts: {
                    try await server.check()
                    return [account]
                },
                listIdentities: {
                    try await server.check()
                    return [alias]
                },
                getMessage: { _ in
                    guard let message else { throw URLError(.notConnectedToInternet) }
                    return message
                },
                getQuote: { _, _ in
                    try await server.check()
                    return MessageQuoteResponse(html: "<p>quoted</p>")
                }, getAttachment: { _, _ in (Data(), nil, nil) },
                createOutbox: { request, _ in
                    try await server.take(request)
                    return .sent(response)
                }, savedAddresses: { book }, recovery: recovery))
    }

    private func type(_ text: String, in store: ComposerStore) {
        store.editorDidChange(ComposeDocument(blocks: [ComposeBlock(.paragraph, [.text(text)])]))
    }

    /// A long new mail, cut off by the app being ended.
    private func leaveALongMail() async -> UUID {
        let cutOff = composer(ComposeIntent(kind: .new(accountId: nil)))
        await cutOff.load()
        cutOff.addRecipient("jonas@example.com", name: "Jonas", to: .to)
        type("An hour of writing", in: cutOff)
        cutOff.saveRecoverySnapshot()
        return cutOff.intent.id
    }

    func testOpeningAndClosingAnotherComposerLeavesTheUnsentMailAlone() async {
        let id = await leaveALongMail()
        let message = ComposeReplyIdentityTests.message(to: ["alias@example.com"])
        for kind in [ComposeIntent.Kind.new(accountId: nil), .forward(messageId: message.id)] {
            let other = composer(ComposeIntent(kind: kind), message: message)
            await other.load()
            XCTAssertFalse(other.isDirty)
            other.saveRecoverySnapshot()
            type("something else", in: other)
            other.saveRecoverySnapshot()
            other.discard()
        }
        XCTAssertEqual(recovery.all().map(\.id), [id])
        XCTAssertEqual(recovery.read(id: id)?.document.blocks.first?.plainText, "An hour of writing")
    }

    /// The reply is named, opened from anywhere, and needs no answer from the server to be shown.
    func testAnInterruptedReplyIsOfferedByNameAndOpensWithoutAConnection() async throws {
        let message = ComposeReplyIdentityTests.message(to: ["alias@example.com"])
        let reply = composer(ComposeIntent(kind: .reply(messageId: message.id)), message: message)
        await reply.load()
        type("Twenty minutes in", in: reply)
        reply.saveRecoverySnapshot()
        await server.go(online: false)

        let list = UnsentMailStore(recovery: recovery)
        let news = try XCTUnwrap(list.takeNews())
        XCTAssertTrue(news.message.hasPrefix("Not sent: Reply to "), news.message)
        XCTAssertNil(list.takeNews(), "the same mail was announced twice")
        let mail = try XCTUnwrap(list.mails.first, "being told about it took it off the list")

        let reopened = composer(list.intent(for: mail))
        await reopened.load()
        XCTAssertEqual(reopened.phase, .editing)
        XCTAssertEqual(reopened.document.blocks.first?.plainText, "Twenty minutes in")
        XCTAssertEqual(reopened.quote?.html, "<p>quoted</p>")
        XCTAssertTrue(reopened.isDirty)

        await server.go(online: true)
        let outcome = await reopened.submit(.send)
        XCTAssertEqual(outcome, .sent)
        let sent = await server.requests
        XCTAssertEqual(sent.first?.inReplyTo, message.messageId)
        XCTAssertEqual(sent.first?.identityId, alias.id)
        list.refresh()
        XCTAssertEqual(list.mails, [])
    }

    /// A second reply to the same mail: the first is offered, typing beside the offer overwrites
    /// nothing, and taking the offer up keeps what was typed.
    func testTypingBesideAnOfferedReplyLosesNeither() async {
        let message = ComposeReplyIdentityTests.message(to: ["alias@example.com"])
        let first = composer(ComposeIntent(kind: .reply(messageId: message.id)), message: message)
        await first.load()
        type("the first", in: first)
        first.saveRecoverySnapshot()

        let second = composer(ComposeIntent(kind: .reply(messageId: message.id)), message: message)
        await second.load()
        XCTAssertEqual(second.recoverable?.id, first.intent.id)
        type("the second", in: second)
        second.saveRecoverySnapshot()
        second.restoreRecovered()

        XCTAssertEqual(second.document.blocks.first?.plainText, "the first")
        XCTAssertEqual(Set(recovery.all().map(\.preview)), ["the first", "the second"])
    }

    func testAMailCanBeWrittenAndPutAwayWithoutAConnection() async throws {
        await server.go(online: false)
        let store = composer(
            ComposeIntent(kind: .new(accountId: nil)),
            book: ComposeAddressBook(
                accounts: [ComposeFixtureFactory.account(id: accountId, imapUser: "me@example.com")], identities: []))
        await store.load()
        XCTAssertEqual(store.phase, .editing)
        store.updateRecipientText("jonas@exam", for: .to)
        XCTAssertTrue(store.isDirty, "a half-typed address was worth nothing")
        store.updateRecipientText("jonas@example.com", for: .to)
        let failed = await store.submit(.send)
        guard case .failed = failed else { return XCTFail("\(failed)") }
        XCTAssertTrue(store.keepOnPhone())

        let list = UnsentMailStore(recovery: recovery)
        XCTAssertNil(list.takeNews(), "a mail put away on purpose was announced as lost")
        XCTAssertEqual(list.mails.map(\.title), ["Message to jonas@example.com"])

        await server.go(online: true)
        let reopened = composer(list.intent(for: try XCTUnwrap(list.mails.first)))
        await reopened.load()
        let outcome = await reopened.submit(.send)
        XCTAssertEqual(outcome, .sent)
        let sent = await server.requests
        XCTAssertEqual(sent.first?.identityId, alias.id, "sent from the address assumed while offline")
        XCTAssertEqual(sent.first?.idempotencyKey, store.recoveryContent.sendIdempotencyKey)
    }

    func testAReplyWrittenOfflineGetsItsQuoteWhenItIsSent() async {
        await server.go(online: false)
        let message = ComposeReplyIdentityTests.message(to: ["alias@example.com"])
        let store = composer(ComposeIntent(kind: .reply(messageId: message.id)), message: message)
        await store.load()
        XCTAssertEqual(store.phase, .editing)
        XCTAssertNotNil(store.owedQuote)
        type("Sure", in: store)
        await server.go(online: true)
        _ = await store.submit(.send)
        let html = await server.requests.first?.bodyHtml ?? ""
        XCTAssertTrue(html.contains("quoted"), html)
    }

    /// Emptied again by the person's own hand, there is nothing to offer back.
    func testAMailEmptiedAgainIsNotKept() async {
        let store = composer(ComposeIntent(kind: .new(accountId: nil)))
        await store.load()
        type("oops", in: store)
        store.saveRecoverySnapshot()
        XCTAssertEqual(recovery.all().count, 1)
        store.editorDidChange(.empty)
        store.saveRecoverySnapshot()
        XCTAssertEqual(recovery.all(), [])
    }

    /// The server answers a repeated key with the draft it made first, so a text changed after a save
    /// that seemed to fail needs a key of its own.
    func testADraftChangedAfterAFailedSaveIsSavedAsItIsNow() async {
        let store = composer(ComposeIntent(kind: .new(accountId: nil)))
        await store.load()
        type("one", in: store)
        await server.go(online: false)
        _ = await store.submit(.draft)
        _ = await store.submit(.draft)
        type("one and more", in: store)
        _ = await store.submit(.draft)
        let keys = await server.attemptedKeys
        XCTAssertEqual(keys.count, 3)
        XCTAssertEqual(keys[0], keys[1])
        XCTAssertNotEqual(keys[1], keys[2])
    }
}
