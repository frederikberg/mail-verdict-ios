import XCTest

@testable import MailVerdictKit

/// The server of one composer: every request is recorded and answered by the current `answer`.
private final class Server: @unchecked Sendable {
    typealias Answer = @Sendable (OutboxCreateRequest) throws -> MVOutboxCreateResult

    private let lock = NSLock()
    private var _requests: [OutboxCreateRequest] = []
    private var _answer: Answer = { _ in throw MVError.transport("lost") }

    var requests: [OutboxCreateRequest] { lock.withLock { _requests } }
    var keys: [UUID?] { requests.map(\.idempotencyKey) }
    func answer(_ answer: @escaping Answer) { lock.withLock { _answer = answer } }

    func take(_ request: OutboxCreateRequest) throws -> MVOutboxCreateResult {
        let answer = lock.withLock {
            _requests.append(request)
            return _answer
        }
        return try answer(request)
    }
}

private func row(_ request: OutboxCreateRequest, status: String = "sent", repeated: String? = nil)
    -> MVOutboxCreateResult
{
    .sent(
        OutboxResponse(
            id: UUID(), accountId: request.accountId, kind: request.kind.rawValue, status: status, fromAddr: nil,
            cc: nil, bcc: nil, subject: nil, error: nil, createdAt: Date(), updatedAt: Date(), repeated: repeated))
}

private func staged(_ request: OutboxCreateRequest, cancelledAt: Date? = nil, repeated: String?)
    -> MVOutboxCreateResult
{
    .pending(
        PendingSendResponse(
            id: UUID(), accountId: request.accountId, sendAfter: Date(), createdAt: Date(), fromAddr: nil, cc: nil,
            bcc: nil, subject: nil, bodyHtml: nil, inReplyTo: nil, references: nil, replacesMessageId: nil,
            cancelledAt: cancelledAt, repeated: repeated))
}

/// An answer that never arrived, and what the server says when the request is made again.
@MainActor
final class RepeatedSendTests: XCTestCase {

    private let accountId = ComposeReplyIdentityTests.accountId
    private var directory: URL!
    private var recovery: ComposeRecoveryStore!
    private let server = Server()

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        recovery = ComposeRecoveryStore(directory: directory)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func dependencies(message: MessageDetail? = nil) -> ComposerDependencies {
        let accountId = accountId
        let server = server
        return ComposerDependencies(
            listAccounts: { [ComposeFixtureFactory.account(id: accountId, imapUser: "me@example.com")] },
            listIdentities: { [] },
            getMessage: { _ in
                guard let message else { throw MVError.transport("no message") }
                return message
            },
            getQuote: { _, _ in MessageQuoteResponse(html: "<p>quoted</p>") },
            getAttachment: { _, _ in (Data(), nil, nil) },
            createOutbox: { request, _ in try server.take(request) },
            recovery: recovery)
    }

    private func composer(_ intent: ComposeIntent) async -> ComposerStore {
        let store = ComposerStore(intent: intent, dependencies: dependencies())
        await store.load()
        return store
    }

    /// Written, sent, the answer lost, changed.
    private func changedAfterALostAnswer(_ intent: ComposeIntent = ComposeIntent(kind: .new(accountId: nil))) async
        -> ComposerStore
    {
        let store = await composer(intent)
        store.addRecipient("ada@example.com", to: .to)
        store.subject = "At nine"
        server.answer { _ in throw MVError.transport("lost") }
        _ = await store.submit(.send)
        store.subject = "At ten"
        return store
    }

    private let wentOut =
        "An earlier version of this message was sent, without your latest changes. Your text is kept."

    func testAnEarlierVersionThatWentOutIsNoSuccessAndASecondOneIsAskedAbout() async throws {
        let intent = ComposeIntent(kind: .new(accountId: nil))
        let store = await changedAfterALostAnswer(intent)
        server.answer { row($0, repeated: "different") }

        let outcome = await store.submit(.send)

        XCTAssertEqual(outcome, .failed(wentOut))
        let kept = try XCTUnwrap(recovery.read(id: intent.id))
        XCTAssertEqual(kept.subject, "At ten")
        XCTAssertNotEqual(kept.sendIdempotencyKey, server.keys.last!, "the next send is a request of its own")
        XCTAssertNil(kept.unsentSource, "no notice of the server's stands for it")

        // Closed and opened again, the question is still there, and nothing goes out without it.
        let again = await composer(ComposeIntent(id: intent.id, kind: .unsent))
        let before = server.requests.count
        let asked = await again.submit(.send)
        XCTAssertEqual(asked, .confirmSecondMessage)
        XCTAssertEqual(server.requests.count, before)
        server.answer { row($0) }
        let sent = await again.submit(.send, sendAgain: true)
        XCTAssertEqual(sent, .sent)
        XCTAssertNotEqual(server.keys[before - 1], server.keys[before])
    }

