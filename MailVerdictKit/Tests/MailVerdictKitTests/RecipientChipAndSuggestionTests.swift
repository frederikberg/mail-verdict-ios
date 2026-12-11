import Foundation
import XCTest

@testable import MailVerdictKit

@MainActor
final class RecipientChipAndSuggestionTests: XCTestCase {

    private func store() async -> ComposerStore {
        let store = ComposerStore(
            intent: ComposeIntent(kind: .new(accountId: nil)),
            dependencies: ComposerDependencies(
                listAccounts: { [] }, listIdentities: { [] }, getMessage: { _ in throw MVError.transport("none") },
                getQuote: { _, _ in MessageQuoteResponse(html: "") }, getAttachment: { _, _ in (Data(), nil, nil) },
                createOutbox: { _, _ in throw MVError.transport("none") },
                createIdentity: { _ in throw MVError.transport("none") }, recovery: nil))
        return store
    }

    nonisolated func testRecentHitDecodesWithoutContactIdAndCarriesTheCaption() throws {
        let json = Data(
            #"{"contact_id":null,"name":"Col","email":"col@example.com","source":"recent","last_exchanged_at":"2026-12-01T10:00:00Z"}"#
                .utf8)
        let hit = try JSONDecoder.mvDefault.decode(ContactSearchHitOut.self, from: json)
        XCTAssertNil(hit.contactId)
        XCTAssertNotNil(hit.lastExchangedAt)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = ISO8601DateFormatter().date(from: "2026-12-04T10:00:00Z")!
        XCTAssertEqual(hit.recentCaption(now: now, calendar: calendar), "Not in contacts · last mail Tue")
    }

    nonisolated func testContactHitHasNoCaptionAndRecentWithoutDateIsPlain() {
        let contact = ContactSearchHitOut(contactId: UUID(), name: "A", email: "a@example.com", source: "contact")
        XCTAssertNil(contact.recentCaption())
        let recent = ContactSearchHitOut(contactId: nil, name: "", email: "b@example.com", source: "recent")
        XCTAssertEqual(recent.recentCaption(), "Not in contacts")
    }

    nonisolated func testRespondRequestSendsSendReplyAndDefaultsToTrue() throws {
        let request = RespondRequest(identityId: UUID(), partstat: .declined, sendReply: false)
        let object = try JSONSerialization.jsonObject(with: JSONEncoder.mvDefault.encode(request)) as? [String: Any]
        XCTAssertEqual(object?["send_reply"] as? Bool, false)
        XCTAssertTrue(RespondRequest(identityId: UUID(), partstat: .accepted).sendReply)
    }

    func testMoveRecipientRevealsCcAndKeepsTypedText() async {
        let store = await store()
        store.addRecipient("bob@example.com", to: .to)
        store.updateRecipientText("partial", for: .cc)
        store.moveRecipient("bob@example.com", from: .to, to: .cc)
        XCTAssertEqual(store.recipients(.to), [])
        XCTAssertEqual(store.recipients(.cc), ["bob@example.com"])
        XCTAssertEqual(store.recipientText[.cc], "partial")
        XCTAssertTrue(store.showsCcBcc)
    }

    func testMoveRecipientToFieldAlreadyHoldingItJustRemovesTheSource() async {
        let store = await store()
        store.addRecipient("bob@example.com", to: .to)
        store.addRecipient("BOB@example.com", to: .bcc)
        store.moveRecipient("bob@example.com", from: .to, to: .bcc)
        XCTAssertEqual(store.recipients(.to), [])
        XCTAssertEqual(store.recipients(.bcc), ["BOB@example.com"])
    }

    func testEditRecipientPutsTheAddressBackInTheTextAndCommitsWhatWasTyped() async {
        let store = await store()
        store.addRecipient("bob@example.com", to: .to)
        store.updateRecipientText("amy@example.com", for: .to)
        store.editRecipient("bob@example.com", in: .to)
        XCTAssertEqual(store.recipients(.to), ["amy@example.com"])
        XCTAssertEqual(store.recipientText[.to], "bob@example.com")
    }
}
