import XCTest

@testable import MailVerdictKit

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// The rules screen's logic: a rule read as a sentence, grouped, moved within its group without
/// disturbing the others, and written back to the server without losing any rule.
@MainActor
final class MVRulesTests: XCTestCase {

    override func tearDown() {
        MVStubURLProtocol.reset()
        super.tearDown()
    }

    // MARK: - Fixtures

    private func stage(_ json: String) -> StageOut {
        try! JSONDecoder.mvDefault.decode(StageOut.self, from: Data(json.utf8))
    }

    private let newsletter = """
        {"stage_id":"news","type":"match","name":"Newsletters","enabled":true,"halt":true,
         "config":{"when":{"all":[{"sender_domain":"shop.example"},{"subject_contains":"sale"}]},
                   "effects":[{"move":{"special_use":"archive"}},{"set_flags":{"seen":true}}]}}
        """
    private let purge = """
        {"stage_id":"purge","type":"match","name":"Purge","enabled":true,"halt":false,
         "config":{"when":{"size_gt":5242880},"effects":[{"expunge":{}}]}}
        """
    private let forward = """
        {"stage_id":"fwd","type":"match","name":"Forward","enabled":false,"halt":false,
         "accounts":["00000000-0000-0000-0000-0000000000a1"],
         "config":{"when":{},"effects":[{"webhook":{"name":"Slack"}}]}}
        """
    private let classify = """
        {"stage_id":"spam","type":"classify","name":"Spam","enabled":true,"halt":false,"config":{}}
        """
    private let tagged = """
        {"stage_id":"tag","type":"match","name":"Tag","enabled":true,"halt":false,
         "config":{"when":{"verdict_is":"spam"},"effects":[{"set_flags":{"seen":true,"flagged":true}}]}}
        """

    // MARK: - Sentences

    func testARuleReadsAsOneSentenceWithItsBadges() async {
        let summary = MVRuleSummaries.describe(stage(newsletter))
        XCTAssertEqual(
            summary.plain, "sender domain shop.example and subject contains sale → move to Archive, mark read")
        XCTAssertTrue(summary.stop)
        XCTAssertFalse(summary.permanent)
        XCTAssertEqual(summary.whenParts.filter(\.strong).map(\.text), ["shop.example", "sale"])

        let removal = MVRuleSummaries.describe(stage(purge))
        XCTAssertEqual(removal.plain, "larger than 5 MB → delete permanently")
        XCTAssertTrue(removal.permanent)
    }

