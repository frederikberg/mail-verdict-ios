import Foundation

/// Where tapping a chip leads. Decided from the chip alone: a chip that is missing, of a kind this
/// app does not know, or whose id does not parse opens nothing.
public enum AssistantChipTarget: Sendable, Equatable {
    /// A mail or a conversation, opened in the reader once its folder is resolved.
    case message(UUID)
    case order(UUID)
    /// The read-only event sheet; `recurrenceId` names one occurrence of a series.
    case event(objectId: UUID, recurrenceId: String?)
    /// The read-only contact sheet.
    case contact(UUID)
    /// The rule's sentence in a sheet; the chip names a rule or a proposal, which the Rules screen may not hold yet.
    case rule(name: String, sentence: String)
    /// Opened only after the address has been shown.
    case link(URL)
    case account(UUID)
    case folder(accountId: UUID, folderId: UUID)
    /// The secret's name and state, never a value.
    case secret(name: String)
    /// Opens nothing.
    case inert

    public init(_ chip: AssistantChip) {
        guard !chip.missing else {
            self = .inert
            return
        }
        let uuid = UUID(uuidString: chip.id)
        switch chip.kind {
        case .mail, .thread:
            self = uuid.map(Self.message) ?? .inert
        case .order:
            self = uuid.map(Self.order) ?? .inert
        case .event:
            self = uuid.map { .event(objectId: $0, recurrenceId: chip.recurrenceId) } ?? .inert
        case .contact:
            self = uuid.map(Self.contact) ?? .inert
        case .rule:
            self = .rule(name: chip.label, sentence: chip.detail ?? chip.label)
        case .link:
            self = chip.url.flatMap(AssistantMarkdown.allowedURL).map(Self.link) ?? .inert
        case .account:
            // A calendar and contacts account has no screen on the phone.
            self = chip.dav ? .inert : (uuid.map(Self.account) ?? .inert)
        case .folder:
            if let folderId = uuid, let accountId = chip.accountId {
                self = .folder(accountId: accountId, folderId: folderId)
            } else {
                self = .inert
            }
        case .secret:
            self = .secret(name: chip.id)
        default:
            self = .inert
        }
    }

    public var opens: Bool { self != .inert }
}

/// The SF Symbol of each chip kind and receipt icon; an unknown value gets the neutral symbol.
public enum AssistantSymbols {
    public static let assistant = "sparkles"
    public static let newChat = "square.and.pencil"
    public static let keys = "key"
    public static let send = "arrow.up.circle.fill"
    public static let stop = "stop.circle.fill"
    public static let hideKeyboard = "keyboard.chevron.compact.down"
    public static let warning = "exclamationmark.triangle.fill"
    public static let danger = "exclamationmark.octagon.fill"
    public static let external = "globe"

    public static func chip(_ kind: AssistantChipKind) -> String {
        switch kind {
        case .mail: return "envelope"
        case .thread: return "bubble.left.and.bubble.right"
        case .event: return "calendar"
        case .contact: return "person.crop.circle"
        case .order: return "ticket"
        case .rule: return "line.3.horizontal.decrease.circle"
        case .folder: return "folder"
        case .account: return "at"
        case .calendar: return "calendar"
        case .addressbook: return "book.closed"
        case .secret: return keys
        case .link: return "link"
        default: return "circle.dashed"
        }
    }

    public static func receipt(_ icon: AssistantReceiptIcon) -> String {
        switch icon {
        case .move: return MVSymbols.moveTo
        case .flag: return MVSymbols.star
        case .tag: return "tag"
        case .read: return MVSymbols.markRead
        case .draft: return "doc.text"
        case .send: return "paperplane"
        case .folder: return "folder.badge.plus"
        case .event: return "calendar"
        case .contact: return "person.crop.circle"
        case .order: return "ticket"
        case .rule: return "line.3.horizontal.decrease.circle"
        case .note: return "note.text"
        case .account: return "at"
        case .setting: return "gearshape"
        case .spam: return MVSymbols.spam
        case .delete: return MVSymbols.delete
        default: return "checkmark.circle"
        }
    }