    func testAVersionStillOnItsWayIsSaidSo() async {
        let store = await changedAfterALostAnswer()
        server.answer { staged($0, repeated: "different") }

        let outcome = await store.submit(.send)

        XCTAssertEqual(
            outcome,
            .failed(
                "An earlier version of this message is on its way, without your latest changes. Your text is kept."))
    }

    func testTheSameMailAnsweredAgainIsSent() async {
        let store = await changedAfterALostAnswer()
        server.answer { row($0, repeated: "same") }

        let outcome = await store.submit(.send)

        XCTAssertEqual(outcome, .sent)
        XCTAssertTrue(recovery.all().isEmpty)
    }

    func testAMailTakenBackElsewhereIsKeptAndSentAsANewOneWithoutAQuestion() async {
        let takenBack = "Not sent: this message was taken back before it went out. Your text is kept."
        let answers: [Server.Answer] = [
            { staged($0, cancelledAt: Date(), repeated: "different") },
            // The same, once the server has emptied the row.
            { _ in throw MVError.detail("This message was taken back and its content is gone.", statusCode: 409) },
        ]
        for answer in answers {
            let store = await changedAfterALostAnswer()
            server.answer(answer)

            let outcome = await store.submit(.send)
            XCTAssertEqual(outcome, .failed(takenBack))

            server.answer { row($0) }
            let sent = await store.submit(.send)
            XCTAssertEqual(sent, .sent)
            XCTAssertNotEqual(server.keys[server.keys.count - 2], server.keys.last!)
        }
    }

    func testAnEarlierDraftIsNoSuccess() async {
        let store = await composer(ComposeIntent(kind: .new(accountId: nil)))
        store.subject = "At ten"
        server.answer { row($0, status: "queued", repeated: "different") }

        let outcome = await store.submit(.draft)

        XCTAssertEqual(
            outcome,
            .failed(
                "An earlier version was saved as a draft, without your latest changes. Your text is kept. "
                    + "Save it once more."))
        server.answer { row($0, status: "queued") }
        let saved = await store.submit(.draft)
        XCTAssertEqual(saved, .draftSaved)
        XCTAssertNotEqual(server.keys[0], server.keys[1])
    }

    /// A save the server gave up must not renew the key of a send still unanswered.
    func testARefusedDraftLeavesTheUnansweredSendItsKey() async {
        let store = await changedAfterALostAnswer()
        server.answer { row($0, status: "dead") }
        _ = await store.submit(.draft)
        server.answer { row($0, repeated: "different") }

        _ = await store.submit(.send)

        XCTAssertEqual(server.keys.first!, server.keys.last!)
    }

    /// The earlier version went out and took the draft with it.
    func testADraftThatIsGoneIsNotInTheWay() async {
        let draft = ComposeReplyIdentityTests.message()
        let id = draft.id
        let store = ComposerStore(
            intent: ComposeIntent(kind: .draft(messageId: id)), dependencies: dependencies(message: draft))
        await store.load()
        store.addRecipient("ada@example.com", to: .to)
        server.answer {
            if $0.replacesMessageId != nil { throw MVError.detail("Message not found", statusCode: 404) }
            return row($0)
        }

        let outcome = await store.submit(.send)

        XCTAssertEqual(outcome, .sent)
        XCTAssertEqual(server.requests.map(\.replacesMessageId), [id, nil])
    }

    /// Undo of the second message gives back a mail that still knows the first one went out.
    func testUndoingTheSecondMessageKeepsTheQuestion() async {
        let store = await changedAfterALostAnswer()
        server.answer { row($0, repeated: "different") }
        _ = await store.submit(.send)
        let pendingId = UUID()
        let held = PendingSendResponse(
            id: pendingId, accountId: accountId, sendAfter: Date(), createdAt: Date(), fromAddr: nil,
            to: ["ada@example.com"], cc: nil, bcc: nil, subject: "At ten", bodyHtml: nil, inReplyTo: nil,
            references: nil, replacesMessageId: nil)
        server.answer { _ in .pending(held) }
        _ = await store.submit(.send, sendAgain: true)

        let again = ComposerStore(
            intent: ComposeIntent(kind: .undoRestore(pendingSendId: pendingId)), dependencies: dependencies(),
            undoRestoration: UndoSendRestoration(row: held, attachments: [], inlineImages: [], missing: []))
        await again.load()

        let asked = await again.submit(.send)
        XCTAssertEqual(asked, .confirmSecondMessage)
    }
}
