import XCTest

@testable import MailVerdictKit

final class DiffRowTests: XCTestCase {

    func testAProposedRuleDecodesItsDiffAndDefaultsItWhenAbsent() throws {
        let json = Data(
            """
            {"change": "changed", "stage_id": "s", "name": "File", "text_before": "a", "text_after": "b",
             "diff": [{"op": "gap", "segments": [], "skipped": 4},
                      {"op": "added", "segments": [{"text": "b", "changed": true}]}]}
            """.utf8)
        let change = try JSONDecoder.mvDefault.decode(RuleProposalRule.self, from: json)
        XCTAssertEqual(change.diff.map(\.op), ["gap", "added"])
        XCTAssertEqual(change.diff[0].gapLabel, "⋯ 4 unchanged lines")
        XCTAssertEqual(change.diff[1].skipped, 0)

        let moved = Data(#"{"change": "moved", "stage_id": "s", "name": "File", "sentence_after": "a"}"#.utf8)
        XCTAssertEqual(try JSONDecoder.mvDefault.decode(RuleProposalRule.self, from: moved).diff, [])
    }

    func testAGapOfOneLineIsSingular() {
        XCTAssertEqual(DiffRow(op: "gap", segments: [], skipped: 1).gapLabel, "⋯ 1 unchanged line")
    }
}
