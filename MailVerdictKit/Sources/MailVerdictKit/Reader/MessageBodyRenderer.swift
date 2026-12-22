import Foundation

/// How a body's shadow root draws it.
public enum MessageBodyDrawing: Sendable, Equatable {
    /// On one fixed canvas: a body as written always on white, plain text with the theme.
    case canvas(MVCanvas)
    /// An adaptive body in the scheme `flow` names: what `--mv-flow` is set to on its host.
    case adaptive(flow: MVCanvas)

    public var isAdaptive: Bool {
        if case .adaptive = self { return true }
        return false
    }

    /// The scheme the body shows in.
    public var scheme: MVCanvas {
        switch self {
        case .canvas(let canvas): return canvas
        case .adaptive(let flow): return flow
        }
    }
}

/// One message body, ready for its shadow root.
public struct MessageBodyRendering: Sendable, Equatable {
    public let drawing: MessageBodyDrawing
    /// The shadow root's whole content: the body's stylesheet, then the message.
    public let shadowContent: String
}

/// The body pipeline — port of `EmailRenderer`'s render effect in `email-renderer.tsx`: sanitize,
/// collapse the reply quote, point attachment URLs at the reader's own scheme. An adaptive body
/// (`MVBodyAppearance.adaptive`) carries its own colours for both schemes and follows `--mv-flow`;
/// a body as written is drawn on white, with its own colour-scheme queries answered for white,
/// since the page's own scheme is the app theme's. Plain text is escaped and linkified instead,
/// and follows the theme.
public enum MessageBodyRenderer {

    public static let attachmentScheme = "mv-attachment"

    /// The backend rewrites a `cid:` image to this same-origin path (`_rewrite_cid_references`
    /// in `api/mails.py`). A web view cannot attach a credential to a subresource request, so
    /// the reader serves these through a scheme handler instead.
    private static let attachmentPathPattern =
        #"^/api/messages/([0-9a-fA-F-]{36})/attachments/([0-9a-fA-F-]{36})$"#

    /// `scheme` is what an adaptive body shows in: the reader's choice for the message, else the
    /// theme's (`ReaderSession.themeScheme`). `theme` is the app's own, which plain text follows.
    public static func render(
        bodyHTML: String?, bodyText: String?, appearance: MVBodyAppearance?, scheme: MVCanvas, theme: MVCanvas
    ) -> MessageBodyRendering {
        if let bodyHTML, !bodyHTML.isEmpty {
            let adaptive = appearance == .adaptive
            let drawing: MessageBodyDrawing = adaptive ? .adaptive(flow: scheme) : .canvas(.light)
            let markup = MessageMarkupWriter.write(
                bodyHTML,
                options: MessageMarkupOptions(
                    collapsesReplyQuote: true, alignsColorSchemeTo: adaptive ? nil : .light,
                    rewritesAttachmentURLs: true))
            return MessageBodyRendering(drawing: drawing, shadowContent: styleTag(drawing) + markup)
        }
        let content: String
        if let bodyText, !bodyText.isEmpty {
            content = PlainTextLinkifier.render(bodyText)
        } else {
            content = #"<p style="color: #71717a; font-style: italic;">No content available</p>"#
        }
        let drawing = MessageBodyDrawing.canvas(theme)
        return MessageBodyRendering(drawing: drawing, shadowContent: styleTag(drawing) + content)
    }

    public static func attachmentURL(messageId: UUID, attachmentId: UUID) -> String {
        "\(attachmentScheme)://\(messageId.uuidString.lowercased())/\(attachmentId.uuidString.lowercased())"
    }

    static func rewrittenAttachmentURL(_ value: String) -> String? {
        let ns = value as NSString
        guard let regex = try? NSRegularExpression(pattern: attachmentPathPattern),
            let match = regex.firstMatch(in: value, range: NSRange(location: 0, length: ns.length)),
            let messageId = UUID(uuidString: ns.substring(with: match.range(at: 1))),
            let attachmentId = UUID(uuidString: ns.substring(with: match.range(at: 2)))
        else { return nil }
        return attachmentURL(messageId: messageId, attachmentId: attachmentId)
    }

    private static func styleTag(_ drawing: MessageBodyDrawing) -> String {
        "<style>\(EmailStyles.css(for: drawing))</style>"
    }
}