    /// The chat list's icon for how a chat started.
    public static func starter(_ kind: AssistantStarterKind) -> String {
        switch kind {
        case .setupMail, .setupDav, .fixAccount: return "powerplug"
        case .rule: return "line.3.horizontal.decrease"
        case .mail: return "envelope"
        default: return assistant
        }
    }

    public static func connectionStatus(_ status: AssistantConnectionRowStatus) -> String {
        switch status {
        case .ok: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .pending: return "circle.dotted"
        default: return "minus.circle"
        }
    }
}

/// How the parts of an item are ordered and labelled. Every sentence shown comes from the item;
/// what is decided here is order, whether a button may be pressed, and the few words that name a
/// state the server reports as a value rather than a sentence.
public enum AssistantPresentation {

    /// Danger first, then caution; within a level, the server's order.
    public static func orderedWarnings(_ warnings: [AssistantItemWarning]) -> [AssistantItemWarning] {
        warnings.enumerated().sorted { lhs, rhs in
            let left = lhs.element.level == .danger ? 0 : 1
            let right = rhs.element.level == .danger ? 0 : 1
            return left == right ? lhs.offset < rhs.offset : left < right
        }.map(\.element)
    }

    /// Whether the item carries a warning that must be impossible to miss.
    public static func hasDanger(_ warnings: [AssistantItemWarning]) -> Bool {
        warnings.contains { $0.level == .danger }
    }

    /// `approve_selected` needs at least one ticked row; every other button is always pressable
    /// while the item waits.
    public static func isEnabled(_ action: AssistantItemAction, ticked: Set<UUID>) -> Bool {
        action.id == "approve_selected" ? !ticked.isEmpty : true
    }

    /// The words for a state an answered or closed item is in, with who answered it and when where
    /// the server says so. `nil` while it is open.
    public static func stateLine(
        state: AssistantWaitingState, answer: AssistantItemAnswer?, timeZone: TimeZone = .current,
        locale: Locale = .current
    ) -> String? {
        let words: String
        switch state {
        case .open: return nil
        case .approved: words = "Approved"
        case .partlyApproved: words = "Partly approved"
        case .declined: words = "Declined"
        case .expired: words = "Not answered in time. Nothing was changed."
        case .sent: words = "Sent"
        case .keptAsDraft: words = "Kept as a draft"
        case .editing: words = "Opened in the composer"
        case .accepted: words = "Accepted"
        case .replaced: words = "Replaced by a newer proposal"
        case .stale: words = "The rules changed meanwhile"
        case .filled: words = "Saved"
        case .cancelled: words = "Cancelled"
        default: words = "Closed"
        }
        guard let answer else { return words }
        let time = Self.time(answer.at, timeZone: timeZone, locale: locale)
        if let device = answer.device, !device.isEmpty {
            return "\(words) on \(device), \(time)"
        }
        return "\(words), \(time)"
    }

    /// "and 12 more" under the chips of a confirmation row that names more things than it shows.
    public static func moreLine(shown: Int, total: Int) -> String? {
        total > shown ? "and \(total - shown) more" : nil
    }

    /// "62k of 100k": how full the assistant's view of the chat is.
    public static func contextLine(tokens: Int?, compactAt: Int) -> String? {
        guard let tokens else { return nil }
        return "\(Self.thousands(tokens)) of \(Self.thousands(compactAt))"
    }

    /// The folded "Looked at …" line unfolds into its steps; a running one never folds.
    public static func activityUnfolds(_ item: ActivityItem) -> Bool {
        item.state != .running && !item.steps.isEmpty
    }

    // MARK: Receipts

    private static let plurals: [AssistantChipKind: String] = [
        .mail: "mails", .thread: "conversations", .event: "events", .contact: "contacts", .order: "orders",
    ]

