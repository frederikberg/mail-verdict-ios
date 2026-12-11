import XCTest

@testable import MailVerdictKit

/// The assistant's text is a model's, steerable by a mail it read: these pin what it can never
/// make the app do, and that ordinary formatting still reads as meant.
final class AssistantMarkdownTests: XCTestCase {

    private func runs(_ text: String, chips: [String] = []) -> [AssistantMarkdown.Run] {
        AssistantMarkdown.parse(text, chipLabels: chips).flatMap { block -> [AssistantMarkdown.Run] in
            switch block {
            case .paragraph(let runs): return runs
            case .list(_, _, let items): return items.flatMap { $0 }
            case .code: return []
            }
        }
    }

    func testAnImageLoadsNothingAndLinksNowhere() {
        let result = runs("Look ![the invoice](https://tracker.example/pixel.png?mail=4411) here")
        XCTAssertEqual(result.map(\.text).joined(), "Look the invoice here")
        XCTAssertTrue(result.allSatisfy { $0.link == nil })
    }

    func testOnlyWebAndMailLinksSurvive() {
        let text =
            "[a](javascript:alert(1)) [b](file:///etc/passwd) [c](https://example.org/x) [d](mailto:x@y.z) [e](mvchip://1)"
        let linked = runs(text).compactMap(\.link).map(\.absoluteString)
        XCTAssertEqual(linked, ["https://example.org/x", "mailto:x@y.z"])
        XCTAssertTrue(runs(text).map(\.text).joined().contains("a"), "a refused link keeps its words")
    }

    func testHTMLIsText() {
        XCTAssertEqual(
            runs("<img src=x onerror=y> <b>bold</b>").map(\.text).joined(), "<img src=x onerror=y> <b>bold</b>")
    }

    func testChipMarkersStandForTheirChipAndAMarkerWithoutAChipDisappears() {
        let result = runs("Moved [[chip:0]] and [[chip:7]] to [[chip:1]].", chips: ["Invoice 4411", "Receipts"])
        XCTAssertEqual(result.map(\.text).joined(), "Moved Invoice 4411 and  to Receipts.")
        XCTAssertEqual(result.compactMap(\.chip), [0, 1])
        XCTAssertEqual(
            AssistantMarkdown.chipIndices(AssistantMarkdown.parse("[[chip:1]]", chipLabels: ["a", "b"])), [1])
    }

    func testEmphasisCodeAndLists() {
        let blocks = AssistantMarkdown.parse(
            "**Two** things, *soon*, see `ref_42`:\n\n- first\n- second with snake_case_name\n\n1. one\n2. two")
        XCTAssertEqual(blocks.count, 3)
        guard case .paragraph(let lead) = blocks[0] else { return XCTFail("\(blocks[0])") }
        XCTAssertEqual(lead.first { $0.bold }?.text, "Two")
        XCTAssertEqual(lead.first { $0.italic }?.text, "soon")
        XCTAssertEqual(lead.first { $0.code }?.text, "ref_42")
        guard case .list(false, _, let bullets) = blocks[1] else { return XCTFail("\(blocks[1])") }
        XCTAssertEqual(bullets.map { $0.map(\.text).joined() }, ["first", "second with snake_case_name"])
        guard case .list(true, 1, let numbered) = blocks[2] else { return XCTFail("\(blocks[2])") }
        XCTAssertEqual(numbered.count, 2)
    }

    func testAnUnclosedMarkerStaysAsWritten() {
        XCTAssertEqual(runs("5 * 3 = 15 and a_b").map(\.text).joined(), "5 * 3 = 15 and a_b")
        XCTAssertEqual(runs("**open").map(\.text).joined(), "**open")
    }

    func testAFenceKeepsItsLinesUnparsed() {
        let blocks = AssistantMarkdown.parse("```\n**not bold** [x](https://a.b)\n```")
        XCTAssertEqual(blocks, [.code("**not bold** [x](https://a.b)")])
    }
}
