import Foundation

/// One reader page's conversation: every message of the opened row's thread, oldest first as the
/// API sends them.
public struct ReaderConversation: Sendable, Equatable {
    public var messages: [MessageDetail]
    /// The row's own message — the one opened, and the one every action targets.
    public var openedId: UUID

    public init(messages: [MessageDetail], openedId: UUID) {
        self.messages = messages
        self.openedId = openedId
    }

    public var primary: MessageDetail? {
        messages.first { $0.id == openedId } ?? messages.last
    }

    public var messageIds: [UUID] {
        messages.map(\.id)
    }

    /// The mails of the conversation, a draft not being one yet.
    public var mailCount: Int { messages.count { !$0.isDraft } }
}

/// Per-page inputs beyond the conversation itself.
public struct ReaderDocumentOptions: Sendable, Equatable {
    /// The app's theme, which the page's own chrome and plain-text bodies follow.
    public var theme: MVCanvas
    /// What an adaptive body shows in without a choice of its own (`ReaderSession.themeScheme`).
    public var themeScheme: MVCanvas
    /// The reader's own scheme per message, where it differs from `themeScheme`.
    public var schemeChoices: [UUID: MVCanvas]
    /// A rendered invitation card (`InvitationCardBuilder`) per message, once its invitation loaded.
    public var invitationCards: [UUID: String]
    /// Lower-cased sender address → avatar image URL.
    public var avatarSources: [String: String]
    /// Messages shown expanded; `nil` means only the opened one.
    public var expandedIds: Set<UUID>?
    public var now: Date

    public init(
        theme: MVCanvas, themeScheme: MVCanvas? = nil, schemeChoices: [UUID: MVCanvas] = [:],
        invitationCards: [UUID: String] = [:], avatarSources: [String: String] = [:], expandedIds: Set<UUID>? = nil,
        now: Date = Date()
    ) {
        self.theme = theme
        self.themeScheme = themeScheme ?? theme
        self.schemeChoices = schemeChoices
        self.invitationCards = invitationCards
        self.avatarSources = avatarSources
        self.expandedIds = expandedIds
        self.now = now
    }
}

/// Builds a reader page: the whole conversation as one HTML document — port of the web's
/// `reading-pane.tsx` and `thread-message.tsx` layout, drawn to read as native chrome.
///
/// Newest message first; which ones start unfolded is `ReaderReadPolicy.unfoldedIds`, and a folded
/// unread one carries a dot. Each message is a
/// `<details>` element, so expanding and collapsing needs no script, and a tap on a link inside
/// the header (an address) never folds it. Each body sits in its own open declarative shadow
/// root, which isolates the message's CSS from the chrome and from other messages with no script
/// either.
public enum ConversationDocumentBuilder {

    public static func messageElementId(_ id: UUID) -> String { "mv-msg-\(id.uuidString.lowercased())" }
    public static func contentElementId(_ id: UUID) -> String { "mv-content-\(id.uuidString.lowercased())" }
    public static func bodyElementId(_ id: UUID) -> String { "mv-body-\(id.uuidString.lowercased())" }

    /// The message a block's element id names.
    public static func messageId(ofElement elementId: String) -> UUID? {
        guard elementId.hasPrefix("mv-msg-") else { return nil }
        return UUID(uuidString: String(elementId.dropFirst("mv-msg-".count)))
    }

    static let calendarContentTypes: Set<String> = ["text/calendar", "application/ics"]

    public static func hasCalendarAttachment(_ message: MessageDetail) -> Bool {
        message.attachments.contains { calendarContentTypes.contains($0.contentType?.lowercased() ?? "") }
    }

    public static func rendering(for message: MessageDetail, options: ReaderDocumentOptions) -> MessageBodyRendering {
        MessageBodyRenderer.render(
            bodyHTML: message.bodyHtml, bodyText: message.bodyText, appearance: message.bodyAppearance,
            scheme: options.schemeChoices[message.id] ?? options.themeScheme, theme: options.theme)
    }

    // MARK: Documents

    public static func document(for conversation: ReaderConversation, options: ReaderDocumentOptions) -> String {
        guard let primary = conversation.primary else {
            return errorDocument(message: "Message not found", theme: options.theme)
        }
        let expanded = options.expandedIds ?? [primary.id]
        let rows = conversation.messages.reversed().map { message in
            messageBlock(
                message, expanded: expanded.contains(message.id), isPrimary: message.id == primary.id,
                hasOthers: conversation.mailCount > 1, options: options)
        }
        let subject = escape(primary.subject?.isEmpty == false ? primary.subject! : "(no subject)")
        let body =
            #"<h1 class="mv-subject">\#(subject)</h1><div class="mv-thread">\#(rows.joined())</div>"#
        return page(body: body, theme: options.theme, primaryId: primary.id)
    }

