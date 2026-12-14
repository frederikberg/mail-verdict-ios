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

    /// A mail account starts from its address alone: no secret and no message, the assistant
    /// speaks first.
    func testAMailAccountStartsFromItsAddressAlone() throws {
        var form = AssistantSetupForm()
        form.email = " anna@gmail.com "
        let request = try XCTUnwrap(form.request(timezone: "Europe/Berlin", clientId: "c1"))
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder.mvDefault.encode(request)) as? [String: Any])
        let starter = try XCTUnwrap(json["starter"] as? [String: Any])
        XCTAssertEqual(starter["kind"] as? String, "setup_mail")
        XCTAssertEqual(starter["email"] as? String, "anna@gmail.com")
        XCTAssertNil(json["text"])
        XCTAssertEqual((json["secrets"] as? [Any])?.count ?? 0, 0)
    }

    /// Calendars and contacts start from the person's words, which are their first message; no
    /// server address or user name is asked for.
    func testCalendarsAndContactsStartFromFreeText() throws {
        var form = AssistantSetupForm()
        form.kind = .calendarAndContacts
        XCTAssertNil(form.problem, "the words may stay empty")
        form.davText = "  My Nextcloud calendar  "
        let request = try XCTUnwrap(form.request(timezone: nil, clientId: "c2"))
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder.mvDefault.encode(request)) as? [String: Any])
        let starter = try XCTUnwrap(json["starter"] as? [String: Any])
        XCTAssertEqual(starter["kind"] as? String, "setup_dav")
        XCTAssertNil(starter["url"])
        XCTAssertNil(starter["username"])
        XCTAssertEqual(json["text"] as? String, "My Nextcloud calendar")
    }

    func testTheFormRefusesAnAddressTheServerWould() {
        var form = AssistantSetupForm()
        XCTAssertNotNil(form.problem)
        form.email = "anna@"
        XCTAssertNotNil(form.problem)
        XCTAssertNil(form.request(timezone: nil, clientId: "c"))
        form.email = "anna@example.org"
        XCTAssertNil(form.problem)
    }

    // MARK: - Receipts, secrets, links

    private func row(
        _ n: Int, _ sentence: String, call: String?, status: String = "ok", chip: String = "mail",
        canUndo: Bool = true
    ) -> String {
        #"""
        {"id":"\#(AssistantFixtures.uuid(n))","icon":"move","sentence":"\#(sentence)","status":"\#(status)",
        "at":"2026-12-11T10:00:00Z","can_undo":\#(canUndo),"call_id":\#(call.map { "\"\($0)\"" } ?? "null"),
        "chips":[{"kind":"\#(chip)","id":"\#(AssistantFixtures.uuid(n + 100))","label":"m\#(n)"}]}
        """#
    }

    private func rows(_ rows: [String]) throws -> [ReceiptRow] {
        try JSONDecoder.mvDefault.decode([ReceiptRow].self, from: Data("[\(rows.joined(separator: ","))]".utf8))
    }

    /// The rows one call made fold into one line in transcript order; a failed row, a row of
    /// another call and a row with no call each stay a line of their own.
    func testRowsOfOneCallFoldIntoOneLineAndAFailedRowNever() throws {
        let lines = AssistantPresentation.receiptLines(
            try rows([
                row(1, "Moved \u{201C}Deals\u{201D} to Newsletters", call: "c1"),
                row(2, "Moved \u{201C}Week 49\u{201D} to Newsletters", call: "c1"),
                row(3, "Moved \u{201C}Sale\u{201D} to Newsletters", call: "c1"),
                row(4, "Could not move \u{201C}Broken\u{201D} to Newsletters", call: "c1", status: "failed"),
                row(5, "Moved \u{201C}Invoice\u{201D} to Receipts", call: "c2"),
                row(6, "Moved \u{201C}Late\u{201D} to Receipts", call: nil),
                row(7, "Moved \u{201C}Later\u{201D} to Receipts", call: nil),
            ]))
        XCTAssertEqual(
            lines.map(\.sentence),
            [
                "Moved 3 mails to Newsletters", "Could not move \u{201C}Broken\u{201D} to Newsletters",
                "Moved \u{201C}Invoice\u{201D} to Receipts", "Moved \u{201C}Late\u{201D} to Receipts",
                "Moved \u{201C}Later\u{201D} to Receipts",
            ])
        XCTAssertEqual(lines.flatMap(\.rows).count, 7, "every row is on exactly one line")
        XCTAssertEqual(lines[0].chips.map(\.label), ["m1", "m2", "m3"])
        XCTAssertEqual(lines[0].undoable(at: Date()).count, 3, "one Undo takes back the whole call")
    }

    /// Rows of one call that share no sentence still fold, saying how many more there are.
    func testRowsOfOneCallSayingDifferentThingsFoldAsTheFirstAndACount() throws {
        let lines = AssistantPresentation.receiptLines(
            try rows([row(1, "Tagged Deals", call: "c1"), row(2, "Tagged Week 49 as Shopping", call: "c1")]))
        XCTAssertEqual(lines.map(\.sentence), ["Tagged Deals, and 1 more"])
    }

    func testARefusedSecretSaysSo() throws {
        let secret = try JSONDecoder.mvDefault.decode(
            ChatSecret.self,
            from: Data(
                #"{"name":"password","state":"refused","created_at":"2026-12-11T10:00:00Z","expires_at":"2026-12-12T10:00:00Z"}"#
                    .utf8))
        XCTAssertEqual(secret.state, .refused)
        XCTAssertEqual(AssistantPresentation.secretStateWords(secret), "Refused at sign-in")
    }

    func testAFailedStepCarriesItsReason() throws {
        let step = try JSONDecoder.mvDefault.decode(
            ActivityStep.self,
            from: Data(
                #"{"id":"s1","sentence":"Searched by meaning","state":"failed","error":"Searching by meaning isn't available"}"#
                    .utf8))
        XCTAssertEqual(step.error, "Searching by meaning isn't available")
    }

    /// Two links to one site read differently: path and query are shown, the middle of a long path
    /// giving way to its end.
    func testALinkShowsEnoughOfItsAddressToTellTwoApart() {
        func address(_ text: String) -> String { AssistantPresentation.linkAddress(URL(string: text)!) }
        XCTAssertEqual(address("https://www.example.com/"), "example.com")
        XCTAssertEqual(
            address("https://shop.example.com/orders/4411?tab=items"), "shop.example.com/orders/4411?tab=items")
        XCTAssertNotEqual(
            address("https://shop.example.com/orders/4411?tab=items"),
            address("https://shop.example.com/orders/4412?tab=items"))
        let long = address(
            "https://docs.example.com/guides/accounts/setting-up/imap-and-smtp/app-passwords/google?lang=en")
        XCTAssertLessThanOrEqual(long.count, 48)
        XCTAssertTrue(long.hasPrefix("docs.example.com/\u{2026}/"), long)
        XCTAssertTrue(long.hasSuffix("/google?lang=en"), long)
        XCTAssertEqual(address("mailto:anna@example.org"), "anna@example.org")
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
            resetsAt: ISO8601DateFormatter().date(from: "2027-01-01T00:00:00Z")!, usedEur: nil)
    }

    func testEurosAreShownAsMoneyAndAnUnpricedAmountSaysUnknown() {
        XCTAssertEqual(AssistantPresentation.euroAmount(0.42), "€0.42")
        XCTAssertEqual(AssistantPresentation.euroAmount(nil), "cost unknown")
        XCTAssertTrue(AssistantPresentation.costLine(nil, where: "on your key").contains("unknown"))
        XCTAssertEqual(
            AssistantPresentation.costLine(1.5, where: "on your key"),
            "€1.50 used this month on your key, estimated from the tokens.")
    }

    func testTheOwnKeyShowsItsLastFourAndNeverMoreThanTheServerSent() throws {
        func status(_ json: String) throws -> AssistantKeyStatus {
            try JSONDecoder.mvDefault.decode(AssistantKeyStatus.self, from: Data(json.utf8))
        }
        XCTAssertEqual(
            AssistantPresentation.ownKeyStatusLine(try status(#"{"configured":false,"hint":null,"used_eur":null}"#)),
            "No key of your own")
        XCTAssertEqual(
            AssistantPresentation.ownKeyStatusLine(try status(#"{"configured":true,"hint":"wxyz","used_eur":0}"#)),
            "Your key ending …wxyz")
        XCTAssertEqual(
            AssistantPresentation.ownKeyStatusLine(try status(#"{"configured":true,"hint":null,"used_eur":null}"#)),
            "Your key, which can no longer be read")
    }

    /// A key stored on a server whose assistant uses another provider is kept but does not pay: the
    /// allowance shows, and the wording says why no key can be added. A server that does not say
    /// is Anthropic-only.
    func testAStoredKeyOnlyPaysWhereTheServerUsesIt() throws {
        func status(_ json: String) throws -> AssistantKeyStatus {
            try JSONDecoder.mvDefault.decode(AssistantKeyStatus.self, from: Data(json.utf8))
        }
        XCTAssertTrue(
            AssistantPresentation.ownKeyPays(
                try status(#"{"configured":true,"hint":"wxyz","used_eur":0,"applies":true}"#)))
        XCTAssertFalse(
            AssistantPresentation.ownKeyPays(
                try status(#"{"configured":true,"hint":"wxyz","used_eur":0,"applies":false}"#)))
        XCTAssertTrue(
            AssistantPresentation.ownKeyPays(try status(#"{"configured":true,"hint":"wxyz","used_eur":0}"#)))
        let line = AssistantPresentation.ownKeyNotUsedLine(provider: "OpenAI", stored: true)
        XCTAssertTrue(line.contains("OpenAI") && line.contains("remove it"))
        XCTAssertFalse(AssistantPresentation.ownKeyNotUsedLine(provider: nil, stored: false).contains("remove"))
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
