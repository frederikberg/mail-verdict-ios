import XCTest

@testable import MailVerdictKit

@MainActor
final class ReaderTestSource: ReaderConversationScopedSource {
    var rowIds: [UUID]
    var hasOlder: Bool
    var hasNewer = false
    var olderPages: [[UUID]]
    /// Set where the rows are whole conversations.
    var groupedFolderIds: [UUID]?

    init(rowIds: [UUID], olderPages: [[UUID]] = []) {
        self.rowIds = rowIds
        self.olderPages = olderPages
        self.hasOlder = !olderPages.isEmpty
    }

    func loadOlder() async {
        guard !olderPages.isEmpty else { return }
        rowIds += olderPages.removeFirst()
        hasOlder = !olderPages.isEmpty
    }

    func loadNewer() async {}
    func conversationFolderIds(for messageId: UUID) -> [UUID]? { groupedFolderIds }
}

/// The ids an intent has hidden, as a test sets them.
@MainActor
final class HiddenIds {
    var ids: Set<UUID>
    init(_ ids: Set<UUID>) { self.ids = ids }
}

final class ReaderNeighbourTests: XCTestCase {
    private let ids = (0..<5).map { _ in UUID() }

    /// The plain case, nothing removed and the current row still present: older is the next row
    /// down the list, newer the one above — every paging surface (swipe direction, chevrons,
    /// auto-advance) is specified against this order.
    func testPlainOrderWithNothingRemoved() {
        let found = ReaderNeighbourResolver.neighbours(of: ids[2], rows: ids, previousRows: ids, removed: [])
        XCTAssertEqual(found.older, ids[3])
        XCTAssertEqual(found.newer, ids[1])
    }

    func testRowsTheReaderRemovedAreSkipped() {
        let found = ReaderNeighbourResolver.neighbours(
            of: ids[2], rows: ids, previousRows: ids, removed: [ids[1], ids[3]])
        XCTAssertEqual(found.newer, ids[0])
        XCTAssertEqual(found.older, ids[4])
    }

    func testACurrentRowThatLeftTheListFindsItsNearestSurvivors() {
        let rows = [ids[0], ids[3], ids[4]]
        let found = ReaderNeighbourResolver.neighbours(of: ids[2], rows: rows, previousRows: ids, removed: [])
        XCTAssertEqual(found.newer, ids[0])
        XCTAssertEqual(found.older, ids[3])
    }
}

@MainActor
final class ReaderPagingStoreTests: XCTestCase {
    private let a = UUID()
    private let b = UUID()
    private let c = UUID()

    func testRemovingTheCurrentMessageAdvancesInTheDirectionLastPaged() async {
        let source = ReaderTestSource(rowIds: [a, b, c])
        let store = ReaderPagingStore(openedId: c, source: source)
        XCTAssertTrue(store.move(.newer))
        XCTAssertEqual(store.remove(b), .advance(to: a, direction: .newer))
        XCTAssertEqual(store.currentId, a)
    }

    func testFallsBackToTheOtherSideAtTheEndOfTheList() async {
        let source = ReaderTestSource(rowIds: [a, b, c])
        let store = ReaderPagingStore(openedId: c, source: source)
        XCTAssertEqual(store.remove(c), .advance(to: b, direction: .newer))
    }

    func testRemovingTheOnlyMessageCloses() async {
        let source = ReaderTestSource(rowIds: [a])
        let store = ReaderPagingStore(openedId: a, source: source)
        XCTAssertEqual(store.remove(a), .exhausted)
    }

    func testAHiddenMessageIsSkippedAndANeighbourAgainOnceShown() async {
        let source = ReaderTestSource(rowIds: [a, b, c])
        let hidden = HiddenIds([a])
        let store = ReaderPagingStore(openedId: b, source: source, hiddenIds: { hidden.ids })
        XCTAssertNil(store.newerId)
        hidden.ids = []
        store.refresh()
        XCTAssertEqual(store.newerId, a)
    }

    func testTheEndOfTheLoadedWindowWaitsForTheNextPage() async {
        let source = ReaderTestSource(rowIds: [a, b], olderPages: [[c]])
        let store = ReaderPagingStore(openedId: b, source: source)
        XCTAssertEqual(store.older, .loadingMore)
        await store.loadMoreIfNeeded()
        XCTAssertEqual(store.older, .message(c))
    }

    /// Archived on another device while it is being read: the mail stays, between the neighbours it had,
    /// however much the list changes meanwhile.
    func testTheListDroppingTheCurrentRowLeavesTheReaderWhereItIs() async {
        let source = ReaderTestSource(rowIds: [a, b, c])
        let store = ReaderPagingStore(openedId: b, source: source)
        source.rowIds = [a, c]
        XCTAssertTrue(store.refresh())
        XCTAssertEqual(store.currentId, b)
        source.rowIds = [UUID(), a, c]
        XCTAssertFalse(store.refresh(), "said once")
        XCTAssertEqual(store.newerId, a)
        XCTAssertEqual(store.olderId, c)
        XCTAssertTrue(store.move(.older))
        XCTAssertEqual(store.newerId, a, "paged back into a mail that is no longer in the list")
    }