    func testAnUnknownKeyIsShownByItsNameRatherThanDropped() async {
        let odd = stage(
            """
            {"stage_id":"x","type":"match","name":"Odd","enabled":true,"halt":false,
             "config":{"when":{"from_the_future":1},"effects":[{"teleport":{}}]}}
            """)
        XCTAssertEqual(MVRuleSummaries.describe(odd).plain, "from_the_future → teleport")
        XCTAssertEqual(
            MVRuleSummaries.describe(
                stage(#"{"stage_id":"y","type":"warp","name":"W","enabled":true,"halt":false,"config":{}}"#)
            ).plain, "A “warp” step")
    }

    func testAConditionTooLongForALineCollapsesToACount() async {
        let long = stage(
            """
            {"stage_id":"l","type":"match","name":"Long","enabled":true,"halt":false,
             "config":{"when":{"any":[{"sender_match":"first.person.with.a.long.name@example.com"},
               {"sender_match":"second.person.with.a.long.name@example.com"},{"sender_match":"third.person@example.com"}]},
              "effects":[{"trash":{}}]}}
            """)
        XCTAssertEqual(MVRuleSummaries.describe(long).whenParts.map(\.text), ["any of 3 conditions"])
    }

    func testRulesAreGroupedByWhatTheyDo() async {
        XCTAssertEqual(MVRuleSummaries.group(stage(classify)), .spam)
        XCTAssertEqual(MVRuleSummaries.group(stage(tagged)), .spam)
        XCTAssertEqual(MVRuleSummaries.group(stage(forward)), .forwarding)
        XCTAssertEqual(MVRuleSummaries.group(stage(newsletter)), .filing)
    }

    // MARK: - Order

    func testAMoveInsideAGroupLeavesEveryOtherRuleInItsSlot() async {
        let order = ["a1", "x", "a2", "y", "a3"]
        let moved = MVRuleOrder.moveWithinGroup(order: order, groupIds: ["a1", "a2", "a3"], id: "a3", direction: -1)
        XCTAssertEqual(moved, ["a1", "x", "a3", "y", "a2"])
        XCTAssertEqual(
            MVRuleOrder.moveWithinGroup(order: order, groupIds: ["a1", "a2", "a3"], id: "a1", direction: -1), order)
    }

    func testAFilteredListCannotBeReordered() async throws {
        let document = PipelineDocumentOut(
            enabled: true, revision: 3, stages: [stage(newsletter), stage(purge)])
        let rows = { (filter: String) in
            MVRulesView.build(
                document: document, health: nil, folderNames: [:], order: ["news", "purge"], accounts: [],
                filter: filter
            ).groups.flatMap(\.rows)
        }
        XCTAssertTrue(try XCTUnwrap(rows("").first { $0.id == "purge" }).canMoveUp)
        let filtered = rows("delete permanently")
        XCTAssertEqual(filtered.map(\.id), ["purge"])
        XCTAssertFalse(filtered[0].canMoveUp)
    }

    // MARK: - Store

    private func makeStore() -> MVRulesStore {
        let factory = try! MVRequestFactory(
            baseURL: "https://stub.example.com", deviceName: "Test iPhone", authProvider: { .none })
        return MVRulesStore(
            apiClient: MVApiClient(requestFactory: factory, urlSession: MVStubURLProtocol.makeSession()))
    }

    private func document(enabled: Bool = true, revision: Int, stages: [String]) -> String {
        """
        {"revision":\(revision),"enabled":\(enabled),"stages":[\(stages.joined(separator: ","))],"warnings":[]}
        """
    }

    private func stub(_ path: String, status: Int = 200, _ body: String) {
        MVStubURLProtocol.stubsByPath[path] = .init(
            statusCode: status, headers: ["Content-Type": "application/json"], body: Data(body.utf8))
    }

    private func stubLoad(stages: [String], revision: Int = 5) {
        stub("/api/pipeline", document(revision: revision, stages: stages))
        stub("/api/pipeline/health", "[]")
        stub("/api/accounts", "[]")
    }

    func testPausingSendsEveryRuleBackSoNoServerReadingCanEmptyTheList() async throws {
        stubLoad(stages: [newsletter, forward, classify])
        let store = makeStore()
        await store.load()

        stub("/api/pipeline", document(enabled: false, revision: 6, stages: [newsletter, forward, classify]))
        let outcome = await store.setPaused(true)

        XCTAssertEqual(outcome, .done)
        let put = try XCTUnwrap(MVStubURLProtocol.capturedRequests.last { $0.httpMethod == "PUT" })
        let sent = try JSONSerialization.jsonObject(with: put.assistantBody()) as? [String: Any]
        XCTAssertEqual(sent?["enabled"] as? Bool, false)
        XCTAssertEqual(sent?["base_revision"] as? Int, 5)
        XCTAssertEqual(
            (sent?["stages"] as? [[String: Any]])?.map { $0["stage_id"] as? String }, ["news", "fwd", "spam"])
        XCTAssertEqual(store.view()?.paused, true)
    }

    func testARefusedReorderShowsTheServersOrderAgain() async {
        stubLoad(stages: [newsletter, purge])
        let store = makeStore()
        await store.load()

        stub("/api/pipeline/stages/reorder", status: 400, #"{"detail":"not a permutation"}"#)
        let outcome = await store.move(stageId: "purge", direction: -1, members: ["news", "purge"])

        XCTAssertEqual(outcome, .failed("not a permutation"))
        XCTAssertEqual(store.order, ["news", "purge"])
    }

    func testAClashReloadsTheListAndSaysSo() async {
        stubLoad(stages: [newsletter, purge])
        let store = makeStore()
        await store.load()

        stub("/api/pipeline/stages/reorder", status: 409, #"{"detail":"base_revision 5 is stale"}"#)
        stub("/api/pipeline", document(revision: 6, stages: [purge]))
        let outcome = await store.move(stageId: "purge", direction: -1, members: ["news", "purge"])

        XCTAssertEqual(outcome, .conflict)
        XCTAssertEqual(store.order, ["purge"])
        XCTAssertEqual(store.notice, "Your rules changed meanwhile — reloaded.")
    }
}
