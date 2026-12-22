import Foundation

/// The stylesheet injected into every message body's shadow root — `getEmailStyles` in
/// `email-renderer.tsx`, whose comments explain each rule. Differences from the web are only
/// where the reader works without page script: the quote toggle is a `<details>` summary
/// (`QuoteCollapser`), find paints through the Custom Highlight API (`reader.js`), with the web's
/// `<mark>` classes kept for the fallback path, and the base text size is the `-apple-system-body`
/// keyword rather than a fixed pixel value, since this reader only ever runs on Apple platforms —
/// the same mechanism `ConversationDocumentBuilder`'s chrome stylesheet already uses, which is
/// what keeps the body's size tied to Dynamic Type, live, the way the header around it already is.
public enum EmailStyles {

    /// The canvas a message is drawn on, in the light and dark theme. The reader's page, behind
    /// and around every message, is this same colour (`MVPalette.readerCanvas`), so a message
    /// never shows as a band against its page.
    public static let canvasLight = "#ffffff"
    public static let canvasDark = "#09090b"

    public static func css(for drawing: MessageBodyDrawing) -> String {
        // A colour pair resolved by the scheme of wherever it sits, for an adaptive body; a fixed
        // colour for a body drawn on one canvas.
        func pick(_ light: String, _ dark: String) -> String {
            switch drawing {
            case .adaptive: return "light-dark(\(light), \(dark))"
            case .canvas(.dark): return dark
            case .canvas(.light): return light
            }
        }
        let isAdaptive = drawing.isAdaptive
        // An adaptive body brings its own default colours and takes its scheme from `--mv-flow`,
        // which `ConversationDocumentBuilder.bodyHost` sets on the host element itself.
        let hostColours =
            isAdaptive
            ? """
            color-scheme: var(--mv-flow, light);
              background: \(pick(canvasLight, canvasDark));
            """
            : """
            color: \(pick("#18181b", "#e4e4e7"));
              background: \(pick(canvasLight, canvasDark));
            """
        // In an adaptive body these come from the server's own stylesheet, which a rule here would
        // override.
        let contentColours =
            isAdaptive
            ? ""
            : """
            a {
              color: \(pick("#2563eb", "#60a5fa"));
            }
            blockquote {
              border-left-color: \(pick("#d4d4d8", "#3f3f46"));
              color: \(pick("#71717a", "#a1a1aa"));
            }
            pre {
              background: \(pick("#f4f4f5", "#18181b"));
            }
            hr {
              border-top-color: \(pick("#e4e4e7", "#27272a"));
            }

            """
        return """
            :host {
              display: block;
              contain: layout paint;
              font: -apple-system-body;
              line-height: 1.6;
              word-wrap: break-word;
              overflow-wrap: break-word;
              \(hostColours)
            }
            img {
              max-width: 100%;
              max-height: 70vh;
              height: auto;
              object-fit: contain;
            }
            table {
              max-width: 100%;
              border-collapse: collapse;
            }
            td, th {
              padding: 4px 8px;
            }
            blockquote {
              border-left-width: 3px;
              border-left-style: solid;
              margin: 0.5em 0;
              padding: 0.25em 1em;
            }
            pre {
              padding: 8px 12px;
              border-radius: 4px;
              overflow-x: auto;
              font-size: 13px;
            }
            hr {
              border-style: none;
              border-top-style: solid;
              border-top-width: 1px;
              margin: 1em 0;
            }
            \(contentColours)details.mv-quote > summary {
              list-style: none;
              display: inline-flex;
              align-items: center;
              justify-content: center;
              min-width: 2.75em;
              padding: 0.2em 0.9em;
              border-radius: 999px;
              font-size: 0.8rem;
              letter-spacing: 0.05em;
              background: \(pick("#e4e4e7", "#3f3f46"));
              color: \(pick("#3f3f46", "#e4e4e7"));
              margin: 0.4em 0;
            }
            details.mv-quote > summary::-webkit-details-marker { display: none; }
            details.mv-quote[open] .mv-quote-show,
            details.mv-quote:not([open]) .mv-quote-hide { display: none; }
            .mv-sr-only {
              position: absolute;
              width: 1px;
              height: 1px;
              overflow: hidden;
              clip: rect(0, 0, 0, 0);
              white-space: nowrap;
            }
            ::highlight(mv-find), mark.search-match {
              background-color: \(pick("#fef08a", "#78350f"));
              color: inherit;
            }
            ::highlight(mv-find-active), mark.search-match-active {
              background-color: #f97316;
              color: #1c1917;
            }
            """
    }
}