    /// The list catching up with a removal the reader already closed on is not a second removal —
    /// reporting it would close the reader twice.
    func testTheListDroppingARowTheReaderRemovedItselfIsNotReportedAgain() async {
        let source = ReaderTestSource(rowIds: [a])
        let hidden = HiddenIds([])
        let store = ReaderPagingStore(openedId: a, source: source, hiddenIds: { hidden.ids })
        hidden.ids = [a]
        XCTAssertEqual(store.remove(a), .exhausted)
        source.rowIds = []
        XCTAssertFalse(store.refresh())
    }

    /// Archived from Inbox, then Archive opened: its list already reflects the archive, and the
    /// reader pages through the archived message there rather than skipping it.
    func testAListThatProjectsIntentsIsNotSkippedByAnotherListsRemovals() async {
        let transport = RecordingIntentTransport()
        let ledger = makeTestLedger(transport: transport)
        ledger.enqueue(
            MVIntentRequest(
                accountId: testAccount, action: .archive, messageIds: [testUUID(2)],
                originFolderIds: [testUUID(2): testUUID(700)]))
        await waitUntil { ledger.intents.first?.state == .done }
        let backend = FakeMailListBackend()
        backend.pageHandler = { _, _ in testPage(testRows(1...3)) }
        let archive = MVMailListStore(
            scope: .folder(accountId: testAccount, folderId: testFolder), backend: backend, ledger: ledger, toasts: nil,
            defaults: testDefaults(threaded: false), session: MVListSession())
        await archive.start()

        let store = ReaderPagingStore(openedId: testUUID(1), source: archive, hiddenIds: { ledger.hiddenMessageIds })

        XCTAssertEqual(store.olderId, testUUID(2))
    }

    func testWithoutASourceThereIsNothingToPageTo() async {
        let store = ReaderPagingStore(openedId: a, source: nil)
        XCTAssertNil(store.older)
        XCTAssertNil(store.newer)
        XCTAssertFalse(store.move(.older))
    }

    /// `ReaderTestSource` above hand-rolls its own `rowIds`, so it cannot catch a regression in
    /// how the real store orders its own — this feeds `MVMailListStore` itself in as the source,
    /// the same object `ReaderSourceRegistry` hands a live reader.
    func testPagesInTheOrderTheRealListStoreGives() async {
        let backend = FakeMailListBackend()
        backend.pageHandler = { _, _ in testPage(testRows(1...5)) }
        let listStore = MVMailListStore(
            scope: .folder(accountId: testAccount, folderId: testFolder), aroundMessageId: nil, backend: backend,
            ledger: makeTestLedger(transport: backend), toasts: nil, defaults: testDefaults(threaded: false),
            session: MVListSession()
        )
        await listStore.start()

        let store = ReaderPagingStore(openedId: testUUID(3), source: listStore)
        XCTAssertEqual(store.olderId, testUUID(4))
        XCTAssertEqual(store.newerId, testUUID(2))
    }
}

final class ZoomEdgeHandoffTests: XCTestCase {

    func testNothingIsPinnedAtRestZoom() {
        XCTAssertEqual(MVZoomEdgeHandoff.pinnedEdges(zoomScale: 1.005, offsetX: 0, minOffsetX: 0, maxOffsetX: 0), [])
    }

    func testPinnedEdgesFollowTheContentOffset() {
        XCTAssertEqual(
            MVZoomEdgeHandoff.pinnedEdges(zoomScale: 2, offsetX: 0, minOffsetX: 0, maxOffsetX: 390), [.leading])
        XCTAssertEqual(
            MVZoomEdgeHandoff.pinnedEdges(zoomScale: 2, offsetX: 390, minOffsetX: 0, maxOffsetX: 390), [.trailing])
        XCTAssertEqual(MVZoomEdgeHandoff.pinnedEdges(zoomScale: 2, offsetX: 200, minOffsetX: 0, maxOffsetX: 390), [])
    }

    func testASmallSidewaysMovementWhileZoomedNeverPages() {
        XCTAssertNil(MVZoomEdgeHandoff.handoff(pinned: [.leading], translationX: 20, translationY: 0))
    }

    func testADragThatBeganAwayFromTheEdgeNeverPages() {
        XCTAssertNil(MVZoomEdgeHandoff.handoff(pinned: [], translationX: 400, translationY: 0))
    }

    func testADragTowardsTheUnpinnedEdgeNeverPages() {
        XCTAssertNil(MVZoomEdgeHandoff.handoff(pinned: [.leading], translationX: -200, translationY: 0))
    }

    func testAMostlyVerticalDragStaysThePagesOwn() {
        XCTAssertNil(MVZoomEdgeHandoff.handoff(pinned: [.leading], translationX: 60, translationY: 60))
    }