    /// A receipt's rows as lines. Consecutive rows made by one call of the assistant's (the same
    /// `callId`) with the same icon and outcome fold into one line with one Undo ("Moved 25 mails
    /// to Newsletters"), which unfolds to the things it names. A failed row never folds: each says
    /// what went wrong with its own thing; nor does one whose Undo closes by the clock.
    public static func receiptLines(_ rows: [ReceiptRow]) -> [AssistantReceiptLine] {
        var lines: [AssistantReceiptLine] = []
        var run: [ReceiptRow] = []
        func end() {
            guard !run.isEmpty else { return }
            lines.append(AssistantReceiptLine(rows: run, sentence: foldedSentence(run)))
            run = []
        }
        for row in rows {
            let folds = row.callId != nil && row.status != .failed && row.undoUntil == nil
            if folds, let last = run.last, last.callId == row.callId, last.icon == row.icon,
                last.status == row.status
            {
                run.append(row)
                continue
            }
            end()
            if folds {
                run = [row]
            } else {
                lines.append(AssistantReceiptLine(rows: [row], sentence: row.sentence))
            }
        }
        end()
        return lines
    }

    /// One row's own sentence; for several, the sentence they share with the one quoted name in
    /// each replaced by a count ("Moved 3 mails to Newsletters"), or the first row's sentence and
    /// how many more where they share none.
    private static func foldedSentence(_ rows: [ReceiptRow]) -> String {
        guard let first = rows.first else { return "" }
        guard rows.count > 1 else { return first.sentence }
        let templates = rows.map(quotedTemplate)
        if let template = templates[0], templates.allSatisfy({ $0 == template }),
            let kind = rows[0].chips.first?.kind, let plural = plurals[kind],
            rows.allSatisfy({ $0.chips.count == 1 && $0.chips[0].kind == kind })
        {
            return template.replacingOccurrences(of: "\u{0}", with: "\(rows.count) \(plural)")
        }
        return "\(first.sentence), and \(rows.count - 1) more"
    }

    /// The sentence with its one name in curly quotes taken out; nil without exactly one.
    private static func quotedTemplate(_ row: ReceiptRow) -> String? {
        let text = row.sentence
        guard let open = text.firstIndex(of: "\u{201C}"),
            let close = text[open...].firstIndex(of: "\u{201D}"),
            !text[text.index(after: close)...].contains("\u{201C}")
        else { return nil }
        return text.replacingCharacters(in: open...close, with: "\u{0}")
    }

    // MARK: Secrets

    /// What became of a secret, in the Keys sheet.
    public static func secretStateWords(_ secret: ChatSecret) -> String {
        switch secret.state {
        case .set: return "Set"
        case .used: return secret.usedFor.map { "Used for \($0)" } ?? "Used"
        case .expired: return "Forgotten"
        case .removed: return "Removed"
        case .refused: return "Refused at sign-in"
        default: return ""
        }
    }

    // MARK: Links

