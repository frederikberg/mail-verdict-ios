import XCTest

@testable import MailVerdictKit

final class AssistantPresentationTests: XCTestCase {

    func testAMissingChipOpensNothing() {
        let id = UUID().uuidString
        XCTAssertEqual(AssistantChipTarget(AssistantChip(kind: .mail, id: id, label: "Invoice")).opens, true)
        XCTAssertEqual(AssistantChipTarget(AssistantChip(kind: .mail, id: id, label: "Invoice", missing: true)), .inert)
        XCTAssertEqual(AssistantChipTarget(AssistantChip(kind: .contact, id: "not-a-uuid", label: "Anna")), .inert)
    }

    func testALinkChipOpensOnlyAWebAddress() {
        XCTAssertEqual(
            AssistantChipTarget(AssistantChip(kind: .link, id: "", label: "x", url: "javascript:alert(1)")), .inert)
        XCTAssertEqual(
            AssistantChipTarget(AssistantChip(kind: .link, id: "", label: "x", url: "https://example.org")),
            .link(URL(string: "https://example.org")!))
    }

    func testAnEventChipKeepsTheOccurrenceItNames() {
        let id = UUID()
        let chip = AssistantChip(kind: .event, id: id.uuidString, label: "Dentist", recurrenceId: "20261214T130000Z")
        XCTAssertEqual(AssistantChipTarget(chip), .event(objectId: id, recurrenceId: "20261214T130000Z"))
    }

    func testDangerComesFirstAndCautionKeepsTheServersOrder() {
        let warnings = [
            AssistantItemWarning(code: .shadowed, level: .caution, text: "a"),
            AssistantItemWarning(code: .tooBroad, level: .caution, text: "b"),
            AssistantItemWarning(code: .permanentDelete, level: .danger, text: "c"),
        ]
        XCTAssertEqual(AssistantPresentation.orderedWarnings(warnings).map(\.text), ["c", "a", "b"])
        XCTAssertTrue(AssistantPresentation.hasDanger(warnings))
    }

    /// A short flick up must not be pulled back to the end by the next arrival; only reaching the
    /// very end again re-arms following.
    func testFollowingStopsOnAnyMoveAwayAndResumesOnlyAtTheVeryEnd() {
        var follow = AssistantEdgeFollow()
        follow.readerMoved(distanceFromEnd: 12)
        XCTAssertFalse(follow.isFollowing)
        follow.readerMoved(distanceFromEnd: 6)
        XCTAssertFalse(follow.isFollowing)
        follow.readerMoved(distanceFromEnd: 0)
        XCTAssertTrue(follow.isFollowing)
    }

    func testTheAnchorIsTheFirstRowReachingIntoTheViewportAndCorrectsByItsOwnMove() {
        let a = UUID(), b = UUID()
        let anchor = AssistantScrollAnchor.choose(
            rows: [(a, 0, 100), (b, 100, 400)], viewportTop: 150)
        XCTAssertEqual(anchor?.itemId, b)
        XCTAssertEqual(anchor?.correctedOffset(150, minYAfter: 340), 390)
    }

    func testAnAnsweredItemSaysWhereAndWhen() {
        let answer = AssistantItemAnswer(decision: "approve", at: Date(timeIntervalSince1970: 0), device: "iPhone")
        let line = AssistantPresentation.stateLine(
            state: .approved, answer: answer, timeZone: TimeZone(identifier: "UTC")!,
            locale: Locale(identifier: "en_GB"))
        XCTAssertTrue(line?.hasPrefix("Approved on iPhone, ") ?? false, line ?? "nil")
        XCTAssertNil(AssistantPresentation.stateLine(state: .open, answer: nil))
        XCTAssertNotNil(
            AssistantPresentation.stateLine(state: AssistantWaitingState(rawValue: "brand_new"), answer: nil))
    }

    /// A send taken back with undo-send turns the preview `cancelled`; it says so rather than
    /// reading as a generic closed card.
    func testASendTakenBackSaysCancelled() throws {
        let item = try AssistantFixtures.decodeItem(
            AssistantFixtures.sendPreview(id: 8, seq: 1, version: 3, state: "cancelled"))
        guard case .sendPreview(let preview) = item.content else { return XCTFail("drawn as \(item.content)") }
        XCTAssertEqual(preview.state, .cancelled)
        XCTAssertTrue(item.actions.isEmpty)
        XCTAssertEqual(AssistantPresentation.stateLine(state: preview.state, answer: nil), "Cancelled")
    }

    // MARK: - Setup form

    func testTheFormNamesTheAppPasswordTrapForKnownProviders() {
        var form = AssistantSetupForm()
        form.email = "Anna@GMAIL.com"
        XCTAssertEqual(form.providerHint?.provider, "Gmail")
        XCTAssertEqual(form.passwordLabel, "App password")
        form.email = "anna@mailbox.org"
        XCTAssertNil(form.providerHint)
    }

    func testTheSetupRequestCarriesThePasswordAsTheFirstSecretAndOpensWithTheAddress() throws {
        var form = AssistantSetupForm()
        form.email = " anna@gmail.com "
        form.password = "abcd efgh"
        form.note = "IMAP is on port 1993"
        var extra = AssistantSetupForm.ExtraSecret()
        extra.name = "smtp"
        extra.value = "other"
        form.extraSecrets = [extra]
        let request = try XCTUnwrap(form.request(timezone: "Europe/Berlin", clientId: "c1"))
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder.mvDefault.encode(request)) as? [String: Any])
        let secrets = try XCTUnwrap(json["secrets"] as? [[String: String]])
        XCTAssertEqual(secrets.map { $0["name"] }, ["password", "smtp"])
        XCTAssertEqual(secrets.first?["value"], "abcd efgh")
        XCTAssertEqual((json["starter"] as? [String: Any])?["email"] as? String, "anna@gmail.com")
        XCTAssertEqual(json["text"] as? String, "Set up anna@gmail.com\n\nIMAP is on port 1993")

        form.clearSecrets()
        XCTAssertTrue(form.password.isEmpty && form.extraSecrets.allSatisfy { $0.value.isEmpty })
    }

    func testTheFormRefusesWhatTheServerWould() {
        var form = AssistantSetupForm()
        form.email = "anna@gmail.com"
        XCTAssertNotNil(form.problem, "no password")
        form.password = "x"
        XCTAssertNil(form.problem)
        var extra = AssistantSetupForm.ExtraSecret()
        extra.name = "password"
        extra.value = "y"
        form.extraSecrets = [extra]
        XCTAssertNotNil(form.problem, "a second secret named password")
        form.extraSecrets[0].name = "Smtp Pass"
        XCTAssertNotNil(form.problem, "a name the server refuses")
        XCTAssertNil(form.request(timezone: nil, clientId: "c"))
    }
}
