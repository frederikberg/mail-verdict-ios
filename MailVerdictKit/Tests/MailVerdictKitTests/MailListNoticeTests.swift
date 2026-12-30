import Foundation
import XCTest

@testable import MailVerdictKit

@MainActor
final class MailListNoticeTests: XCTestCase {
    /// The bell is read by the context load and again by every change to it. The load's read can be
    /// answered before the mail failed and still finish last.
    func testAnOlderReadOfTheBellDoesNotTakeAwayANewerNotice() async {
        let backend = FakeMailListBackend()
        let gate = TestGate()
        let reads = ReadCounter()
        backend.unreadNotifications = {
            if await reads.next() == 1 {
                await gate.wait()
                return []
            }
            return [
                NotificationResponse(
                    id: 1, accountId: testAccount, action: "send", messageId: nil, folderId: nil, outboxId: UUID(),
                    error: "Refused", detail: nil, acknowledgedAt: nil, revertedAt: nil, createdAt: testReceivedBase)
            ]
        }
        let store = MVMailListStore(
            scope: .folder(accountId: testAccount, folderId: testFolder), backend: backend,
            ledger: makeTestLedger(transport: backend), toasts: nil,
            defaults: testDefaults(threaded: false))

        let start = Task { await store.start() }
        await waitForReads(reads, 1)
        store.apply([MVLiveInvalidation.notificationsChanged])
        await waitUntil { !store.unsentNotices.isEmpty }
        await gate.open()
        await start.value

        XCTAssertEqual(store.unsentNotices.count, 1)
    }

    private func waitForReads(_ reads: ReadCounter, _ count: Int) async {
        for _ in 0..<600 {
            if await reads.count >= count { return }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("the bell was not read")
    }
}

private actor ReadCounter {
    private(set) var count = 0

    func next() -> Int {
        count += 1
        return count
    }
}
