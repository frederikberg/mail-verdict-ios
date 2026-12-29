import XCTest
@testable import MailVerdictKit

/// Every SSE event name this app knows about gets its own mapping test here —
/// `LiveEventHub.mapRecord` is `nonisolated` precisely so these can call it directly, with no
/// actor hop and no SSE transport involved.
final class LiveEventHubMappingTests: XCTestCase {

    private func record(_ name: String, _ json: String = "{}", id: String? = nil) -> MVSseRecord {
        MVSseRecord(id: id, name: name, data: json)
    }

    func testConnectedIsIgnored() {
        XCTAssertEqual(
            LiveEventHub.mapRecord(record("connected")), .ignored(.connected)
        )
    }

    func testResyncInvalidatesEverything() {
        XCTAssertEqual(LiveEventHub.mapRecord(record("resync")), .resync)
    }

    func testMailNewCarriesAccountFolderAndMessageIds() {
        let accountId = UUID(), folderId = UUID(), messageId = UUID()
        let json = """
            {"id":"\(messageId)","account_id":"\(accountId)","folder_id":"\(folderId)"}
            """
        XCTAssertEqual(
            LiveEventHub.mapRecord(record("mail.new", json)),
            .mailNew(accountId: accountId, folderId: folderId, messageId: messageId)
        )
    }

    func testMailUpdatedCarriesTheChangedFieldList() {
        let messageId = UUID()
        let json = "{\"id\":\"\(messageId)\",\"changed\":[\"folder_id\",\"is_seen\"]}"
        XCTAssertEqual(
            LiveEventHub.mapRecord(record("mail.updated", json)),
            .mailUpdated(accountId: nil, folderId: nil, messageId: messageId, changed: ["folder_id", "is_seen"])
        )
    }

    func testMailDeletedCarriesTheMessageId() {
        let messageId = UUID()
        XCTAssertEqual(
            LiveEventHub.mapRecord(record("mail.deleted", "{\"id\":\"\(messageId)\"}")),
            .mailDeleted(accountId: nil, folderId: nil, messageId: messageId)
        )
    }

    func testVerdictIssuedCarriesIsSpam() {
        let messageId = UUID()
        let json = "{\"message_id\":\"\(messageId)\",\"is_spam\":true}"
        XCTAssertEqual(
            LiveEventHub.mapRecord(record("verdict.issued", json)),
            .verdictIssued(accountId: nil, messageId: messageId, isSpam: true)
        )
    }

    func testAlertNewAndAlertDismissedBothInvalidateAlerts() {
        XCTAssertEqual(LiveEventHub.mapRecord(record("alert.new")), .alertsChanged)
        XCTAssertEqual(LiveEventHub.mapRecord(record("alert.dismissed")), .alertsChanged)
    }

    func testNotificationNewInvalidatesNotifications() {
        XCTAssertEqual(LiveEventHub.mapRecord(record("notification.new")), .notificationsChanged)
    }

    func testAccountChangedInvalidatesAccounts() {
        XCTAssertEqual(LiveEventHub.mapRecord(record("account.changed")), .accountsChanged)
    }

    func testFolderSyncedCarriesTheFolderId() {
        let folderId = UUID()
        XCTAssertEqual(
            LiveEventHub.mapRecord(record("folder.synced", "{\"folder_id\":\"\(folderId)\",\"backfill\":false}")),
            .folderSynced(accountId: nil, folderId: folderId)
        )
    }

    func testFolderChangedInvalidatesFolders() {
        XCTAssertEqual(LiveEventHub.mapRecord(record("folder.changed")), .foldersChanged)
    }

    func testOutboxUpdatedCarriesStatusAndKind() {
        let id = UUID()
        let json = "{\"id\":\"\(id)\",\"changed\":[],\"status\":\"sent\",\"kind\":\"send\"}"
        XCTAssertEqual(
            LiveEventHub.mapRecord(record("outbox.updated", json)),
            .outboxUpdated(MVOutboxEventPayload(id: id, changed: [], status: "sent", kind: "send"))
        )
    }

