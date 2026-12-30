import XCTest

@testable import MailVerdictKit

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// A route table of canned responses keyed by method and path, recording every request — the
/// reader session calls several endpoints per page, which a single canned response cannot serve.
final class ReaderRouteStub: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var routes: [String: (status: Int, body: Data)] = [:]
    nonisolated(unsafe) private static var _recorded: [String] = []
    /// The last request body sent to each recorded key, decoded lazily by a test — most requests
    /// here are asserted by path alone, so this stays a raw payload rather than a typed one.
    nonisolated(unsafe) private static var _recordedBodies: [String: Data] = [:]
    /// The query string of the last request to each recorded key.
    nonisolated(unsafe) private static var _recordedQueries: [String: String] = [:]

    static func reset() {
        lock.lock()
        defer { lock.unlock() }
        routes = [:]
        _recorded = []
        _recordedBodies = [:]
        _recordedQueries = [:]
    }

    static func recordedQuery(_ method: String, _ path: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return _recordedQueries["\(method) \(path)"]
    }

    static func recordedBody(_ method: String, _ path: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return _recordedBodies["\(method) \(path)"]
    }

    static func route(_ method: String, _ path: String, status: Int = 200, body: Data) {
        lock.lock()
        defer { lock.unlock() }
        routes["\(method) \(path)"] = (status, body)
    }

    static func route<T: Encodable>(_ method: String, _ path: String, json value: T) {
        route(method, path, body: (try? JSONEncoder.mvDefault.encode(value)) ?? Data())
    }

    static var recorded: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _recorded
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReaderRouteStub.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let key = "\(request.httpMethod ?? "GET") \(request.url?.path ?? "")"
        Self.lock.lock()
        Self._recorded.append(key)
        if let body = request.httpBody { Self._recordedBodies[key] = body }
        Self._recordedQueries[key] = request.url?.query ?? ""
        let match = Self.routes[key] ?? (404, Data(#"{"detail":"no route"}"#.utf8))
        Self.lock.unlock()
        let response = HTTPURLResponse(
            url: request.url!, statusCode: match.status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: match.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
final class ReaderSessionTests: XCTestCase {
    private let a = UUID()
    private let b = UUID()
    private let c = UUID()

    override func setUp() async throws {
        ReaderRouteStub.reset()
    }

    private func message(_ id: UUID, seen: Bool, isGlacier: Bool = false) -> MessageDetail {
        ReaderFixtures.message(
            id: id, from: "Alice <alice@example.org>", to: [], subject: "s", html: "<p>x</p>", text: nil, minutesAgo: 1,
            isSeen: seen, isGlacier: isGlacier)
    }

    private func makeClient() throws -> MVApiClient {
        MVApiClient(
            requestFactory: try MVRequestFactory(
                baseURL: "https://mail.example", deviceName: "Test iPhone", authProvider: { .none }),
            urlSession: ReaderRouteStub.makeSession())
    }

    private func makeSession(
        rows: [UUID], opening: UUID, seen: Bool = false, tracker: MVExplicitUnreadTracker = MVExplicitUnreadTracker(),
        threadCache: MVThreadCache? = nil, referenceCache: MVReferenceCache? = nil, toasts: MVToastStore? = nil,
        offlineCache: MVOfflineCache? = nil, savedCopyRetryDelays: [TimeInterval] = [60]
    ) throws -> (ReaderSession, ReaderTestSource) {
        for id in rows {
            ReaderRouteStub.route(
                "GET", "/api/messages/\(id)/thread", json: ThreadResponse(messages: [message(id, seen: seen)]))
        }
        ReaderRouteStub.route("GET", "/api/accounts/\(ReaderFixtures.accountId)/folders", json: [FolderResponse]())
        ReaderRouteStub.route("GET", "/api/contacts/photo-index", json: ContactPhotoIndexResponse(byEmail: [:]))
        ReaderRouteStub.route("GET", "/api/alerts", json: [AlertResponse]())

        let source = ReaderTestSource(rowIds: rows)
        let registry = ReaderSourceRegistry()
        let context = ReaderContext(source: .spamReview, messageId: opening)
        registry.register(source, for: context.source)
        let client = try makeClient()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "reader-session-\(UUID())"))
        let session = ReaderSession(
            context: context, api: client, ledger: makeTestLedger(transport: client, toasts: toasts),
            placeResolver: MVMessagePlaceResolver(apiClient: client), theme: .light,
            registry: registry, tracker: tracker,
            schemeStore: MVMessageSchemeStore(defaults: defaults),
            cacheDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
            threadCache: threadCache, referenceCache: referenceCache, offlineCache: offlineCache,
            savedCopyRetryDelays: savedCopyRetryDelays)
        return (session, source)
    }

    /// Waits for the condition the next assertion checks, never a fixed delay.
    private func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<250 {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return condition()
    }

    private func actionPath(_ id: UUID) -> String { "POST /api/messages/\(id)/action" }

    /// Reads `id` online through a session of its own, so the offline cache holds it.
    private func saveOffline(_ id: UUID, in cache: MVOfflineCache) async throws -> Bool {
        let (online, _) = try makeSession(rows: [id], opening: id, offlineCache: cache)
        _ = online.document(for: id)
        for _ in 0..<250 {
            if await cache.conversation(for: id) != nil { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return false
    }

    /// A conversation read once opens again with the server unreachable, from the saved copy. The
    /// copy may say unread when the message has been read since, so nothing is marked read on its
    /// strength; once the server is back the page is read again, and that answer is acted on.
    func testAConversationOpensOfflineFromItsSavedCopyAndIsMarkedReadOnlyOnceBackOnline() async throws {
        let (cache, _) = makeOfflineCache()
        let wasSaved = try await saveOffline(a, in: cache)
        XCTAssertTrue(wasSaved, "the conversation was never saved, so the rest proves nothing")
        let (session, _) = try makeSession(rows: [a], opening: a, offlineCache: cache)
        ReaderRouteStub.route("GET", "/api/messages/\(a)/thread", status: 503, body: Data())
        ReaderRouteStub.route(
            "POST", "/api/messages/\(a)/action",
            json: MessageActionResponse(success: true, action: "mark_read", messageId: a, message: nil))

        session.didSettle(on: a)

        let drawn = await waitUntil { session.conversation(for: self.a) != nil }
        XCTAssertTrue(drawn, "the saved copy was never drawn")
        XCTAssertEqual(session.offlineNotice(reachability: .offline)?.text.hasPrefix("Offline · Saved"), true)
        // An absence: given the time a mark-read would take to go out, none went.
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(ReaderRouteStub.recorded.contains(actionPath(a)), "marked read on the strength of the copy")
        XCTAssertFalse(ReaderRouteStub.recorded.contains("GET /api/alerts"))

        ReaderRouteStub.route(
            "GET", "/api/messages/\(a)/thread", json: ThreadResponse(messages: [message(a, seen: false)]))
        session.setConnected(true)

        let marked = await waitUntil { ReaderRouteStub.recorded.contains(self.actionPath(self.a)) }
        XCTAssertTrue(marked, "back online, the message was never marked read")
        XCTAssertNil(session.offlineNotice(reachability: .online))
    }

    /// A saved copy of a message deleted on the server since must not stay on screen once the
    /// server can say so: its revalidation answering 404 is the same "no longer exists" as a load.
    func testASavedCopyWhoseMessageWasDeletedLeavesOnReconnect() async throws {
        let (cache, _) = makeOfflineCache()
        let wasSaved = try await saveOffline(a, in: cache)
        XCTAssertTrue(wasSaved, "the conversation was never saved, so the rest proves nothing")
        let (session, _) = try makeSession(rows: [a], opening: a, offlineCache: cache)
        ReaderRouteStub.route("GET", "/api/messages/\(a)/thread", status: 503, body: Data())
        session.didSettle(on: a)
        let drawn = await waitUntil { session.conversation(for: self.a) != nil }
        XCTAssertTrue(drawn, "the saved copy was never drawn, so the rest proves nothing")

        ReaderRouteStub.route("GET", "/api/messages/\(a)/thread", status: 404, body: Data())
        session.setConnected(true)

        let gone = await waitUntil { session.pages[self.a] == .failed("That message no longer exists") }
        XCTAssertTrue(gone, "the copy stayed: \(String(describing: session.pages[a]))")
        XCTAssertNil(session.offlineNotice(reachability: .online))
    }

    /// A read that failed while the live stream stayed up falls back to the saved copy, and no
    /// reconnect follows to replace it. It is read again on a short schedule instead, and once the
    /// server answers the page is live and its held read rules run.
    func testASavedCopyDrawnWhileConnectedIsReadAgainOnItsOwn() async throws {
        let (cache, _) = makeOfflineCache()
        let wasSaved = try await saveOffline(a, in: cache)
        XCTAssertTrue(wasSaved, "the conversation was never saved, so the rest proves nothing")
        let (session, _) = try makeSession(
            rows: [a], opening: a, offlineCache: cache, savedCopyRetryDelays: [0.1, 0.1, 0.1])
        ReaderRouteStub.route("GET", "/api/messages/\(a)/thread", status: 503, body: Data())
        ReaderRouteStub.route(
            "POST", "/api/messages/\(a)/action",
            json: MessageActionResponse(success: true, action: "mark_read", messageId: a, message: nil))
        session.setConnected(true)
        session.didSettle(on: a)
        let drawn = await waitUntil { session.offlineNotice(reachability: .online) != nil }
        XCTAssertTrue(drawn, "the saved copy was never drawn, so the rest proves nothing")

        ReaderRouteStub.route(
            "GET", "/api/messages/\(a)/thread", json: ThreadResponse(messages: [message(a, seen: false)]))

        let marked = await waitUntil { ReaderRouteStub.recorded.contains(self.actionPath(self.a)) }
        XCTAssertTrue(marked, "the page was never read again, or its read rules never ran")
        XCTAssertNil(session.offlineNotice(reachability: .online))
    }

    /// A network loss too short to drop the live stream never arrives as a reconnect; the path
    /// coming back reads a saved copy again by itself.
    func testTheNetworkReturningReadsASavedCopyAgain() async throws {
        let (cache, _) = makeOfflineCache()
        let wasSaved = try await saveOffline(a, in: cache)
        XCTAssertTrue(wasSaved, "the conversation was never saved, so the rest proves nothing")
        let (session, _) = try makeSession(rows: [a], opening: a, offlineCache: cache)
        ReaderRouteStub.route("GET", "/api/messages/\(a)/thread", status: 503, body: Data())
        session.didSettle(on: a)
        let drawn = await waitUntil { session.offlineNotice(reachability: .online) != nil }
        XCTAssertTrue(drawn, "the saved copy was never drawn, so the rest proves nothing")

        ReaderRouteStub.route(
            "GET", "/api/messages/\(a)/thread", json: ThreadResponse(messages: [message(a, seen: true)]))
        session.networkPathRestored()

        let live = await waitUntil { session.offlineNotice(reachability: .online) == nil }
        XCTAssertTrue(live, "the saved copy was never read again")
    }

    /// Opened offline with nothing saved, the page says so — and loads by itself once the live
    /// connection is back.
    func testAPageWithNothingSavedSaysSoAndLoadsOnReconnect() async throws {
        let (cache, _) = makeOfflineCache()
        let (session, _) = try makeSession(rows: [a], opening: a, offlineCache: cache)
        ReaderRouteStub.route("GET", "/api/messages/\(a)/thread", status: 503, body: Data())

        _ = session.document(for: a)

        let failed = await waitUntil { session.pages[self.a] == .failed(ReaderSession.notSavedOfflineMessage) }
        XCTAssertTrue(failed, "the page never said it was not saved: \(String(describing: session.pages[a]))")

        ReaderRouteStub.route(
            "GET", "/api/messages/\(a)/thread", json: ThreadResponse(messages: [message(a, seen: true)]))
        session.setConnected(true)

        let loaded = await waitUntil { session.conversation(for: self.a) != nil }
        XCTAssertTrue(loaded, "back online, the page never loaded")
    }

    /// After a cold launch offline the folders cannot be read; the roles kept on disk still make a
    /// message in Trash offer Delete Forever.
    func testASavedCopyKnowsItsFolderRole() async throws {
        let (cache, _) = makeOfflineCache()
        let wasSaved = try await saveOffline(a, in: cache)
        XCTAssertTrue(wasSaved, "the conversation was never saved, so this proves nothing")
        await cache.saveFolderRoles(from: [
            roleFolder(ReaderFixtures.inboxId, "trash", account: ReaderFixtures.accountId)
        ])
        let (session, _) = try makeSession(rows: [a], opening: a, offlineCache: cache)
        ReaderRouteStub.route("GET", "/api/messages/\(a)/thread", status: 503, body: Data())

        session.didSettle(on: a)

        let drawn = await waitUntil { session.conversation(for: self.a) != nil }
        XCTAssertTrue(drawn, "the saved copy was never drawn")
        XCTAssertTrue(session.isCurrentInTrash)
    }

    /// A server that answered with an error is not offline: the page says so, rather than showing
    /// a copy of mail it may have removed since.
    func testAServerErrorIsNotAnsweredWithTheSavedCopy() async throws {
        let (cache, _) = makeOfflineCache()
        let wasSaved = try await saveOffline(a, in: cache)
        XCTAssertTrue(wasSaved, "the conversation was never saved, so this proves nothing")
        let (session, _) = try makeSession(rows: [a], opening: a, offlineCache: cache)
        ReaderRouteStub.route("GET", "/api/messages/\(a)/thread", status: 500, body: Data())

        _ = session.document(for: a)

        let failed = await waitUntil {
            if case .failed = session.pages[self.a] { return true }
            return false
        }
        XCTAssertTrue(failed, "the page never settled on the server's error")
        XCTAssertNil(session.conversation(for: a))
    }

    func testSettlingMarksOnlyTheSettledMessageRead() async throws {
        ReaderRouteStub.route(
            "POST", "/api/messages/\(a)/action",
            json: MessageActionResponse(success: true, action: "mark_read", messageId: a, message: nil))
        let (session, _) = try makeSession(rows: [a, b], opening: a)
        session.didSettle(on: a)

        let marked = await waitUntil { ReaderRouteStub.recorded.contains(self.actionPath(self.a)) }
        XCTAssertTrue(marked, "the settled message was never marked read")
        let neighbourLoaded = await waitUntil { session.conversation(for: self.b) != nil }
        XCTAssertTrue(neighbourLoaded, "the neighbour was never prefetched, so this proves nothing about it")
        XCTAssertFalse(ReaderRouteStub.recorded.contains(actionPath(b)))
    }

    /// With the conversation and its reference data already cached, the page's first document is
    /// the conversation itself — not a loading placeholder followed by a second load — and the
    /// copy is still checked against the server behind it.
    func testACachedConversationIsTheFirstDocumentAndIsRevalidated() async throws {
        let threadCache = MVThreadCache(fetch: { _ in ThreadResponse(messages: []) })
        threadCache.store(ThreadResponse(messages: [message(a, seen: true)]), for: a)
        ReaderRouteStub.route("GET", "/api/accounts/\(ReaderFixtures.accountId)/folders", json: [FolderResponse]())
        ReaderRouteStub.route("GET", "/api/contacts/photo-index", json: ContactPhotoIndexResponse(byEmail: [:]))
        let referenceCache = MVReferenceCache(backend: try makeClient())
        _ = await referenceCache.fetchFolders(accountId: ReaderFixtures.accountId)
        _ = await referenceCache.fetchPhotoIndex(accountId: ReaderFixtures.accountId)
        let (session, _) = try makeSession(
            rows: [a], opening: a, seen: true, threadCache: threadCache, referenceCache: referenceCache)
        let threadPath = "GET /api/messages/\(a)/thread"
        XCTAssertFalse(ReaderRouteStub.recorded.contains(threadPath))

        let first = session.document(for: a)

        XCTAssertTrue(first.revealsOpened, "the first document was a placeholder, not the cached conversation")
        XCTAssertNotNil(session.conversation(for: a))
        let revalidated = await waitUntil { ReaderRouteStub.recorded.contains(threadPath) }
        XCTAssertTrue(revalidated, "the cached copy was never checked against the server")
    }

    /// A cached copy can say read when the message is unread again — marked unread on another
    /// device, say. Opening it must still mark it read, from the server's answer, not skip it on
    /// the strength of the copy.
    func testACachedCopySayingReadStillMarksAnUnreadMessageRead() async throws {
        ReaderRouteStub.route(
            "POST", "/api/messages/\(a)/action",
            json: MessageActionResponse(success: true, action: "mark_read", messageId: a, message: nil))
        let threadCache = MVThreadCache(fetch: { _ in ThreadResponse(messages: []) })
        threadCache.store(ThreadResponse(messages: [message(a, seen: true)]), for: a)
        ReaderRouteStub.route("GET", "/api/accounts/\(ReaderFixtures.accountId)/folders", json: [FolderResponse]())
        ReaderRouteStub.route("GET", "/api/contacts/photo-index", json: ContactPhotoIndexResponse(byEmail: [:]))
        let referenceCache = MVReferenceCache(backend: try makeClient())
        _ = await referenceCache.fetchFolders(accountId: ReaderFixtures.accountId)
        _ = await referenceCache.fetchPhotoIndex(accountId: ReaderFixtures.accountId)
        let (session, _) = try makeSession(
            rows: [a], opening: a, seen: false, threadCache: threadCache, referenceCache: referenceCache)

        session.didSettle(on: a)

        XCTAssertNotNil(session.conversation(for: a), "the cached copy was not drawn, so this proves nothing")
        let marked = await waitUntil { ReaderRouteStub.recorded.contains(self.actionPath(self.a)) }
        XCTAssertTrue(marked, "the stale cached read state kept the message from being marked read")
    }

    func testAnExplicitlyUnreadMessageIsNotMarkedReadAgain() async throws {
        let tracker = MVExplicitUnreadTracker()
        await tracker.markExplicit(a)
        let (session, _) = try makeSession(rows: [a], opening: a, tracker: tracker)
        session.didSettle(on: a)

        let rulesRan = await waitUntil { ReaderRouteStub.recorded.contains("GET /api/alerts") }
        XCTAssertTrue(rulesRan, "the settle rules never ran")
        XCTAssertFalse(ReaderRouteStub.recorded.contains(actionPath(a)))
    }

    /// The row opens on its own (newest) message; switching to an older message of the same
    /// thread makes it the primary — what Reply targets, and what gets marked read — while the
    /// row itself (`a`) stays exactly where the pager left it.
    func testOpeningAnOlderMessageOfTheThreadBecomesPrimaryAndIsMarkedRead() async throws {
        let older = message(b, seen: false)
        let newer = message(a, seen: true)
        ReaderRouteStub.route(
            "POST", "/api/messages/\(b)/action",
            json: MessageActionResponse(success: true, action: "mark_read", messageId: b, message: nil))
        let (session, _) = try makeSession(rows: [a], opening: a, seen: true)
        ReaderRouteStub.route("GET", "/api/messages/\(a)/thread", json: ThreadResponse(messages: [older, newer]))
        session.didSettle(on: a)
        let loaded = await waitUntil { session.conversation(for: self.a) != nil }
        XCTAssertTrue(loaded)
        XCTAssertEqual(session.currentPrimary?.id, a, "the row did not open on its own newest message")

        session.openMessage(b)

        XCTAssertEqual(session.currentRowId, a, "switching the open message moved the pager off its row")
        XCTAssertEqual(session.currentPrimary?.id, b)
        XCTAssertEqual(session.composeIntent(for: .reply)?.kind, .reply(messageId: b))
        let marked = await waitUntil { ReaderRouteStub.recorded.contains(self.actionPath(self.b)) }
        XCTAssertTrue(marked, "opening an unread older message never marked it read")
    }

    /// Archiving, deleting or junking the open message when it is not the row's own must leave
    /// the row (and the rest of the pager) exactly where it was — only the message itself leaves
    /// its folder, the same as the web, where the conversation's row survives.
    func testArchivingANonRowMessageKeepsTheRowInThePager() async throws {
        let older = message(b, seen: false)
        let newer = message(a, seen: true)
        ReaderRouteStub.route(
            "POST", "/api/messages/\(b)/action",
            json: MessageActionResponse(success: true, action: "archive", messageId: b, message: nil))
        let (session, _) = try makeSession(rows: [a], opening: a, seen: true)
        ReaderRouteStub.route("GET", "/api/messages/\(a)/thread", json: ThreadResponse(messages: [older, newer]))
        session.didSettle(on: a)
        let loaded = await waitUntil { session.conversation(for: self.a) != nil }
        XCTAssertTrue(loaded)
        session.openMessage(b)
        XCTAssertEqual(session.currentPrimary?.id, b)

        XCTAssertEqual(session.remove(with: .archive), .stay)

        XCTAssertEqual(session.currentRowId, a, "archiving the open message moved the pager off its row")
        XCTAssertFalse(session.paging.removedIds.contains(a), "the row itself was removed from the pager")
        let archived = await waitUntil { ReaderRouteStub.recorded.contains(self.actionPath(self.b)) }
        XCTAssertTrue(archived, "the open message was never archived")
        XCTAssertFalse(
            ReaderRouteStub.recorded.contains(actionPath(a)), "the row's own message was archived instead")
    }

    /// A grouped row's page: `older` and `newer` in the inbox, the newer one opened.
    private func openConversation(
        olderSeen: Bool = false, toasts: MVToastStore? = nil
    ) async throws -> (ReaderSession, ReaderTestSource) {
        for id in [a, b] {
            ReaderRouteStub.route(
                "POST", "/api/messages/\(id)/action",
                json: MessageActionResponse(success: true, action: "ok", messageId: id, message: nil))
        }
        let (session, source) = try makeSession(rows: [a, c], opening: a, toasts: toasts)
        source.groupedFolderIds = [ReaderFixtures.inboxId]
        ReaderRouteStub.route(
            "GET", "/api/messages/\(a)/thread",
            json: ThreadResponse(messages: [message(b, seen: olderSeen), message(a, seen: false)]))
        session.didSettle(on: a)
        let read = await waitUntil {
            session.conversation(for: self.a)?.primary?.isSeen == true
                && ReaderRouteStub.recorded.contains(self.actionPath(self.a))
        }
        XCTAssertTrue(read, "the opened mail was never marked read")
        return (session, source)
    }

    /// The other unread mail of a conversation stands unfolded, and is read only once it was on the
    /// screen; one marked unread by hand stays unread however often it is scrolled past.
    func testAnotherUnreadMailIsUnfoldedAndReadOnlyOnceItWasOnTheScreen() async throws {
        let (session, _) = try await openConversation()
        let page = session.document(for: a).html
        XCTAssertTrue(page.contains(#"id="\#(ConversationDocumentBuilder.messageElementId(b))" open>"#))
        let alertsAsked = await waitUntil { ReaderRouteStub.recorded.contains("GET /api/alerts") }
        XCTAssertTrue(alertsAsked)
        XCTAssertFalse(ReaderRouteStub.recorded.contains(actionPath(b)), "nobody has seen it yet")
        XCTAssertEqual(session.conversation(for: a)?.messages.first?.isSeen, false)

        var marks: [ReaderPageUpdate] = []
        session.onPageUpdate = { _, update in marks.append(update) }
        session.messagesOnScreen([b], for: a)
        let read = await waitUntil { ReaderRouteStub.recorded.filter { $0 == self.actionPath(self.b) }.count == 1 }
        XCTAssertTrue(read, "seen, and never marked read")
        XCTAssertTrue(
            marks.contains(.setUnread(elementId: ConversationDocumentBuilder.messageElementId(b), false)))

        // The open mail, marked unread by hand while it stands there, stays unread.
        let before = ReaderRouteStub.recorded.filter { $0 == actionPath(a) }.count
        await session.setRead(false)
        let unread = await waitUntil {
            ReaderRouteStub.recorded.filter { $0 == self.actionPath(self.a) }.count == before + 1
        }
        XCTAssertTrue(unread)
        session.messagesOnScreen([a, b], for: a)
        session.messagesOnScreen([b], for: a)
        await Task.yield()
        XCTAssertEqual(session.currentPrimary?.isSeen, false)
        XCTAssertEqual(ReaderRouteStub.recorded.filter { $0 == actionPath(b) }.count, 1)
    }

    /// A neighbour drawn ahead reports what it shows too; that counts once the pager rests on it.
    func testWhatANeighbourShowsIsReadOnlyOnceThePagerRestsOnIt() async throws {
        let (session, _) = try await openConversation()
        ReaderRouteStub.route(
            "POST", "/api/messages/\(c)/action",
            json: MessageActionResponse(success: true, action: "ok", messageId: c, message: nil))
        let loaded = await waitUntil { session.conversation(for: self.c) != nil }
        XCTAssertTrue(loaded)
        session.messagesOnScreen([c], for: c)
        await Task.yield()
        XCTAssertEqual(session.conversation(for: c)?.primary?.isSeen, false)
        session.paging.move(.older)
        session.didSettle(on: c)
        let read = await waitUntil { ReaderRouteStub.recorded.contains(self.actionPath(self.c)) }
        XCTAssertTrue(read)
    }

    /// The bar's Archive takes the open mail and says so; the entry for the conversation takes all of it
    /// in one request, and says that.
    func testArchivingOneMailOfAConversationAndAllOfItSayWhichItWas() async throws {
        let toasts = MVToastStore()
        let (one, _) = try await openConversation(toasts: toasts)
        XCTAssertEqual(one.openMailLine, "Open: Alice · 2 mails")
        XCTAssertEqual(one.optionsContext()?.mailsInConversation, 2)
        XCTAssertEqual(one.remove(with: .archive), .advance(to: c, direction: .older))
        XCTAssertEqual(toasts.current?.message, "This mail moved to Archive")

        let path = "/api/accounts/\(ReaderFixtures.accountId)/messages/bulk-action"
        ReaderRouteStub.route(
            "POST", path, json: BulkActionResponse(success: true, action: "archive", affectedCount: 2))
        let (all, _) = try await openConversation(toasts: toasts)
        XCTAssertEqual(all.removeConversation(with: .archive), .advance(to: c, direction: .older))
        XCTAssertEqual(toasts.current?.message, "Conversation moved to Archive")
        XCTAssertEqual(toasts.current?.actionTitle, "Undo")
        let sent = await waitUntil { ReaderRouteStub.recorded.contains("POST \(path)") }
        XCTAssertTrue(sent)
        let body = try XCTUnwrap(ReaderRouteStub.recordedBody("POST", path))
        let request = try JSONDecoder.mvDefault.decode(BulkActionRequest.self, from: body)
        XCTAssertEqual(request.ids, [a])
        XCTAssertTrue(request.expandThreads)
        XCTAssertGreaterThan(
            try XCTUnwrap(request.expandThreadsThrough), ReaderFixtures.reference,
            "the newest mail shown must be among those taken")
    }

    /// Where the list holds every mail on its own, as search results do, the conversation's other mails
    /// go with it: the page moves past them, not into one of them.
    func testArchivingAConversationFromSingleMailRowsMovesPastItsOtherMails() async throws {
        let (session, source) = try makeSession(rows: [a, b, c], opening: a, toasts: MVToastStore())
        source.groupedFolderIds = [ReaderFixtures.inboxId]
        ReaderRouteStub.route(
            "GET", "/api/messages/\(a)/thread",
            json: ThreadResponse(messages: [message(b, seen: true), message(a, seen: true)]))
        ReaderRouteStub.route(
            "POST", "/api/accounts/\(ReaderFixtures.accountId)/messages/bulk-action",
            json: BulkActionResponse(success: true, action: "archive", affectedCount: 2))
        session.didSettle(on: a)
        let loaded = await waitUntil { session.conversation(for: self.a)?.mailCount == 2 }
        XCTAssertTrue(loaded)

        XCTAssertEqual(session.removeConversation(with: .archive), .advance(to: c, direction: .older))
    }

    /// A refresh must carry the currently open message forward rather than snapping back to the
    /// row's own — a new reply arriving over SSE, or a cached copy revalidated behind the first
    /// document, both go through the same `refresh(_:)`.
    func testRefreshingAfterOpeningAnOlderMessageKeepsItOpenWhenTheThreadGrows() async throws {
        let older = message(b, seen: true)
        let newer = message(a, seen: true)
        let (session, _) = try makeSession(rows: [a], opening: a, seen: true)
        ReaderRouteStub.route("GET", "/api/messages/\(a)/thread", json: ThreadResponse(messages: [older, newer]))
        session.didSettle(on: a)
        let loaded = await waitUntil { session.conversation(for: self.a) != nil }
        XCTAssertTrue(loaded)
        session.openMessage(b)
        XCTAssertEqual(session.currentPrimary?.id, b)

        let reply = message(c, seen: true)
        ReaderRouteStub.route(
            "GET", "/api/messages/\(a)/thread", json: ThreadResponse(messages: [older, newer, reply]))
        var refreshed = false
        session.refresh(a) { refreshed = true }
        let done = await waitUntil { refreshed }
        XCTAssertTrue(done)

        XCTAssertEqual(session.currentPrimary?.id, b, "a live refresh snapped the open message back to the row's own")
        XCTAssertEqual(session.conversation(for: a)?.messageIds.count, 3)
    }

    /// `applyReadRules` dismisses a settled row's own unseen alerts; opening a different message
    /// of the same thread must do the same for that message.
    func testOpeningAnOlderMessageDismissesItsOwnUnseenAlerts() async throws {
        let older = message(b, seen: true)
        let newer = message(a, seen: true)
        let (session, _) = try makeSession(rows: [a], opening: a, seen: true)
        ReaderRouteStub.route("GET", "/api/messages/\(a)/thread", json: ThreadResponse(messages: [older, newer]))
        session.didSettle(on: a)
        let loaded = await waitUntil { session.conversation(for: self.a) != nil }
        XCTAssertTrue(loaded)
        let rulesRan = await waitUntil { ReaderRouteStub.recorded.contains("GET /api/alerts") }
        XCTAssertTrue(rulesRan, "the settle rules never ran")

        let alertId = UUID()
        let alert = AlertResponse(
            id: alertId, kind: "new_mail", title: nil, body: nil, url: nil, accountId: nil, messageId: b,
            folderId: nil, deliveredAt: nil, dismissedAt: nil, createdAt: Date())
        ReaderRouteStub.route("GET", "/api/alerts", json: [alert])
        ReaderRouteStub.route("POST", "/api/alerts/\(alertId)/dismiss", body: Data())

        session.openMessage(b)

        let dismissed = await waitUntil { ReaderRouteStub.recorded.contains("POST /api/alerts/\(alertId)/dismiss") }
        XCTAssertTrue(dismissed, "opening an older message never dismissed its own unseen alert")
    }

    func testArchivingAdvancesAtOnceAndAFailedRequestPutsTheMessageBack() async throws {
        ReaderRouteStub.route(
            "POST", "/api/messages/\(b)/action", status: 409, body: Data(#"{"detail":"Message is locked"}"#.utf8))
        // Already read, so the only request this page makes to the failing route is the archive.
        let toasts = MVToastStore()
        let (session, _) = try makeSession(rows: [a, b, c], opening: b, seen: true, toasts: toasts)
        session.didSettle(on: b)
        let loaded = await waitUntil { session.conversation(for: self.b) != nil }
        XCTAssertTrue(loaded)

        XCTAssertEqual(session.remove(with: .archive), .advance(to: c, direction: .older))
        XCTAssertTrue(session.paging.removedIds.contains(b))

        let restored = await waitUntil { !session.paging.removedIds.contains(self.b) }
        XCTAssertTrue(restored, "a failed archive left the message out of the pager")
        XCTAssertEqual(toasts.current?.message, "Could not archive: Message is locked")
    }

    /// `isCurrentInGlacier` reads the model's own `isGlacier` field directly, and `remove(with:
    /// .expunge)` sends `confirm: true` -- required server-side for a permanent delete of a
    /// message already in the glacier, the only copy that exists.
    func testExpungeOfAGlacieredMessageIsFlaggedAndSendsConfirmTrue() async throws {
        ReaderRouteStub.route(
            "POST", "/api/messages/\(a)/action",
            json: MessageActionResponse(success: true, action: "expunge", messageId: a, message: nil))
        let (session, _) = try makeSession(rows: [a], opening: a, seen: true)
        ReaderRouteStub.route(
            "GET", "/api/messages/\(a)/thread",
            json: ThreadResponse(messages: [message(a, seen: true, isGlacier: true)]))
        session.didSettle(on: a)
        let loaded = await waitUntil { session.conversation(for: self.a) != nil }
        XCTAssertTrue(loaded)
        XCTAssertTrue(session.isCurrentInGlacier)

        _ = session.remove(with: .expunge)

        let sent = await waitUntil { ReaderRouteStub.recorded.contains(self.actionPath(self.a)) }
        XCTAssertTrue(sent)
        let body = try XCTUnwrap(ReaderRouteStub.recordedBody("POST", "/api/messages/\(a)/action"))
        let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(decoded["confirm"] as? Bool, true)
    }

    /// An ordinary (non-glaciered) permanent delete also sends `confirm: true` -- it costs
    /// nothing to send (the server ignores it outside the glacier) and it means a message this
    /// action reaches without `isCurrentInGlacier` having been read correctly is still deleted
    /// rather than silently refused. `remove(with:)` never has to ask whether the message is
    /// glaciered at all.
    func testExpungeOfAnOrdinaryMessageAlsoSendsConfirmTrue() async throws {
        ReaderRouteStub.route(
            "POST", "/api/messages/\(a)/action",
            json: MessageActionResponse(success: true, action: "expunge", messageId: a, message: nil))
        let (session, _) = try makeSession(rows: [a], opening: a, seen: true)
        session.didSettle(on: a)
        let loaded = await waitUntil { session.conversation(for: self.a) != nil }
        XCTAssertTrue(loaded)
        XCTAssertFalse(session.isCurrentInGlacier)

        _ = session.remove(with: .expunge)

        let sent = await waitUntil { ReaderRouteStub.recorded.contains(self.actionPath(self.a)) }
        XCTAssertTrue(sent)
        let body = try XCTUnwrap(ReaderRouteStub.recordedBody("POST", "/api/messages/\(a)/action"))
        let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(decoded["confirm"] as? Bool, true)
    }

    /// Only `.expunge` ever confirms -- an ordinary destructive-but-reversible action (archive,
    /// say) never carries it.
    func testArchiveNeverSendsConfirm() async throws {
        ReaderRouteStub.route(
            "POST", "/api/messages/\(a)/action",
            json: MessageActionResponse(success: true, action: "archive", messageId: a, message: nil))
        let (session, _) = try makeSession(rows: [a], opening: a, seen: true)
        session.didSettle(on: a)
        let loaded = await waitUntil { session.conversation(for: self.a) != nil }
        XCTAssertTrue(loaded)

        _ = session.remove(with: .archive)

        let sent = await waitUntil { ReaderRouteStub.recorded.contains(self.actionPath(self.a)) }
        XCTAssertTrue(sent)
        let body = try XCTUnwrap(ReaderRouteStub.recordedBody("POST", "/api/messages/\(a)/action"))
        let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(decoded["confirm"] as? Bool, false)
    }

    /// `optionsContext()` is the one function that turns the reader's own current message into
    /// what `MessageActionSet` decides from — `MVMailListStoreTests
    /// .testActionContextCarriesIsGlacierFromARealRow` is the list's equivalent. Proves the
    /// context the reader's Options menu actually receives carries the message's real
    /// `isGlacier` rather than silently defaulting to `false`, the bug this test would have
    /// caught before it was found by hand.
    func testOptionsContextCarriesIsGlacierFromARealMessage() async throws {
        let (session, _) = try makeSession(rows: [a], opening: a, seen: true)
        ReaderRouteStub.route(
            "GET", "/api/messages/\(a)/thread",
            json: ThreadResponse(messages: [message(a, seen: true, isGlacier: true)]))
        session.didSettle(on: a)
        let loaded = await waitUntil { session.conversation(for: self.a) != nil }
        XCTAssertTrue(loaded)

        let context = try XCTUnwrap(session.optionsContext())
        XCTAssertTrue(context.isInGlacier)
    }
}
