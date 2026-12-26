import Foundation
import XCTest

@testable import MailVerdictKit

/// A body nested deeper than the HTML parser accepts still shows, and still opens in the composer.
final class DeeplyNestedBodyTests: XCTestCase {

    private func nested(_ open: String, _ close: String, times: Int = 700) -> String {
        "<p>first</p>" + String(repeating: open, count: times)
            + #"<a href="https://example.com/?a=1">deep</a><img src="cid:1" onerror="x()"><script>hidden()</script>"#
            + String(repeating: close, count: times) + "<p>last</p>"
    }

    func testAMessageKeepsItsContentInOrder() throws {
        let bodies = [
            nested("<div>", "</div>"),
            nested("<blockquote type=\"cite\">", "</blockquote>"),
            nested("<table width='1>0'><tr><td><p>", "</p></td></tr></table>"),
            nested("<div><b><!-- <div> -->", "</b></div>"),
            nested("<font color=red>", ""),
            nested("<ul><li>", "</li></ul>"),
        ]
        for body in bodies {
            let shown = MessageHTMLSanitizer.sanitize(body)
            let first = try XCTUnwrap(shown.range(of: "first"), String(body.prefix(60)))
            let link = try XCTUnwrap(shown.range(of: #"<a href="https://example.com/?a=1">deep</a>"#))
            let image = try XCTUnwrap(shown.range(of: #"<img src="cid:1">"#))
            let last = try XCTUnwrap(shown.range(of: "last"))
            XCTAssertFalse(shown.contains("hidden"))
            XCTAssertLessThan(first.lowerBound, link.lowerBound)
            XCTAssertLessThan(link.lowerBound, image.lowerBound)
            XCTAssertLessThan(image.lowerBound, last.lowerBound)
        }
    }

    func testADraftKeepsItsTextAndItsQuote() throws {
        let draft =
            #"<p>my reply</p><div class="gmail_quote"><blockquote>"# + nested("<div>", "</div>")
            + "</blockquote></div>"
        let split = ComposeQuoteSplitter.split(draft)
        XCTAssertTrue(split.body.contains("my reply"))
        XCTAssertFalse(split.body.contains("deep"))
        XCTAssertTrue(try XCTUnwrap(split.quote).html.contains("deep"))

        let document = ComposeHTMLParser.parse(nested("<div>", "</div>")).document
        XCTAssertFalse(document.blocks.isEmpty)
    }
}