    /// An `itip: "reply"` outbox row is never the ordinary `.outboxUpdated` case — no mail
    /// toast, no list refresh, only the invitation card.
    func testOutboxUpdatedWithItipReplyBecomesInvitationOrEventChanged() {
        let json = "{\"id\":\"\(UUID())\",\"itip\":\"reply\"}"
        XCTAssertEqual(LiveEventHub.mapRecord(record("outbox.updated", json)), .invitationOrEventChanged)
    }

    func testSettingsChangedCarriesTheCategory() {
        XCTAssertEqual(
            LiveEventHub.mapRecord(record("settings.changed", "{\"category\":\"mail\"}")),
            .settingsChanged(category: "mail")
        )
    }

    func testSettingsChangedWithNoCategoryMeansSeveral() {
        XCTAssertEqual(LiveEventHub.mapRecord(record("settings.changed")), .settingsChanged(category: nil))
    }

    func testIdentityChangedCarriesTheAccountId() {
        let accountId = UUID()
        XCTAssertEqual(
            LiveEventHub.mapRecord(record("identity.changed", "{\"account_id\":\"\(accountId)\"}")),
            .identitiesChanged(accountId: accountId)
        )
    }

    func testOrderUpdatedCarriesTheOrderIdAndChange() {
        let orderId = UUID()
        XCTAssertEqual(
            LiveEventHub.mapRecord(record("order.updated", "{\"order_id\":\"\(orderId)\",\"change\":\"created\"}")),
            .orderChanged(orderId: orderId, change: "created")
        )
    }

    func testAccessKeyChangedInvalidatesTheAccessKeys() {
        XCTAssertEqual(LiveEventHub.mapRecord(record("access_key.changed")), .accessKeysChanged)
    }

    func testCalendarObjectCarriesTheChangedEventAndItsSpan() {
        let objectId = UUID(), calendarId = UUID()
        let json = """
            {"id":"\(objectId)","dav_account_id":"\(UUID())","op":"update","calendar_id":"\(calendarId)",
            "dtstart":"2026-12-21T09:00:00+00:00","dtend":"2026-12-21T09:15:00+00:00","is_recurring":true}
            """
        XCTAssertEqual(
            LiveEventHub.mapRecord(record("calendar.object", json)),
            .calendarObjectChanged(
                MVCalendarObjectChange(
                    objectId: objectId, calendarId: calendarId, op: "update",
                    dtstart: Date(timeIntervalSince1970: 1_797_843_600),
                    dtend: Date(timeIntervalSince1970: 1_797_844_500), isRecurring: true)))
    }

    /// A change the server could not narrow sends null for the span: the mapping keeps that as
    /// `nil` rather than inventing a date, so a month cache can tell it must drop every month.
    func testCalendarObjectWithoutASpanStaysUnnarrowed() {
        let json = #"{"id":null,"op":"delete","calendar_id":null,"dtstart":null,"dtend":null,"is_recurring":null}"#
        XCTAssertEqual(
            LiveEventHub.mapRecord(record("calendar.object", json)),
            .calendarObjectChanged(MVCalendarObjectChange(objectId: nil, calendarId: nil, op: "delete")))
    }