    /// Where a link leads, short enough for a line yet enough to tell two links apart: the host
    /// without `www.`, then path and query. Past `limit` characters the middle of the path gives
    /// way, since a path's end and its query are what differ between two links to one site. A
    /// mail address is shown as itself.
    public static func linkAddress(_ url: URL, limit: Int = 48) -> String {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.absoluteString
        }
        if components.scheme?.lowercased() == "mailto" { return components.path }
        var host = components.host ?? ""
        if host.lowercased().hasPrefix("www.") { host = String(host.dropFirst(4)) }
        var rest = components.percentEncodedPath
        if rest == "/" { rest = "" }
        rest = rest.removingPercentEncoding ?? rest
        if let query = components.percentEncodedQuery, !query.isEmpty {
            rest += "?" + (query.removingPercentEncoding ?? query)
        }
        let whole = host + rest
        guard whole.count > limit, !rest.isEmpty else { return whole }
        var tail = Substring(rest.suffix(max(limit - host.count - 2, 8)))
        // Cut at a segment boundary where the tail holds one, so no segment shows half.
        if let slash = tail.dropFirst().firstIndex(of: "/") { tail = tail[slash...] }
        return host + "/\u{2026}" + tail
    }

    // MARK: Starters

    /// The first message a chat opened from a mail starts with, shown as the person's own: the
    /// entries that ask for something specific start the assistant at once. Nil where the person
    /// writes the first message (asking about the mail, a rule, a blank chat).
    public static func openingText(for starter: ChatStarter) -> String? {
        guard starter.kind == .mail else { return nil }
        switch starter.intent {
        case .summarise?: return "Summarise this mail."
        case .draftReply?: return "Draft a reply to this mail."
        case .addToCalendar?: return "Add this to my calendar."
        case .addToContacts?: return "Add the sender to my contacts."
        default: return nil
        }
    }

    /// The items "Show technical details" adds a details view to: those a model step produced.
    public static func offersTechnicalDetails(_ item: AssistantItem) -> Bool {
        switch item.content {
        case .assistantText, .activity, .receipt, .confirmation, .sendPreview, .ruleProposal: return true
        default: return false
        }
    }

    // MARK: Allowance

    public enum AllowanceTone: Sendable, Equatable {
        case normal, low, exhausted
    }

    /// Amber from 80 percent, the point at which a chat says so too; red once used up, where the
    /// server's own `exhausted` wins over the fraction.
    public static func allowanceTone(_ allowance: AssistantAllowance) -> AllowanceTone {
        if allowance.exhausted || allowance.usedFraction >= 1 { return .exhausted }
        return allowance.usedFraction >= 0.8 ? .low : .normal
    }

    private static let fractionWords: [(Double, String)] = [
        (0.1, "a tenth"), (0.25, "a quarter"), (1.0 / 3, "a third"), (0.5, "half"), (2.0 / 3, "two thirds"),
        (0.75, "three quarters"), (0.9, "nine tenths"),
    ]

    /// "About a third of this month used.": a rough share, never a number.
    public static func allowanceUsedWords(_ allowance: AssistantAllowance) -> String {
        let fraction = allowance.exhausted ? 1 : allowance.usedFraction
        if fraction >= 1 { return "This month's allowance is used up." }
        if fraction >= 0.95 { return "Nearly all of this month used." }
        if fraction < 0.05 { return "Hardly any of this month used yet." }
        let closest = fractionWords.min { abs($0.0 - fraction) < abs($1.0 - fraction) }!
        return "About \(closest.1) of this month used."
    }

    /// "It starts again on 1 January.", in the reader's own calendar.
    public static func allowanceResetLine(
        _ allowance: AssistantAllowance, timeZone: TimeZone = .current, locale: Locale = .current
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate("dMMMM")
        return "It starts again on \(formatter.string(from: allowance.resetsAt))."
    }

    // MARK: Cost and the person's own key

    /// "€0.42"; `nil` is an amount the server could not price.
    public static func euroAmount(_ eur: Double?) -> String {
        guard let eur else { return "cost unknown" }
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_IE")
        formatter.numberStyle = .currency
        formatter.currencyCode = "EUR"
        return formatter.string(from: NSNumber(value: eur)) ?? "€\(eur)"
    }

    /// "€0.42 used this month on your key, estimated from the tokens.", or why there is no amount.
    public static func costLine(_ eur: Double?, where place: String) -> String {
        guard let eur else {
            return "What this month cost \(place) is unknown: a model used has no price on this server."
        }
        return "\(euroAmount(eur)) used this month \(place), estimated from the tokens."
    }

    /// Whether the person's own key is what pays for their chats: stored, and used by this server.
    public static func ownKeyPays(_ key: AssistantKeyStatus) -> Bool {
        key.applies && key.configured
    }

    /// Why there is no way to add a key here, shown instead of Add and Replace. `provider` is what
    /// the server says its assistant runs on.
    public static func ownKeyNotUsedLine(provider: String?, stored: Bool) -> String {
        let runs =
            provider.map { "This server's assistant runs on \($0)" }
            ?? "This server's assistant runs on another provider"
        return runs + ", which does not use a key of your own."
            + (stored ? " Your stored key is kept but not used; you can remove it." : "")
    }

    /// The row above the key's buttons.
    public static func ownKeyStatusLine(_ key: AssistantKeyStatus) -> String {
        guard key.configured else { return "No key of your own" }
        if let hint = key.hint { return "Your key ending …\(hint)" }
        return "Your key, which can no longer be read"
    }

    /// Why a key was not stored or removed, and that nothing changed. The server's answer for a
    /// refused key carries only `key_refused` here; what Anthropic said is not read.
    public static func ownKeyRefusal(_ error: Error) -> String {
        var detail: String?
        if case .detail(let text, _)? = error as? MVError { detail = text }
        switch detail {
        case "key_refused": return "Anthropic refused this key. Nothing was stored."
        case "rate_limited": return "Too many key checks just now. Wait a minute and try again. Nothing was stored."
        case "own_key_not_used":
            return "This server's assistant does not use a key of your own, so none was stored."
        case "no_encryption_key":
            return "This server cannot store keys: it has no encryption key. Your administrator can set one."
        default: return "Your key was not changed: \(error.mvUserMessage)"
        }
    }

    // MARK: Technical details

    /// "model-a · 1200 in · 300 out", or what stands in for a step that made no model call.
    public static func detailsHeadline(_ details: ItemDetails) -> String {
        var parts = [details.model ?? "No model call"]
        if let tokens = details.inputTokens { parts.append("\(tokens) in") }
        if let tokens = details.outputTokens { parts.append("\(tokens) out") }
        return parts.joined(separator: " · ")
    }

    /// "search_mail · 120 ms".
    public static func callHeadline(_ call: ToolCallDetail) -> String {
        call.durationMs.map { "\(call.tool) · \($0) ms" } ?? call.tool
    }

    /// A call's arguments as indented JSON with sorted keys.
    public static func callArguments(_ call: ToolCallDetail) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(call.arguments), let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    private static func thousands(_ value: Int) -> String {
        value >= 1000 ? "\(Int((Double(value) / 1000).rounded()))k" : "\(value)"
    }

    private static func time(_ date: Date, timeZone: TimeZone, locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = Calendar.current.isDate(date, inSameDayAs: Date()) ? .none : .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

/// Receipt rows shown as one line: one row, or several made by one call and folded.
public struct AssistantReceiptLine: Sendable, Equatable, Identifiable {
    public let rows: [ReceiptRow]
    public let sentence: String

    /// The first row's id, which stays the same as rows change state.
    public var id: UUID { rows[0].id }
    public var isFolded: Bool { rows.count > 1 }
    /// Every thing the line names, its rows' chips in order.
    public var chips: [AssistantChip] { rows.flatMap(\.chips) }
    public var first: ReceiptRow { rows[0] }
    public var isUndone: Bool { rows.allSatisfy { $0.status == .undone } }

    /// The rows Undo would take back at `now`.
    public func undoable(at now: Date) -> [ReceiptRow] {
        rows.filter { $0.status != .undone && $0.offersUndo(at: now) }
    }
}

/// Follows the newest item while the reader is at the end, and stops the moment they move away.
///
/// Only a position the reader's own gesture produced is fed in: the app's own scrolls (following
/// the end, restoring after a page of older items) would otherwise read as the reader arriving
/// there. Once they have moved off, only reaching the very end again hands following back.
public struct AssistantEdgeFollow: Sendable, Equatable {
    /// How close to the end counts as at it, in points.
    public static let endTolerance: Double = 2

    public private(set) var isFollowing = true

    public init() {}

    public mutating func readerMoved(distanceFromEnd: Double) {
        isFollowing = distanceFromEnd <= Self.endTolerance
    }

    /// The reader asked for the end (the jump button, sending a message).
    public mutating func jumpedToEnd() {
        isFollowing = true
    }
}

/// A row's place before a change above it, to correct the offset by exactly what that row moved.
public struct AssistantScrollAnchor: Sendable, Equatable {
    public let itemId: UUID
    public let minY: Double

    public init(itemId: UUID, minY: Double) {
        self.itemId = itemId
        self.minY = minY
    }

    /// The first row reaching below the top of the viewport. `rows` are in transcript order.
    public static func choose(rows: [(id: UUID, minY: Double, maxY: Double)], viewportTop: Double)
        -> AssistantScrollAnchor?
    {
        rows.first { $0.maxY > viewportTop }.map { AssistantScrollAnchor(itemId: $0.id, minY: $0.minY) }
    }

    /// The offset that keeps the anchored row where the reader saw it.
    public func correctedOffset(_ offset: Double, minYAfter: Double) -> Double {
        offset + (minYAfter - minY)
    }
}
