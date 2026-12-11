import XCTest

@testable import MailVerdictKit

final class AssistantTranscriptTests: XCTestCase {

    private func page(_ items: [String], version: Int, hasMore: Bool = false) throws -> ItemsPage {
        try JSONDecoder.mvDefault.decode(
            ItemsPage.self, from: Data(AssistantFixtures.page(items, version: version, hasMore: hasMore).utf8))
    }

    private func text(_ id: Int, seq: Int, version: Int, _ words: String = "Hello") throws -> AssistantItem {
        try AssistantFixtures.decodeItem(AssistantFixtures.text(id: id, seq: seq, version: version, words))
    }

    private func words(_ transcript: AssistantTranscript) -> [String] {
        transcript.items.map {
            if case .assistantText(let item) = $0.content { return item.text }
            return "?"
        }
    }

    /// Streaming text arrives as repeated events; one delivered late must never take the text
    /// back to an earlier state.
    func testALateOlderVersionNeverReplacesANewerOne() throws {
        var transcript = AssistantTranscript()
        transcript.replace(with: try page([AssistantFixtures.text(id: 1, seq: 1, version: 3, "Hel")], version: 3))
        XCTAssertTrue(transcript.apply(try text(1, seq: 1, version: 5, "Hello wor")))
        XCTAssertFalse(transcript.apply(try text(1, seq: 1, version: 4, "Hello")))
        XCTAssertEqual(words(transcript), ["Hello wor"])
    }

    func testItemsStayInSeqOrderWhateverOrderTheyArrive() throws {
        var transcript = AssistantTranscript()
        transcript.replace(with: try page([AssistantFixtures.text(id: 1, seq: 1, version: 1, "a")], version: 1))
        transcript.apply(try text(3, seq: 3, version: 3, "c"))
        transcript.apply(try text(2, seq: 2, version: 2, "b"))
        XCTAssertEqual(words(transcript), ["a", "b", "c"])
    }

    /// With older items unread, an item older than the window is left for paging back rather
    /// than joined to the window as if the two were contiguous.
    func testAnItemOlderThanAWindowWithUnreadOlderItemsIsNotAdded() throws {
        var transcript = AssistantTranscript()
        transcript.replace(
            with: try page([AssistantFixtures.text(id: 50, seq: 50, version: 60, "new")], version: 60, hasMore: true))
        XCTAssertFalse(transcript.apply(try text(3, seq: 3, version: 61, "old")))
        transcript.prepend(older: try page([AssistantFixtures.text(id: 3, seq: 3, version: 61, "old")], version: 61))
        XCTAssertEqual(words(transcript), ["old", "new"])
    }

    /// A live event does not move the point a catch-up asks from: an event lost between two
    /// others is still read by the next catch-up.
    func testLiveItemsDoNotMoveTheCatchUpBaseline() throws {
        var transcript = AssistantTranscript()
        transcript.replace(with: try page([], version: 10))
        transcript.apply(try text(1, seq: 1, version: 12))
        XCTAssertEqual(transcript.syncedVersion, 10)
        XCTAssertFalse(transcript.isBehind(chatVersion: 12))
        XCTAssertTrue(transcript.isBehind(chatVersion: 13))
        transcript.apply(catchUp: try page([AssistantFixtures.text(id: 2, seq: 2, version: 11)], version: 13))
        XCTAssertEqual(transcript.items.count, 2)
        XCTAssertEqual(transcript.syncedVersion, 13)
    }

    func testTheWaitingItemIsTheOpenOneAndGoesOnceAnswered() throws {
        var transcript = AssistantTranscript()
        transcript.replace(
            with: try page([AssistantFixtures.confirmation(id: 7, seq: 2, version: 2)], version: 2))
        XCTAssertEqual(transcript.waitingItem?.id.uuidString, AssistantFixtures.uuid(7))
        transcript.apply(
            try AssistantFixtures.decodeItem(
                AssistantFixtures.confirmation(id: 7, seq: 2, version: 3, state: "approved")))
        XCTAssertNil(transcript.waitingItem)
    }
}
