import XCTest

@testable import MailVerdictKit

final class EmailStylesTests: XCTestCase {

    /// The reader's chrome (subject, sender, date) already tracks Dynamic Type through the
    /// `-apple-system-*` font keywords (`ConversationDocumentBuilder`'s own stylesheet). A message
    /// body that inherits a fixed pixel `:host` font-size instead never grows with it, so a large
    /// text size user gets native-looking chrome around a body stuck at the default.
    func testHostFontSizeIsNotAFixedPixelValue() throws {
        for drawing in Self.drawings {
            let host = try hostRule(in: EmailStyles.css(for: drawing))
            XCTAssertNil(
                host.range(of: #"font-size\s*:\s*\d"#, options: .regularExpression),
                "\(drawing): :host sets a fixed-size font-size, which never scales with Dynamic Type")
        }
    }

    /// The page behind the messages and the canvas under an adaptive message are one pair of
    /// colours, so a message in the dark theme is not a lighter band on its page.
    func testPageAndAdaptiveMessageShareTheCanvas() throws {
        let pair = "light-dark(\(EmailStyles.canvasLight), \(EmailStyles.canvasDark))"
        XCTAssertTrue(ConversationDocumentBuilder.chromeCSS.contains("--bg: \(pair)"))
        let host = try hostRule(in: EmailStyles.css(for: .adaptive(flow: .dark)))
        XCTAssertTrue(host.contains("background: \(pair)"))
    }

    private static let drawings: [MessageBodyDrawing] = [
        .canvas(.light), .canvas(.dark), .adaptive(flow: .light), .adaptive(flow: .dark),
    ]

    /// An adaptive body takes its scheme from `--mv-flow` on the host and brings its own text and
    /// link colours: a fixed colour here would beat the server's `light-dark()` pairs.
    func testAnAdaptiveBodyFollowsItsFlowAndLeavesColoursToTheServer() throws {
        let css = EmailStyles.css(for: .adaptive(flow: .dark))
        let host = try hostRule(in: css)
        XCTAssertTrue(host.contains("color-scheme: var(--mv-flow, light)"), host)
        XCTAssertTrue(host.contains("background: light-dark(#ffffff, #09090b)"), host)
        XCTAssertFalse(host.contains("color: #"), host)
        XCTAssertNil(css.range(of: #"(?m)^\s*a \{"#, options: .regularExpression), "a link colour rule")
    }

    /// The same stylesheet for either flow: switching scheme is the host's variable, never a new
    /// stylesheet.
    func testAnAdaptiveStylesheetDoesNotDependOnTheFlow() {
        XCTAssertEqual(EmailStyles.css(for: .adaptive(flow: .dark)), EmailStyles.css(for: .adaptive(flow: .light)))
    }

    private func hostRule(in css: String) throws -> String {
        let start = try XCTUnwrap(css.range(of: ":host {"), "no :host rule in the stylesheet")
        let end = try XCTUnwrap(
            css.range(of: "}", range: start.upperBound..<css.endIndex), "unterminated :host rule")
        return String(css[start.upperBound..<end.lowerBound])
    }
}
