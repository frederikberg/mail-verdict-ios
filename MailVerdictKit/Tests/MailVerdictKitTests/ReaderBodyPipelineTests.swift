import XCTest

@testable import MailVerdictKit

final class ReaderBodyPipelineTests: XCTestCase {

    // MARK: Sanitizer

    func testScriptAndTemplateLeaveWithTheirContent() {
        let out = MessageHTMLSanitizer.sanitize(
            #"<p>kept</p><script>alert(1)</script><template><p>hidden</p></template>"#)
        XCTAssertTrue(out.contains("kept"))
        XCTAssertFalse(out.contains("alert"))
        XCTAssertFalse(out.contains("hidden"))
        XCTAssertFalse(out.lowercased().contains("template"))
    }

    /// A body sits inside a declarative shadow root's `<template>`; a literal end tag reaching the
    /// page would close it early and let the rest of the message out into the chrome.
    func testStrayTemplateEndTagCannotLeaveTheShadowRoot() {
        let out = MessageHTMLSanitizer.sanitize(#"<p>a</template><b>b</b></p><div>&lt;/template&gt;</div>"#)
        XCTAssertFalse(out.contains("</template>"), out)
        XCTAssertTrue(out.contains("&lt;/template&gt;"), out)
    }

    func testUnknownElementIsUnwrappedKeepingItsText() {
        XCTAssertEqual(MessageHTMLSanitizer.sanitize("<blink>hello</blink>"), "hello")
    }

    func testEventHandlersAndScriptURLsAreDropped() {
        let out = MessageHTMLSanitizer.sanitize(
            #"<a href="javascript:alert(1)" onclick="x()">t</a><img src="https://a.example/x.png" onerror="y()">"#)
        XCTAssertFalse(out.contains("javascript"))
        XCTAssertFalse(out.contains("onclick"))
        XCTAssertFalse(out.contains("onerror"))
        XCTAssertTrue(out.contains(#"src="https://a.example/x.png""#))
    }

    /// An element carrying a single attribute is the shape SwiftSoup's own serializer re-emits
    /// from its source text after the attribute was changed; the writer must never let it through.
    func testALoneDangerousAttributeIsDropped() {
        XCTAssertEqual(MessageHTMLSanitizer.sanitize(#"<img src="javascript:alert(1)">"#), "<img>")
        XCTAssertEqual(MessageHTMLSanitizer.sanitize(#"<p onclick="x()">t</p>"#), "<p>t</p>")
    }

    func testSchemeHiddenBehindWhitespaceIsStillDropped() {
        XCTAssertEqual(MessageHTMLSanitizer.sanitize("<a href=\"java\tscript:alert(1)\">t</a>"), "<a>t</a>")
    }

    func testDataURIsAreAllowedOnImagesOnly() {
        XCTAssertTrue(
            MessageHTMLSanitizer.sanitize(#"<img src="data:image/png;base64,AAAA">"#).contains("data:image/png"))
        XCTAssertFalse(MessageHTMLSanitizer.sanitize(#"<a href="data:text/html,hi">t</a>"#).contains("data:"))
    }

    /// A template's own dark-mode stylesheet often comes before any visible markup — the reason
    /// the web passes `FORCE_BODY`.
    func testLeadingStyleBlockIsKept() {
        XCTAssertTrue(
            MessageHTMLSanitizer.sanitize(#"<style>.a{color:red}</style><p class="a">x</p>"#).hasPrefix("<style>"))
    }

    func testAttributeValueThatCouldEndARawTextElementIsDropped() {
        XCTAssertFalse(MessageHTMLSanitizer.sanitize(#"<p title="</style><b>x</b>">t</p>"#).contains("title"))
    }

    // MARK: Quote collapsing

    func testOnlyTheFirstReplyQuoteIsCollapsed() {
        let out = QuoteCollapser.collapse(
            #"<p>top</p><blockquote type="cite">one<blockquote type="cite">nested</blockquote></blockquote><blockquote type="cite">two</blockquote>"#
        )
        XCTAssertEqual(out.components(separatedBy: "<details").count - 1, 1)
        XCTAssertTrue(out.hasPrefix("<p>top</p><details"))
        XCTAssertTrue(out.hasSuffix(#"</details><blockquote type="cite">two</blockquote>"#))
    }

    func testClassOnAnAncestorMarksAReplyQuote() {
        XCTAssertTrue(
            QuoteCollapser.collapse(#"<div class="gmail_quote"><div><blockquote>q</blockquote></div></div>"#)
                .contains("<details"))
    }

    func testAnOrdinaryQuotationStaysVisible() {
        XCTAssertFalse(QuoteCollapser.collapse("<blockquote>pull quote</blockquote>").contains("<details"))
    }

    // MARK: Colour-scheme queries

    func testColorSchemeQueriesAnswerToTheCanvas() {
        let css = "@media screen and (prefers-color-scheme: dark) { a {} } @media (prefers-color-scheme:light) { b {} }"
        XCTAssertEqual(
            ColorSchemeQueryAligner.align(css, canvas: .dark),
            "@media screen and (min-width: 0px) { a {} } @media (max-width: 0px) { b {} }")
        XCTAssertEqual(
            ColorSchemeQueryAligner.align(css, canvas: .light),
            "@media screen and (max-width: 0px) { a {} } @media (min-width: 0px) { b {} }")
    }

    func testStyleMediaAttributeIsAlignedToo() {
        let rendering = MessageBodyRenderer.render(
            bodyHTML: #"<style media="(prefers-color-scheme: dark)">p{color:#fff}</style><p>x</p>"#, bodyText: nil,
            appearance: .plain, scheme: .dark, theme: .dark)
        XCTAssertTrue(rendering.shadowContent.contains(#"media="(max-width: 0px)""#))
    }

    // MARK: Plain text

    func testALinkCannotCloseItsOwnAttribute() {
        let out = PlainTextLinkifier.render(#"see http://evil.example/"onmouseover="alert(1) now"#)
        XCTAssertTrue(out.contains(#"href="http://evil.example/""#))
        XCTAssertTrue(out.contains("&quot;onmouseover=&quot;"))
        XCTAssertFalse(out.contains(#""onmouseover"#))
    }

    func testPlainTextMarkupIsEscaped() {
        XCTAssertTrue(PlainTextLinkifier.render("<b>hi</b>").contains("&lt;b&gt;hi&lt;/b&gt;"))
    }

    // MARK: Renderer

    func testInlineImagesPointAtTheReaderScheme() {
        let message = UUID()
        let attachment = UUID()
        XCTAssertNotNil(
            MessageBodyRenderer.rewrittenAttachmentURL("/api/messages/\(message)/attachments/\(attachment)"),
            "path helper")
        let rendering = MessageBodyRenderer.render(
            bodyHTML: #"<p><img src="/api/messages/\#(message)/attachments/\#(attachment)"></p>"#, bodyText: nil,
            appearance: .adaptive, scheme: .light, theme: .light)
        XCTAssertTrue(
            rendering.shadowContent.contains(
                "mv-attachment://\(message.uuidString.lowercased())/\(attachment.uuidString.lowercased())"),
            rendering.shadowContent.components(separatedBy: "</style>").last ?? "")
    }

    func testPlainTextFollowsTheTheme() {
        let rendering = MessageBodyRenderer.render(
            bodyHTML: nil, bodyText: "hi", appearance: nil, scheme: .light, theme: .dark)
        XCTAssertEqual(rendering.drawing, .canvas(.dark))
    }

    // MARK: Appearance

    /// A body as written is drawn on white in either theme, with the sender's dark rules answered
    /// for white: the page follows the app theme, so in the dark theme they would switch on over
    /// a white canvas. It is the path an older server, a saved page, or a body the server could not
    /// adapt takes, and it must always be readable.
    func testABodyAsWrittenIsDrawnOnWhiteWithItsDarkRulesOff() {
        let html = "<style>@media (prefers-color-scheme: dark) { p { color: #fff } }</style><p>x</p>"
        for appearance in [MVBodyAppearance.plain, nil] {
            let rendering = MessageBodyRenderer.render(
                bodyHTML: html, bodyText: nil, appearance: appearance, scheme: .dark, theme: .dark)
            XCTAssertEqual(rendering.drawing, .canvas(.light), "\(String(describing: appearance))")
            XCTAssertTrue(rendering.shadowContent.contains("@media (max-width: 0px)"), rendering.shadowContent)
            XCTAssertTrue(rendering.shadowContent.contains("background: #ffffff"))
        }
    }

    /// An adaptive body is drawn in the scheme it is given and its markup is not rewritten for one.
    func testAnAdaptiveBodyFollowsTheSchemeItIsGiven() {
        let html = #"<div class="mv-root"><p style="--mv-c:light-dark(#000000,#f4f4f4);color:var(--mv-c)">x</p></div>"#
        let dark = MessageBodyRenderer.render(
            bodyHTML: html, bodyText: nil, appearance: .adaptive, scheme: .dark, theme: .light)
        XCTAssertEqual(dark.drawing, .adaptive(flow: .dark))
        XCTAssertTrue(dark.shadowContent.contains("color-scheme: var(--mv-flow, light)"))
        XCTAssertTrue(dark.shadowContent.contains(#"style="--mv-c:light-dark(#000000,#f4f4f4);color:var(--mv-c)""#))
        let light = MessageBodyRenderer.render(
            bodyHTML: html, bodyText: nil, appearance: .adaptive, scheme: .light, theme: .dark)
        XCTAssertEqual(light.drawing, .adaptive(flow: .light))
        XCTAssertEqual(light.shadowContent, dark.shadowContent, "the scheme is the host's variable, not the markup")
    }

    /// Every fixture body the server adapted keeps everything its two drawings depend on through
    /// the reader's own sanitizer: every colour pair, the classes the server's stylesheet selects,
    /// and the legacy colour attributes its zero-specificity rules match.
    func testEveryAdaptedFixtureBodySurvivesTheReadersSanitizer() throws {
        XCTAssertEqual(AppearanceFixtures.all.count, 18, "the vendored fixture corpus did not decode")
        for fixture in AppearanceFixtures.all {
            let shadow = MessageBodyRenderer.render(
                bodyHTML: fixture.bodyHtml, bodyText: nil, appearance: .adaptive, scheme: .dark, theme: .dark
            ).shadowContent
            // The reader's own stylesheet comes first; the rest is the body as written out.
            let out = String(shadow[try XCTUnwrap(shadow.range(of: "</style>")).upperBound...])
            for token in ["light-dark(", "color-scheme:var(--mv-", "--mv-c:", #"class="mv-root"#, #"class="mv-body"#] {
                XCTAssertEqual(
                    Self.count(token, in: out), Self.count(token, in: fixture.bodyHtml), "\(fixture.name): \(token)")
            }
            for match in Self.matches(#"bgcolor="[^"]*""#, in: fixture.bodyHtml) {
                XCTAssertTrue(out.contains(match), "\(fixture.name) lost \(match)")
            }
            XCTAssertNil(
                out.range(of: "prefers-color-scheme", options: .caseInsensitive), "\(fixture.name) kept a scheme query")
        }
    }

    private static func count(_ token: String, in text: String) -> Int {
        text.components(separatedBy: token).count - 1
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map {
            ns.substring(with: $0.range)
        }
    }
}