    func testCalendarCollectionAccountAndLinksEvents() {
        let accountId = UUID(), calendarId = UUID()
        XCTAssertEqual(
            LiveEventHub.mapRecord(
                record("calendar.collection", "{\"dav_account_id\":\"\(accountId)\",\"calendar_id\":\"\(calendarId)\"}")
            ),
            .calendarCollectionChanged(davAccountId: accountId, calendarId: calendarId))
        XCTAssertEqual(
            LiveEventHub.mapRecord(record("calendar.account", "{\"dav_account_id\":\"\(accountId)\"}")),
            .calendarAccountChanged(davAccountId: accountId))
        XCTAssertEqual(LiveEventHub.mapRecord(record("calendar.links_changed")), .calendarLinksChanged)
        XCTAssertEqual(
            LiveEventHub.mapRecord(record("calendar.invitations", #"{"count": 3}"#)),
            .calendarInvitationsChanged(count: 3))
        XCTAssertEqual(
            LiveEventHub.mapRecord(record("calendar.invitations", "{}")), .calendarInvitationsChanged(count: nil))
    }

    func testContactObjectAndCollectionEvents() {
        let objectId = UUID(), accountId = UUID(), bookId = UUID()
        XCTAssertEqual(
            LiveEventHub.mapRecord(
                record(
                    "contact.object",
                    "{\"id\":\"\(objectId)\",\"dav_account_id\":\"\(accountId)\",\"op\":\"insert\",\"addressbook_id\":\"\(bookId)\"}"
                )),
            .contactObjectChanged(objectId: objectId, addressbookId: bookId, op: "insert"))
        XCTAssertEqual(
            LiveEventHub.mapRecord(
                record(
                    "contact.collection", "{\"dav_account_id\":\"\(accountId)\",\"addressbook_id\":\"\(bookId)\"}")),
            .contactCollectionChanged(davAccountId: accountId, addressbookId: bookId))
    }

    /// The reader's invitation card re-reads on an event change: it listens for the calendar's
    /// own event now that `calendar.object` no longer maps to `invitationOrEventChanged`.
    func testACalendarReplyOutboxRowStillMapsToTheInvitationCardInvalidation() {
        XCTAssertEqual(
            LiveEventHub.mapRecord(record("outbox.updated", #"{"id":null,"itip":"reply"}"#)), .invitationOrEventChanged)
    }

    func testTheKeysAndDevicesEvents() {
        let id = UUID()
        XCTAssertEqual(
            LiveEventHub.mapRecord(record("keys.changed", #"{"locked":false}"#)), .keysChanged(locked: false))
        XCTAssertEqual(LiveEventHub.mapRecord(record("keys.changed", #"{"locked":true}"#)), .keysChanged(locked: true))
        XCTAssertEqual(LiveEventHub.mapRecord(record("keys.wanted")), .keysWanted)
        XCTAssertEqual(
            LiveEventHub.mapRecord(record("devices.approval", "{\"id\":\"\(id)\"}")), .deviceAsksToBeLetIn(id))
        XCTAssertEqual(LiveEventHub.mapRecord(record("devices.changed")), .devicesChanged)
        XCTAssertEqual(LiveEventHub.mapRecord(record("ai_providers.changed")), .aiProvidersChanged)
    }

    func testEveryPipelineEventIsIgnored() {
        for name: SSEEventName in [.pipelineDocumentChanged, .pipelineNotify, .pipelineRunFinished] {
            XCTAssertEqual(LiveEventHub.mapRecord(record(name.rawValue)), .ignored(name))
        }
    }

    func testAnUnrecognizedEventNameIsNeverSilentlyDropped() {
        XCTAssertEqual(LiveEventHub.mapRecord(record("some.future.event")), .unknown("some.future.event"))
    }

    /// Every `SSEEventName` case has a row above — if this fails, a case was added to the enum
    /// without a matching mapping test, which is exactly the coverage gap this file exists to
    /// prevent.
    func testEverySSEEventNameCaseHasAMappingTestAbove() {
        let covered: Set<String> = [
            "connected", "resync", "mail.new", "mail.updated", "mail.deleted", "verdict.issued",
            "alert.new", "alert.dismissed", "notification.new", "account.changed", "folder.synced",
            "folder.changed", "outbox.updated", "settings.changed", "identity.changed",
            "calendar.account", "calendar.collection", "calendar.invitations", "calendar.links_changed",
            "calendar.object",
            "contact.collection", "contact.object", "pipeline.document_changed", "pipeline.notify",
            "pipeline.run_finished", "order.updated", "access_key.changed",
            // The assistant's events: AssistantLiveMappingTests.
            "assistant.chat", "assistant.chat_deleted", "assistant.item", "assistant.secrets", "assistant.notes",
            "keys.changed", "keys.wanted", "devices.approval", "devices.changed", "ai_providers.changed",
        ]
        XCTAssertEqual(covered, Set(SSEEventName.allCases.map(\.rawValue)))
    }
}

/// The coalescing behaviour itself — separate from the pure mapping above, since it needs the
/// actual `LiveEventHub` instance and its timer. `@MainActor` because `LiveEventHub` itself is;
/// every test method below is `async`, which is required here — a `@MainActor XCTestCase` with
/// only synchronous test methods crashes at runtime on Linux.
@MainActor
final class LiveEventHubBufferingTests: XCTestCase {

    override func tearDown() {
        MVStubURLProtocol.reset()
        super.tearDown()
    }

    private func makeHub() throws -> LiveEventHub {
        let factory = try MVRequestFactory(
            baseURL: "https://stub.example.com", deviceName: "Test iPhone", authProvider: { .none })
        return LiveEventHub(requestFactory: factory, urlSessionConfiguration: MVStubURLProtocol.makeConfiguration())
    }

    /// The path returning reaches every subscriber, whatever the stream is doing: a loss too short
    /// to drop the stream never arrives as a reconnect, and a screen that fell back to a saved
    /// copy during it would otherwise keep showing it.
    func testTheNetworkReturningReachesEverySubscriber() async throws {
        final class PathSubscriber: LiveEventSubscriber {
            var restored = 0
            func apply(_ invalidations: [MVLiveInvalidation]) {}
            func networkPathRestored() { restored += 1 }
        }
        let first = PathSubscriber()
        let second = PathSubscriber()
        let hub = try makeHub()
        hub.subscribe(first)
        hub.subscribe(second)

        hub.networkPathRestored()

        XCTAssertEqual([first.restored, second.restored], [1, 1])
    }

    /// Several `mail.new` records arriving faster than the 500 ms flush interval reach the
    /// subscriber as one batch, not one delivery per record.
    func testBurstsOfMailEventsAreCoalescedIntoOneBatch() async throws {
        let raw =
            "event: mail.new\r\ndata: {\"id\":\"\(UUID())\"}\r\n\r\n"
            + "event: mail.new\r\ndata: {\"id\":\"\(UUID())\"}\r\n\r\n"
            + "event: mail.new\r\ndata: {\"id\":\"\(UUID())\"}\r\n\r\n"
        MVStubURLProtocol.stub = .init(statusCode: 200, headers: [:], body: Data(raw.utf8))

        let signal = MVStreamConnectionSignal()
        let subscriber = MockSubscriber { Task { await signal.fire() } }
        let hub = try makeHub()
        hub.subscribe(subscriber)
        hub.connect()
        await signal.wait()

        XCTAssertEqual(subscriber.batches.count, 1)
        XCTAssertEqual(subscriber.batches.first?.count, 3)
    }

    /// A mail burst is delivered up to 500 ms after it arrived; each event still says when its own
    /// record arrived, which is what tells a subscriber whether a re-read began before the change.
    func testEachEventCarriesTheMomentItsRecordArrived() async throws {
        let raw =
            "event: mail.new\r\ndata: {\"id\":\"\(UUID())\"}\r\n\r\n"
            + "event: mail.deleted\r\ndata: {\"id\":\"\(UUID())\"}\r\n\r\n"
        MVStubURLProtocol.stub = .init(statusCode: 200, headers: [:], body: Data(raw.utf8))
        let ticks = CallCounter()
        let factory = try MVRequestFactory(
            baseURL: "https://stub.example.com", deviceName: "Test iPhone", authProvider: { .none })
        let hub = LiveEventHub(
            requestFactory: factory, urlSessionConfiguration: MVStubURLProtocol.makeConfiguration(),
            now: { Date(timeIntervalSince1970: Double(ticks.next())) })

        let signal = MVStreamConnectionSignal()
        let subscriber = TimedSubscriber { Task { await signal.fire() } }
        hub.subscribe(subscriber)
        hub.connect()
        await signal.wait()

        XCTAssertEqual(subscriber.events.map(\.arrivedAt.timeIntervalSince1970), [1, 2])
    }

    /// A non-mail event (here, `account.changed`) is never held for the next flush tick.
    func testNonMailEventsAreDeliveredImmediately() async throws {
        let raw = "event: account.changed\r\ndata: {}\r\n\r\n"
        MVStubURLProtocol.stub = .init(statusCode: 200, headers: [:], body: Data(raw.utf8))

        let signal = MVStreamConnectionSignal()
        let subscriber = MockSubscriber { Task { await signal.fire() } }
        let hub = try makeHub()
        hub.subscribe(subscriber)
        hub.connect()
        await signal.wait()

        XCTAssertEqual(subscriber.batches.first?.first, .accountsChanged)
    }

    /// Every subscribed store hears the same event — one SSE connection, fanned out.
    func testEveryRegisteredSubscriberReceivesTheSameBatch() async throws {
        let raw = "event: account.changed\r\ndata: {}\r\n\r\n"
        MVStubURLProtocol.stub = .init(statusCode: 200, headers: [:], body: Data(raw.utf8))

        let signal = MVStreamConnectionSignal()
        let first = MockSubscriber()
        let second = MockSubscriber { Task { await signal.fire() } }
        let hub = try makeHub()
        hub.subscribe(first)
        hub.subscribe(second)
        hub.connect()
        await signal.wait()

        XCTAssertEqual(first.batches.first, [.accountsChanged])
        XCTAssertEqual(second.batches.first, [.accountsChanged])
    }

    /// `unsubscribe` is what it says — no further delivery, immediately.
    func testUnsubscribingStopsFurtherDelivery() async throws {
        let raw = "event: account.changed\r\ndata: {}\r\n\r\n"
        MVStubURLProtocol.stub = .init(statusCode: 200, headers: [:], body: Data(raw.utf8))

        let signal = MVStreamConnectionSignal()
        let watcher = MockSubscriber { Task { await signal.fire() } }
        let subscriber = MockSubscriber()
        let hub = try makeHub()
        let token = hub.subscribe(subscriber)
        hub.subscribe(watcher)
        hub.unsubscribe(token)
        hub.connect()
        await signal.wait()

        XCTAssertTrue(subscriber.batches.isEmpty)
    }

    /// A subscriber joining after the hub is already connected is told so immediately, rather
    /// than sitting as "offline" until the next state change. The stub's stream ends (and the
    /// hub starts reconnecting) the instant it finishes delivering its empty body, so the late
    /// subscribe has to happen inside the same synchronous broadcast that reports `.connected` —
    /// anything that first returns to the test function risks racing the hub's own disconnect.
    func testSubscribingAfterConnectionIsUpReportsConnectedRightAway() async throws {
        MVStubURLProtocol.stub = .init(statusCode: 200, headers: [:], body: Data())
        let signal = MVStreamConnectionSignal()
        let hub = try makeHub()
        var lateSubscriberStates: [Bool] = []

        let connector = MockSubscriber(onSetConnected: { connected in
            guard connected else { return }
            let lateSubscriber = MockSubscriber()
            hub.subscribe(lateSubscriber)
            lateSubscriberStates = lateSubscriber.connectedStates
            Task { await signal.fire() }
        })
        hub.subscribe(connector)
        hub.connect()
        await signal.wait()

        XCTAssertEqual(lateSubscriberStates, [true])
    }
}

/// A subscriber that wants each invalidation's arrival time.
@MainActor
private final class TimedSubscriber: LiveEventSubscriber {
    private(set) var events: [MVLiveEvent] = []
    private let onApply: () -> Void

    init(onApply: @escaping () -> Void) {
        self.onApply = onApply
    }

    func apply(_ invalidations: [MVLiveInvalidation]) {}

    func apply(_ events: [MVLiveEvent]) {
        self.events += events
        onApply()
    }
}

@MainActor
private final class MockSubscriber: LiveEventSubscriber {
    private(set) var batches: [[MVLiveInvalidation]] = []
    private(set) var connectedStates: [Bool] = []
    private let onApply: (() -> Void)?
    private let onSetConnected: ((Bool) -> Void)?

    init(onApply: (() -> Void)? = nil, onSetConnected: ((Bool) -> Void)? = nil) {
        self.onApply = onApply
        self.onSetConnected = onSetConnected
    }

    func apply(_ invalidations: [MVLiveInvalidation]) {
        batches.append(invalidations)
        onApply?()
    }

    func setConnected(_ connected: Bool) {
        connectedStates.append(connected)
        onSetConnected?(connected)
    }
}