    public static func loadingDocument(theme: MVCanvas) -> String {
        let bars = [70, 45, 30, 100, 100, 85, 60].map { #"<div class="mv-skeleton" style="width: \#($0)%"></div>"# }
        return page(body: #"<div class="mv-loading">\#(bars.joined())</div>"#, theme: theme, primaryId: nil)
    }

    public static func errorDocument(message: String, theme: MVCanvas) -> String {
        let body =
            #"<div class="mv-error"><p class="mv-error-title">Something went wrong</p><p>\#(escape(message))</p>"#
            + #"<a class="mv-btn mv-btn-primary" href="\#(MVReaderLink.retry.url)">Try Again</a></div>"#
        return page(body: body, theme: theme, primaryId: nil)
    }

    private static func page(body: String, theme: MVCanvas, primaryId: UUID?) -> String {
        let primary = primaryId.map { #" data-primary="\#($0.uuidString.lowercased())""# } ?? ""
        return """
            <!doctype html><html class="theme-\(theme.rawValue)"\(primary)><head><meta charset="utf-8">\
            <meta name="viewport" content="width=device-width, initial-scale=1, minimum-scale=1, maximum-scale=5">\
            <style>\(chromeCSS)\(InvitationCardBuilder.css)</style></head><body>\(body)</body></html>
            """
    }

    // MARK: Messages

    static func messageBlock(
        _ message: MessageDetail, expanded: Bool, isPrimary: Bool, hasOthers: Bool, options: ReaderDocumentOptions
    ) -> String {
        let id = messageElementId(message.id)
        let unread = message.isSeen ? "" : " mv-is-unread"
        if message.isDraft && !isPrimary {
            return
                #"<a class="mv-message mv-draft-row\#(unread)" id="\#(id)" href="\#(MVReaderLink.draft(messageId: message.id).url)">"#
                + collapsedRow(message, options: options, isDraft: true) + "</a>"
        }
        let open = expanded ? " open" : ""
        return #"<details class="mv-message\#(unread)" id="\#(id)"\#(open)><summary class="mv-summary">"#
            + collapsedRow(message, options: options, isDraft: false)
            + expandedHeader(message, isPrimary: isPrimary, hasOthers: hasOthers, options: options)
            + "</summary>" + content(message, options: options) + "</details>"
    }

    static func collapsedRow(_ message: MessageDetail, options: ReaderDocumentOptions, isDraft: Bool) -> String {
        let sender = extractSenderName(message.fromAddr)
        let draft = isDraft ? #"<span class="mv-chip mv-chip-draft">Draft</span>"# : ""
        let pending = message.pendingSync ? #"<span class="mv-spinner"></span>"# : ""
        return #"<div class="mv-collapsed">\#(avatar(message, options: options, size: 28))"#
            + #"<span class="mv-dot" role="img" aria-label="Unread"></span><span class="mv-sender">\#(escape(sender))</span>\#(draft)\#(pending)"#
            + #"<span class="mv-snippet">\#(escape(message.snippet ?? ""))</span>"#
            + #"<span class="mv-date">\#(escape(MVDateFormat.relativeDate(message.receivedAt, now: options.now)))</span></div>"#
    }

    /// With other mails around it, the opened one says that the buttons are for it alone.
    static func expandedHeader(
        _ message: MessageDetail, isPrimary: Bool, hasOthers: Bool, options: ReaderDocumentOptions
    ) -> String {
        let sender = extractSenderName(message.fromAddr)
        let email = extractEmail(message.fromAddr)
        let from =
            #"<a class="mv-addr mv-from" href="\#(MVReaderLink.address(messageId: message.id, field: .from, index: 0).url)">"#
            + #"<span class="mv-from-name">\#(escape(sender))</span> <span class="mv-email">&lt;\#(escape(email))&gt;</span></a>"#
        let clip = message.attachments.isEmpty ? "" : paperclip
        let pending = message.pendingSync ? #"<span class="mv-spinner"></span>"# : ""
        let openControl =
            isPrimary
            ? ""
            : #"<a class="mv-open-btn" aria-label="Open this message" href="\#(MVReaderLink.openMessage(messageId: message.id).url)">\#(locateGlyph)</a>"#
        let target =
            isPrimary && hasOthers
            ? #"<div class="mv-target">Reply, Archive and Delete act on this mail</div>"# : ""
        return #"<div class="mv-expanded">\#(avatar(message, options: options, size: 40))<div class="mv-header-text">"#
            + from
            + recipientLine("To:", field: .to, addresses: message.toAddrs?.addresses ?? [], messageId: message.id)
            + recipientLine("Cc:", field: .cc, addresses: message.ccAddrs?.addresses ?? [], messageId: message.id)
            + #"<div class="mv-full-date">\#(escape(MVDateFormat.fullDate(message.receivedAt)))\#(clip)\#(pending)\#(openControl)</div>"#
            + target + "</div>" + chevronDown + "</div>"
    }

    static func recipientLine(
        _ label: String, field: MVReaderLink.AddressField, addresses: [String], messageId: UUID
    ) -> String {
        guard !addresses.isEmpty else { return "" }
        let links = addresses.enumerated().map { index, address in
            #"<a class="mv-addr" href="\#(MVReaderLink.address(messageId: messageId, field: field, index: index).url)">\#(escape(address))</a>"#
        }
        return
            #"<div class="mv-recipients"><span class="mv-label">\#(label)</span> \#(links.joined(separator: ", "))</div>"#
    }

    /// The expandable part of a message, one block `ReaderSession` swaps whole when the message
    /// changes underneath the page (a verdict arriving, images allowed).
    public static func content(_ message: MessageDetail, options: ReaderDocumentOptions) -> String {
        var parts: [String] = []
        if let verdict = message.verdict {
            let chip =
                verdict.isSpam
                ? #"<span class="mv-chip mv-chip-spam">Flagged as spam</span>"#
                : #"<span class="mv-chip mv-chip-outline">Not spam</span>"#
            parts.append(#"<div class="mv-verdict">\#(chip)<span>\#(escape(verdict.reasoning ?? ""))</span></div>"#)
            if let envelopeSender = distinctEnvelopeSender(message.envelopeSender, from: message.fromAddr) {
                parts.append(
                    #"<div class="mv-envelope">Envelope sender: \#(escape(envelopeSender))</div>"#)
            }
        }
        if hasCalendarAttachment(message) {
            parts.append(options.invitationCards[message.id] ?? InvitationCardBuilder.emptySlot(messageId: message.id))
        }
        if message.isGlacier {
            let origin = message.originFolderName.map { " (was in \(escape($0)))" } ?? ""
            parts.append(
                #"<div class="mv-banner mv-banner-muted mv-banner-row">\#(snowflakeGlyph)<span>"#
                    + "This message is in the glacier — it no longer exists on the mail server\(origin)."
                    + "</span></div>"
            )
        }
        if message.isTruncated {
            parts.append(
                #"<div class="mv-banner mv-banner-muted">This message is too large to display. Its content was not downloaded during sync.</div>"#
            )
        } else {
            if message.hasBlockedImages && !message.imagesAllowed {
                parts.append(imageBanner(message))
            }
            parts.append(bodyHost(message.id, rendering: rendering(for: message, options: options)))
        }
        if !message.attachments.isEmpty {
            parts.append(attachments(message))
        }
        return #"<div class="mv-content" id="\#(contentElementId(message.id))">\#(parts.joined())</div>"#
    }

    /// An adaptive body's scheme is the host's `--mv-flow`, set here so the first paint is already
    /// right; `reader.js`'s `setFlow` changes it in place.
    public static func bodyHost(_ messageId: UUID, rendering: MessageBodyRendering) -> String {
        let flow =
            rendering.drawing.isAdaptive ? #" style="--mv-flow: \#(rendering.drawing.scheme.rawValue)""# : ""
        return #"<div class="mv-body" id="\#(bodyElementId(messageId))"\#(flow)><template shadowrootmode="open">"#
            + rendering.shadowContent + "</template></div>"
    }

    static func imageBanner(_ message: MessageDetail) -> String {
        let email = extractEmail(message.fromAddr)
        let domain = email.split(separator: "@").dropFirst().first.map(String.init)
        var buttons = [imageButton("Load for this message", message.id, .once)]
        if !email.isEmpty { buttons.append(imageButton("Always from \(email)", message.id, .sender)) }
        if let domain { buttons.append(imageButton("Always from @\(domain)", message.id, .domain)) }
        return #"<div class="mv-banner mv-banner-amber"><div>Remote images blocked for privacy</div>"#
            + #"<div class="mv-banner-actions">\#(buttons.joined())</div></div>"#
    }

    private static func imageButton(_ label: String, _ id: UUID, _ choice: MVReaderLink.ImageChoice) -> String {
        #"<a class="mv-banner-button" href="\#(MVReaderLink.images(messageId: id, choice: choice).url)">\#(escape(label))</a>"#
    }

    static func attachments(_ message: MessageDetail) -> String {
        let count = message.attachments.count
        let tiles = message.attachments.map { attachment in
            let name = displayName(attachment)
            let size = attachment.sizeBytes.map { #"<span class="mv-file-size">\#(formatSize($0))</span>"# } ?? ""
            return #"<div class="mv-attachment">"#
                + #"<a class="mv-attachment-open" href="\#(MVReaderLink.attachment(messageId: message.id, attachmentId: attachment.id).url)">"#
                + #"<span class="mv-file-badge">\#(escape(fileBadge(attachment)))</span>"#
                + #"<span class="mv-file-text"><span class="mv-file-name">\#(escape(name))</span>\#(size)</span></a>"#
                + #"<a class="mv-attachment-share" aria-label="Share" href="\#(MVReaderLink.shareAttachment(messageId: message.id, attachmentId: attachment.id).url)">\#(shareGlyph)</a>"#
                + "</div>"
        }
        return
            #"<div class="mv-attachments"><div class="mv-attachments-title">\#(paperclip)\#(count) attachment\#(count == 1 ? "" : "s")</div>"#
            + tiles.joined() + "</div>"
    }

    /// A tile's name: the file's own, else what a nameless part is (an invitation's calendar
    /// part has none), else "Attachment".
    static func displayName(_ attachment: AttachmentSummary) -> String {
        if let name = attachment.filename, !name.isEmpty { return name }
        let type = attachment.contentType?.lowercased() ?? ""
        return type.hasPrefix("text/calendar") || type.hasPrefix("application/ics") ? "Invitation.ics" : "Attachment"
    }

    /// A short type label for a tile — the file's extension, else the MIME subtype.
    static func fileBadge(_ attachment: AttachmentSummary) -> String {
        let name = displayName(attachment)
        if let dot = name.lastIndex(of: "."), name.index(after: dot) < name.endIndex {
            let ext = name[name.index(after: dot)...]
            if ext.count <= 4 { return ext.uppercased() }
        }
        if let subtype = attachment.contentType?.split(separator: "/").last, subtype.count <= 4 {
            return subtype.uppercased()
        }
        return "FILE"
    }

    static func avatar(_ message: MessageDetail, options: ReaderDocumentOptions, size: Int) -> String {
        let name = extractSenderName(message.fromAddr)
        let email = extractEmail(message.fromAddr)
        let color = avatarColorHex(for: email.isEmpty ? name : email)
        var style = "--avatar: \(color); width: \(size)px; height: \(size)px; font-size: \(size * 2 / 5)px"
        if let source = options.avatarSources[email.lowercased()] {
            style += "; background-image: url('\(cssURL(source))')"
        }
        return #"<span class="mv-avatar" style="\#(escape(style))">\#(escape(getInitials(name)))</span>"#
    }

    private static func cssURL(_ url: String) -> String {
        url.replacingOccurrences(of: "\\", with: "%5C").replacingOccurrences(of: "'", with: "%27")
            .replacingOccurrences(of: ")", with: "%29").replacingOccurrences(of: "\n", with: "")
    }

    private static func escape(_ text: String) -> String {
        PlainTextLinkifier.escapeHTML(text)
    }

    // MARK: Glyphs and styles

    static let paperclip =
        #"<svg class="mv-glyph" viewBox="0 0 24 24" aria-hidden="true"><path d="M20 11.5l-8.2 8.2a5 5 0 0 1-7.1-7.1l8.5-8.5a3.3 3.3 0 0 1 4.7 4.7l-8.5 8.5a1.7 1.7 0 0 1-2.4-2.4l7.8-7.8"/></svg>"#
    static let chevronDown =
        #"<svg class="mv-glyph mv-chevron" viewBox="0 0 24 24" aria-hidden="true"><path d="M6 9l6 6 6-6"/></svg>"#
    static let shareGlyph =
        #"<svg class="mv-glyph" viewBox="0 0 24 24" aria-hidden="true"><path d="M12 3v12M7.5 7.5L12 3l4.5 4.5M5 11v8a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-8"/></svg>"#
    static let locateGlyph =
        #"<svg class="mv-glyph" viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="3"/><path d="M12 2v4M12 18v4M2 12h4M18 12h4"/></svg>"#
    // Twelve separate `<path>` elements, not one merged `d` — each of lucide's own subpaths opens
    // with a *relative* moveto whose first-command exception (absolute, per the SVG spec) only
    // holds for the first path in a document. Concatenating them into one `d` turns every
    // subsequent `m` into an offset from wherever the previous subpath ended rather than from the
    // canvas origin, which scrambles the whole icon into disconnected fragments — confirmed by
    // rendering both forms.
    static let snowflakeGlyph =
        #"<svg class="mv-glyph" viewBox="0 0 24 24" aria-hidden="true"><path d="m10 20-1.25-2.5L6 18"/><path d="M10 4 8.75 6.5 6 6"/><path d="m14 20 1.25-2.5L18 18"/><path d="m14 4 1.25 2.5L18 6"/><path d="m17 21-3-6h-4"/><path d="m17 3-3 6 1.5 3"/><path d="M2 12h6.5L10 9"/><path d="m20 10-1.5 2 1.5 2"/><path d="M22 12h-6.5L14 15"/><path d="m4 10 1.5 2L4 14"/><path d="m7 21 3-6-1.5-3"/><path d="m7 3 3 6h4"/></svg>"#

    /// The chrome's own stylesheet — iOS system colours, Dynamic Type text styles, and
    /// `overflow-x: hidden` at the root so that at rest zoom the page never scrolls sideways and
    /// every horizontal drag belongs to the pager. Each colour is one light/dark pair resolved by
    /// the page's `color-scheme`, which the theme class sets: the header, banners and invitation
    /// card follow the theme the same way an adaptive body follows `--mv-flow`.
    static let chromeCSS = """
        :root { color-scheme: light; --bg: light-dark(\(EmailStyles.canvasLight), \(EmailStyles.canvasDark)); --label: light-dark(#000000, #ffffff);
          --secondary: light-dark(rgba(60,60,67,.6), rgba(235,235,245,.6));
          --separator: light-dark(rgba(60,60,67,.29), rgba(84,84,88,.65));
          --fill: light-dark(rgba(120,120,128,.08), rgba(120,120,128,.18));
          --fill-strong: light-dark(rgba(120,120,128,.16), rgba(120,120,128,.32));
          --tint: light-dark(#007aff, #0a84ff); --destructive: light-dark(#ff3b30, #ff453a);
          --amber-bg: light-dark(rgba(245,158,11,.1), rgba(251,191,36,.1));
          --amber-border: light-dark(rgba(245,158,11,.4), rgba(251,191,36,.4));
          --amber-text: light-dark(#b45309, #fbbf24); --unread: light-dark(#0ea5e9, #38bdf8); }
        :root.theme-dark { color-scheme: dark; }
        html, body { overflow-x: hidden; }
        html { -webkit-text-size-adjust: 100%; -webkit-tap-highlight-color: transparent; }
        body { margin: 0; background: var(--bg); color: var(--label); font: -apple-system-body; }
        a { color: var(--tint); }
        .mv-subject { font: -apple-system-title2; font-weight: 700; margin: 12px 16px 8px; overflow-wrap: anywhere; }
        .mv-message { display: block; border-bottom: 0.5px solid var(--separator); color: inherit; text-decoration: none; }
        .mv-summary { list-style: none; display: block; padding: 10px 16px; }
        .mv-summary::-webkit-details-marker { display: none; }
        details[open] > .mv-summary .mv-collapsed, details:not([open]) > .mv-summary .mv-expanded { display: none; }
        .mv-collapsed { display: flex; align-items: center; gap: 10px; min-height: 36px; }
        .mv-draft-row .mv-collapsed { padding: 10px 16px; }
        .mv-sender { font-weight: 500; white-space: nowrap; }
        .mv-dot { display: none; flex: none; width: 9px; height: 9px; border-radius: 50%; background: var(--unread); }
        .mv-is-unread .mv-dot { display: block; }
        .mv-is-unread .mv-sender { font-weight: 700; }
        .mv-snippet { flex: 1; min-width: 0; color: var(--secondary); white-space: nowrap; overflow: hidden;
          text-overflow: ellipsis; font: -apple-system-subheadline; }
        .mv-date { color: var(--secondary); font: -apple-system-footnote; white-space: nowrap; }
        .mv-expanded { display: flex; align-items: flex-start; gap: 10px; }
        .mv-header-text { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
        .mv-addr { color: inherit; text-decoration: none; overflow-wrap: anywhere; }
        .mv-from-name { font: -apple-system-headline; }
        .mv-email, .mv-recipients, .mv-full-date { color: var(--secondary); font: -apple-system-subheadline; }
        .mv-target { color: var(--secondary); font: -apple-system-footnote; }
        .mv-recipients .mv-addr { color: var(--secondary); }
        .mv-full-date { display: flex; align-items: center; gap: 6px; }
        .mv-open-btn { color: var(--tint); padding: 4px; margin: -4px; display: inline-flex; }
        .mv-avatar { flex: none; border-radius: 50%; display: inline-flex; align-items: center; justify-content: center;
          color: var(--avatar); background-color: color-mix(in srgb, var(--avatar) 20%, transparent);
          background-size: cover; background-position: center; font-weight: 600; overflow: hidden; }
        .mv-chip { font: -apple-system-caption1; font-weight: 600; padding: 2px 8px; border-radius: 10px; white-space: nowrap; }
        .mv-chip-spam { background: var(--destructive); color: #fff; }
        .mv-chip-outline { border: 1px solid var(--separator); color: var(--secondary); }
        .mv-chip-draft { background: var(--fill-strong); color: var(--destructive); }
        .mv-verdict { display: flex; gap: 8px; align-items: baseline; padding: 0 16px 10px; color: var(--secondary);
          font: -apple-system-footnote; }
        .mv-envelope { padding: 0 16px 10px; margin-top: -6px; color: var(--secondary); font: -apple-system-footnote;
          overflow-wrap: anywhere; }
        .mv-banner { margin: 0 16px 10px; padding: 10px 12px; border-radius: 10px; font: -apple-system-subheadline; }
        .mv-banner-muted { background: var(--fill); color: var(--secondary); }
        .mv-banner-row { display: flex; align-items: center; gap: 8px; }
        .mv-banner-amber { background: var(--amber-bg); color: var(--amber-text); display: flex; flex-direction: column; gap: 8px; }
        .mv-banner-actions { display: flex; flex-wrap: wrap; gap: 6px; }
        .mv-banner-button { color: var(--amber-text); border: 1px solid var(--amber-border); border-radius: 14px;
          padding: 4px 10px; text-decoration: none; font: -apple-system-footnote; }
        .mv-body { padding: 8px 16px; }
        .mv-attachments { padding: 8px 16px 14px; display: flex; flex-direction: column; gap: 8px; }
        .mv-attachments-title { display: flex; align-items: center; gap: 6px; font: -apple-system-subheadline; font-weight: 600; }
        .mv-attachment { display: flex; align-items: center; gap: 8px; background: var(--fill); border-radius: 12px; padding: 8px 12px; }
        .mv-attachment-open { flex: 1; min-width: 0; display: flex; align-items: center; gap: 10px; color: inherit; text-decoration: none; }
        .mv-file-badge { flex: none; min-width: 36px; height: 36px; border-radius: 8px; background: var(--tint); color: #fff;
          display: inline-flex; align-items: center; justify-content: center; font: -apple-system-caption2; font-weight: 700; }
        .mv-file-text { display: flex; flex-direction: column; min-width: 0; }
        .mv-file-name { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        .mv-file-size { color: var(--secondary); font: -apple-system-footnote; }
        .mv-attachment-share { color: var(--tint); padding: 6px; }
        .mv-glyph { width: 1em; height: 1em; flex: none; fill: none; stroke: currentColor; stroke-width: 2;
          stroke-linecap: round; stroke-linejoin: round; }
        .mv-chevron { color: var(--secondary); margin-top: 4px; }
        .mv-loading { padding: 20px 16px; display: flex; flex-direction: column; gap: 12px; }
        .mv-skeleton { height: 14px; border-radius: 7px; background: var(--fill-strong); animation: mv-pulse 1.4s ease-in-out infinite; }
        @keyframes mv-pulse { 50% { opacity: .45; } }
        .mv-error { padding: 80px 32px; text-align: center; color: var(--secondary); display: flex; flex-direction: column;
          align-items: center; gap: 8px; }
        .mv-error-title { color: var(--label); font: -apple-system-headline; margin: 0; }
        """
}