    func testADeliberateOvershootFollowsTheFingerAndCanCommit() throws {
        let handoff = try XCTUnwrap(MVZoomEdgeHandoff.handoff(pinned: [.leading], translationX: 150, translationY: 10))
        XCTAssertEqual(handoff.edge, .leading)
        XCTAssertEqual(handoff.distance, 126)
        XCTAssertTrue(MVZoomEdgeHandoff.shouldCommit(distance: 126, velocityX: 0, edge: .leading, pageWidth: 390))
        XCTAssertFalse(MVZoomEdgeHandoff.shouldCommit(distance: 60, velocityX: 0, edge: .leading, pageWidth: 390))
        XCTAssertTrue(MVZoomEdgeHandoff.shouldCommit(distance: 60, velocityX: 700, edge: .leading, pageWidth: 390))
        XCTAssertFalse(MVZoomEdgeHandoff.shouldCommit(distance: 60, velocityX: -700, edge: .leading, pageWidth: 390))
        XCTAssertEqual(MVZoomEdgeHandoff.direction(for: .leading), .newer)
    }
}

final class ReaderAnchorAndReadPolicyTests: XCTestCase {

    func testAnchorKeepsTheSameBlockAtTheSameDistanceAfterARebuild() throws {
        let before = [(id: "m1", top: 0.0), (id: "m2", top: 300.0), (id: "m3", top: 700.0)]
        let anchor = try XCTUnwrap(ReaderScrollAnchor.capture(positions: before, visibleTop: 700, zoomScale: 2))
        XCTAssertEqual(anchor, ReaderScrollAnchor(elementId: "m2", offset: 100))
        let after = [(id: "m0", top: 0.0), (id: "m1", top: 150.0), (id: "m2", top: 400.0)]
        XCTAssertEqual(anchor.restoredVisibleTop(positions: after, zoomScale: 2), 900)
    }

    func testDraftsAndTheExplicitlyUnreadMessageAreNeverMarkedRead() {
        var message = ReaderFixtures.plainMessage
        message.isSeen = false
        XCTAssertTrue(ReaderReadPolicy.shouldMarkRead(message, explicitlyUnreadId: nil))
        XCTAssertFalse(ReaderReadPolicy.shouldMarkRead(message, explicitlyUnreadId: message.id))
        message.isDraft = true
        XCTAssertFalse(ReaderReadPolicy.shouldMarkRead(message, explicitlyUnreadId: nil))
    }

    func testAGroupedRowOpensWithEveryUnreadMailItCountsUnfolded() {
        func make(_ folder: UUID, seen: Bool) -> MessageDetail {
            var m = ReaderFixtures.message(
                id: UUID(), from: "a@b.c", to: [], subject: "s", html: nil, text: "t", minutesAgo: 1, isSeen: seen)
            m = MessageDetail(
                id: m.id, accountId: m.accountId, folderId: folder, threadId: m.threadId, subject: m.subject,
                fromAddr: m.fromAddr, toAddrs: m.toAddrs, receivedAt: m.receivedAt, isSeen: seen, snippet: m.snippet,
                messageId: m.messageId, ccAddrs: nil, bccAddrs: nil, replyTo: nil, inReplyTo: nil, references: nil,
                bodyText: m.bodyText, bodyHtml: nil, sizeBytes: nil, createdAt: m.createdAt, verdict: nil)
            return m
        }
        let inbox = UUID()
        let sent = UUID()
        let opened = make(inbox, seen: false)
        let otherUnread = make(inbox, seen: false)
        let elsewhere = make(sent, seen: false)
        let alreadyRead = make(inbox, seen: true)
        let thread = [opened, otherUnread, elsewhere, alreadyRead]
        XCTAssertEqual(
            ReaderReadPolicy.unfoldedIds(thread: thread, openedId: opened.id, folderIds: [inbox]),
            [opened.id, otherUnread.id])
        XCTAssertEqual(
            ReaderReadPolicy.unfoldedIds(thread: thread, openedId: opened.id, folderIds: nil), [opened.id],
            "where a row is one mail, the others have rows of their own")
    }

    /// In front of the person is all of a mail, or half a screen of a long one: never a folded one, nor
    /// one whose header shows at the edge.
    func testAMailCountsAsSeenOnlyOnceItWasInFrontOfThePerson() {
        let page = [
            ReaderMessageExtent(elementId: "short", top: 0, height: 200, isUnfolded: true),
            ReaderMessageExtent(elementId: "folded", top: 200, height: 50, isUnfolded: false),
            ReaderMessageExtent(elementId: "long", top: 250, height: 2000, isUnfolded: true),
            ReaderMessageExtent(elementId: "last", top: 2250, height: 100, isUnfolded: true),
        ]
        func seen(from top: Double, height: Double = 600, zoom: Double = 1) -> [String] {
            ReaderMessageExtent.onScreen(page, visibleTop: top, visibleHeight: height, zoomScale: zoom)
        }
        XCTAssertEqual(seen(from: 0), ["short", "long"])
        XCTAssertEqual(seen(from: 0, height: 400), ["short"], "150 points of a long mail are its header")
        XCTAssertEqual(seen(from: 100), ["long"])
        XCTAssertEqual(seen(from: 1750), ["long", "last"])
        XCTAssertEqual(seen(from: 0, zoom: 3), ["short"])
    }
}
