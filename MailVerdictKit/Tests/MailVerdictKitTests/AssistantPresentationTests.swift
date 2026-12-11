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

    // MARK: - Starters

    /// The entries that ask for something specific start the assistant with that request as the
    /// person's message; asking, a rule and a blank chat wait for the person's own words.
    func testOnlyTheSpecificMailEntriesOpenWithAMessage() {
        let mail = UUID()
        XCTAssertEqual(
            AssistantPresentation.openingText(for: .mail(messageId: mail, intent: .summarise)), "Summarise this mail.")
        XCTAssertNotNil(AssistantPresentation.openingText(for: .mail(messageId: mail, intent: .draftReply)))
        XCTAssertNotNil(AssistantPresentation.openingText(for: .mail(messageId: mail, intent: .addToCalendar)))
        XCTAssertNil(AssistantPresentation.openingText(for: .mail(messageId: mail, intent: .ask)))
        XCTAssertNil(AssistantPresentation.openingText(for: .rule(messageId: mail)))
        XCTAssertNil(AssistantPresentation.openingText(for: .blank))
    }

    func testAMailStarterCarriesItsIntentOnTheWire() throws {
        let mail = UUID()
        let body = try JSONEncoder.mvDefault.encode(ChatStarter.mail(messageId: mail, intent: .draftReply))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["kind"] as? String, "mail")
        XCTAssertEqual(json["intent"] as? String, "draft_reply")
        XCTAssertEqual((json["message_id"] as? String)?.lowercased(), mail.uuidString.lowercased())
    }

    // MARK: - Allowance

    private func allowance(_ fraction: Double, exhausted: Bool = false) -> AssistantAllowance {
        AssistantAllowance(
            limited: true, usedFraction: fraction, exhausted: exhausted,
            resetsAt: ISO8601DateFormatter().date(from: "2027-01-01T00:00:00Z")!)
    }

    func testTheAllowanceBarTurnsAmberAt80PercentAndRedWhenUsedUp() {
        XCTAssertEqual(AssistantPresentation.allowanceTone(allowance(0.79)), .normal)
        XCTAssertEqual(AssistantPresentation.allowanceTone(allowance(0.8)), .low)
        XCTAssertEqual(AssistantPresentation.allowanceTone(allowance(1.2)), .exhausted)
        XCTAssertEqual(AssistantPresentation.allowanceTone(allowance(0.5, exhausted: true)), .exhausted)
    }

    func testTheAllowanceReadsAsARoughShareNeverANumber() {
        XCTAssertEqual(AssistantPresentation.allowanceUsedWords(allowance(0.34)), "About a third of this month used.")
        XCTAssertEqual(AssistantPresentation.allowanceUsedWords(allowance(0.01)), "Hardly any of this month used yet.")
        XCTAssertEqual(AssistantPresentation.allowanceUsedWords(allowance(0.97)), "Nearly all of this month used.")
        XCTAssertEqual(AssistantPresentation.allowanceUsedWords(allowance(1)), "This month's allowance is used up.")
        XCTAssertEqual(
            AssistantPresentation.allowanceUsedWords(allowance(0.2, exhausted: true)),
            "This month's allowance is used up.")
        XCTAssertNil(AssistantPresentation.allowanceUsedWords(allowance(0.6)).rangeOfCharacter(from: .decimalDigits))
        XCTAssertEqual(
            AssistantPresentation.allowanceResetLine(
                allowance(0.5), timeZone: TimeZone(identifier: "Europe/Berlin")!, locale: Locale(identifier: "en_GB")),
            "It starts again on 1 January.")
    }

    // MARK: - Technical details

    func testTheDetailsNameTheModelTokensAndEachCallsArguments() throws {
        let json = #"""
            {"item_id":"\#(AssistantFixtures.uuid(5))","model":"model-a","input_tokens":1200,"output_tokens":300,
            "calls":[{"tool":"search_mail","arguments":{"query":"heater","limit":5},"result":"3 mails",
            "started_at":"2026-12-11T10:00:00Z","duration_ms":120},
            {"tool":"read_mail","arguments":{},"result":"boom","is_error":true,"started_at":"2026-12-11T10:00:01Z"}]}
            """#
        let details = try JSONDecoder.mvDefault.decode(ItemDetails.self, from: Data(json.utf8))
        XCTAssertEqual(AssistantPresentation.detailsHeadline(details), "model-a · 1200 in · 300 out")
        XCTAssertEqual(AssistantPresentation.callHeadline(details.calls[0]), "search_mail · 120 ms")
        XCTAssertEqual(AssistantPresentation.callHeadline(details.calls[1]), "read_mail")
        XCTAssertTrue(details.calls[1].isError)
        let arguments = AssistantPresentation.callArguments(details.calls[0])
        XCTAssertTrue(arguments.contains(#""query" : "heater""#), arguments)
        XCTAssertLessThan(
            try XCTUnwrap(arguments.range(of: "limit")).lowerBound,
            try XCTUnwrap(arguments.range(of: "query")).lowerBound)

        let bare = try JSONDecoder.mvDefault.decode(
            ItemDetails.self, from: Data(#"{"item_id":"\#(AssistantFixtures.uuid(5))"}"#.utf8))
        XCTAssertEqual(AssistantPresentation.detailsHeadline(bare), "No model call")
        XCTAssertTrue(bare.calls.isEmpty)
    }

    func testOnlyAModelStepsItemsOfferTechnicalDetails() throws {
        XCTAssertTrue(
            AssistantPresentation.offersTechnicalDetails(
                try AssistantFixtures.decodeItem(AssistantFixtures.text(id: 1, seq: 1, version: 1))))
        XCTAssertTrue(
            AssistantPresentation.offersTechnicalDetails(
                try AssistantFixtures.decodeItem(AssistantFixtures.sendPreview(id: 2, seq: 2, version: 1))))
        XCTAssertFalse(
            AssistantPresentation.offersTechnicalDetails(
                try AssistantFixtures.decodeItem(AssistantFixtures.userMessage(id: 3, seq: 3, version: 1))))
    }
}
