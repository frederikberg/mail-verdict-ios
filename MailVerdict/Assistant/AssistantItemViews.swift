import MailVerdictKit
import SwiftUI

/// What a row asks of its screen: opening what a chip points at, opening a draft in the composer,
/// a message's file, an item's technical details. Answers, undo, ticks and secrets go to the store
/// directly.
struct AssistantItemActions {
    var openChip: @MainActor (AssistantChip) -> Void
    var openLink: @MainActor (URL) -> Void
    var editDraft: @MainActor (UUID) -> Void
    var openAttachment: @MainActor (AssistantAttachmentInfo) -> Void = { _ in }
    var openDetails: @MainActor (AssistantItem) -> Void = { _ in }
}

/// One transcript row, drawn entirely from the item: every sentence, label, warning and button is
/// the server's. An item of a kind this app does not know is its fallback text.
struct AssistantItemRow: View {
    let item: AssistantItem
    let store: AssistantChatStore
    let actions: AssistantItemActions

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            content
            // Part of the row's height: `AssistantChatStore.renderKey` carries whether it shows.
            if store.showsTechnicalDetails && AssistantPresentation.offersTechnicalDetails(item) {
                Button {
                    actions.openDetails(item)
                } label: {
                    Label("Technical Details", systemImage: "chevron.left.forwardslash.chevron.right")
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var content: some View {
        switch item.content {
        case .userMessage(let message):
            UserMessageView(message: message, actions: actions)
        case .assistantText(let text):
            AssistantTextView(text: text, actions: actions)
        case .activity(let activity):
            ActivityView(item: item, activity: activity, store: store, actions: actions)
        case .receipt(let receipt):
            ReceiptView(item: item, receipt: receipt, store: store, actions: actions)
        case .confirmation(let confirmation):
            ConfirmationCard(item: item, confirmation: confirmation, store: store, actions: actions)
        case .sendPreview(let preview):
            SendPreviewCard(item: item, preview: preview, store: store, actions: actions)
        case .ruleProposal(let proposal):
            RuleProposalCard(item: item, proposal: proposal, store: store, actions: actions)
        case .secretRequest(let request):
            SecretRequestCard(item: item, request: request, store: store, actions: actions)
        case .connectionTest(let test):
            ConnectionTestCard(test: test, actions: actions)
        case .summaryDivider(let divider):
            SummaryDividerView(item: item, divider: divider, store: store)
        case .notice(let notice):
            NoticeView(item: item, notice: notice, store: store)
        case .unknown:
            Text(item.base.fallbackText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("assistant-fallback")
        }
    }
}

// MARK: - Shared parts

/// A pointer at one real thing, labelled by the server. Greyed and inert when it is gone or of a
/// kind this app does not know.
struct AssistantChipView: View {
    let chip: AssistantChip
    let actions: AssistantItemActions

    var body: some View {
        let target = AssistantChipTarget(chip)
        Button {
            actions.openChip(chip)
        } label: {
            HStack(spacing: 4) {
                if chip.kind == .event, let color = chip.color {
                    Circle().fill(Color(hexString: color) ?? .accentColor).frame(width: 8, height: 8)
                } else {
                    Image(systemName: AssistantSymbols.chip(chip.kind)).imageScale(.small)
                }
                Text(chip.label).lineLimit(1)
                if case .link(let url) = target {
                    let address = AssistantPresentation.linkAddress(url)
                    if !chip.label.contains(address) {
                        Text(address).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
                if chip.missing {
                    Text("no longer exists").foregroundStyle(.tertiary)
                }
            }
            .font(.footnote)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(target.opens ? Color.accentColor : Color.secondary)
            .background(Capsule().fill(Color.secondary.opacity(0.12)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!target.opens)
        .accessibilityLabel(chip.missing ? "\(chip.label), no longer exists" : chip.label)
    }
}

/// Chips that wrap onto as many lines as they need.
struct AssistantChipFlow: View {
    let chips: [AssistantChip]
    let actions: AssistantItemActions

    var body: some View {
        if !chips.isEmpty {
            AssistantFlowLayout(spacing: 6) {
                ForEach(Array(chips.enumerated()), id: \.offset) { _, chip in
                    AssistantChipView(chip: chip, actions: actions)
                }
            }
        }
    }
}

/// Places its children left to right, wrapping to a new line when the width runs out.
struct AssistantFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .greatestFiniteMagnitude
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0 && x + size.width > width {
                y += lineHeight + spacing
                x = 0
                lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if x > bounds.minX && x + size.width > bounds.maxX {
                y += lineHeight + spacing
                x = bounds.minX
                lineHeight = 0
            }
            subview.place(
                at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: min(size.width, bounds.width), height: nil))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

/// Every warning, above the buttons, danger first. A danger warning is a filled red box with a
/// stop sign that no layout can shrink away.
struct AssistantWarningsView: View {
    let warnings: [AssistantItemWarning]

    var body: some View {
        if !warnings.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(AssistantPresentation.orderedWarnings(warnings).enumerated()), id: \.offset) {
                    _, warning in
                    let danger = warning.level == .danger
                    Label {
                        Text(warning.text)
                            .font(danger ? .subheadline.weight(.semibold) : .subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: danger ? AssistantSymbols.danger : AssistantSymbols.warning)
                    }
                    .foregroundStyle(danger ? Color.white : Color.orange)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 10).fill(danger ? Color.red : Color.orange.opacity(0.12))
                    )
                    .accessibilityLabel(danger ? "Danger: \(warning.text)" : "Warning: \(warning.text)")
                }
            }
        }
    }
}

/// The buttons of a waiting item, in the server's order, styled as it says. Answered, the item
/// shows its state instead.
struct AssistantItemButtons: View {
    let item: AssistantItem
    let store: AssistantChatStore
    var onPress: (@MainActor (AssistantItemAction) -> Void)?

    var body: some View {
        let actions = item.actions
        VStack(alignment: .leading, spacing: 6) {
            if !actions.isEmpty {
                AssistantFlowLayout(spacing: 8) {
                    ForEach(actions, id: \.id) { action in
                        button(action)
                    }
                }
                .overlay(alignment: .trailing) {
                    if store.busyItems.contains(item.id) { ProgressView().padding(.trailing, 4) }
                }
            }
            if let error = store.itemErrors[item.id] {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder
    private func button(_ action: AssistantItemAction) -> some View {
        let enabled = store.isEnabled(action, on: item)
        let press = {
            if let onPress { onPress(action) } else { Task { await store.answer(item, with: action) } }
        }
        switch action.style {
        case .primary:
            Button(action.label, action: press).buttonStyle(.borderedProminent).disabled(!enabled)
        case .destructive:
            Button(action.label, role: .destructive, action: press).buttonStyle(.bordered).disabled(!enabled)
        default:
            Button(action.label, action: press).buttonStyle(.bordered).disabled(!enabled)
        }
    }
}

/// "Approved on iPhone, 14:02" under an item that no longer waits.
struct AssistantStateLine: View {
    let state: AssistantWaitingState
    let answer: AssistantItemAnswer?

    var body: some View {
        if let line = AssistantPresentation.stateLine(state: state, answer: answer) {
            Text(line).font(.footnote).foregroundStyle(.secondary)
        }
    }
}

/// A card's frame: a title line and its body, outlined.
struct AssistantCard<Content: View>: View {
    let title: String
    var systemImage: String?
    var danger = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
            } icon: {
                if let systemImage { Image(systemName: systemImage) }
            }
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(uiColor: .secondarySystemBackground)))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(danger ? Color.red : Color.secondary.opacity(0.25), lineWidth: danger ? 2 : 1))
    }
}

// MARK: - Messages

struct UserMessageView: View {
    let message: UserMessageItem
    let actions: AssistantItemActions

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            Text(message.text)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .foregroundStyle(.white)
                .background(RoundedRectangle(cornerRadius: 16).fill(Color.accentColor))
                .textSelection(.enabled)
            ForEach(Array(message.attachments.enumerated()), id: \.offset) { _, attachment in
                Button {
                    actions.openAttachment(attachment)
                } label: {
                    Label(attachment.filename, systemImage: "paperclip").font(.footnote)
                }
                .buttonStyle(.plain)
                .foregroundStyle(attachment.id == nil ? Color.secondary : Color.accentColor)
                .disabled(attachment.id == nil)
            }
            AssistantChipFlow(chips: message.chips, actions: actions)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 40)
    }
}

/// The assistant's words: restricted Markdown, chips in place as tappable runs, links that show
/// their address before opening (`openLink`). No image, nothing loaded.
struct AssistantTextView: View {
    let text: AssistantTextItem
    let actions: AssistantItemActions

    var body: some View {
        let blocks = AssistantMarkdown.parse(text.text, chipLabels: text.chips.map(\.label))
        let placed = AssistantMarkdown.chipIndices(blocks)
        let unplaced = text.chips.enumerated().filter { !placed.contains($0.offset) }.map(\.element)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
            if text.streaming {
                ProgressView().controlSize(.small)
            }
            AssistantChipFlow(chips: unplaced, actions: actions)
            if !text.sources.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(sourcesLine)
                        .font(.caption).foregroundStyle(.secondary)
                    AssistantChipFlow(chips: text.sources, actions: actions)
                }
            }
        }
        .environment(\.openURL, OpenURLAction { url in route(url) })
        .padding(.trailing, 24)
    }

    /// "From 3 mails" when every source is a mail, else counted as sources.
    private var sourcesLine: String {
        let count = text.sources.count
        let mails = text.sources.allSatisfy { $0.kind == .mail || $0.kind == .thread }
        let noun = mails ? (count == 1 ? "mail" : "mails") : (count == 1 ? "source" : "sources")
        return "From \(count) \(noun)"
    }

    @ViewBuilder
    private func blockView(_ block: AssistantMarkdown.Block) -> some View {
        switch block {
        case .paragraph(let runs):
            Text(attributed(runs)).textSelection(.enabled)
        case .list(let ordered, let start, let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, runs in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(ordered ? "\(start + index)." : "•").foregroundStyle(.secondary)
                        Text(attributed(runs)).textSelection(.enabled)
                    }
                }
            }
        case .code(let code):
            Text(code)
                .font(.callout.monospaced())
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.12)))
                .textSelection(.enabled)
        }
    }

    /// A chip in the text is a link to `mv-chip:N`, which only `route` understands; a model's own
    /// link with that scheme never gets here (`AssistantMarkdown.allowedURL`).
    private func attributed(_ runs: [AssistantMarkdown.Run]) -> AttributedString {
        var result = AttributedString()
        for (index, run) in runs.enumerated() {
            var part = AttributedString(run.text)
            var font = Font.body
            if run.code { font = .body.monospaced() }
            if run.bold { font = font.bold() }
            if run.italic { font = font.italic() }
            part.font = font
            if let index = run.chip, index < text.chips.count {
                let chip = text.chips[index]
                if AssistantChipTarget(chip).opens {
                    part.link = URL(string: "mv-chip:\(index)")
                } else {
                    part.foregroundColor = .secondary
                }
                part.font = font.weight(.semibold)
            } else if let link = run.link {
                part.link = link
            }
            result += part
            if let link = run.link, run.chip == nil, index + 1 == runs.count || runs[index + 1].link != link {
                result += linkAddress(link, words: runs[..<(index + 1)])
            }
        }
        return result
    }

    /// Where a link leads, after its last run, unless its words already say so: two links with the
    /// same words, or to one site, are told apart before either is opened.
    private func linkAddress(_ link: URL, words: ArraySlice<AssistantMarkdown.Run>) -> AttributedString {
        let text = words.reversed().prefix(while: { $0.link == link }).reversed().map(\.text).joined()
        let address = AssistantPresentation.linkAddress(link)
        guard !text.contains(address) else { return AttributedString() }
        var suffix = AttributedString(" (\(address))")
        suffix.font = .footnote
        suffix.foregroundColor = .secondary
        return suffix
    }

    private func route(_ url: URL) -> OpenURLAction.Result {
        if url.scheme == "mv-chip", let index = Int(url.absoluteString.dropFirst("mv-chip:".count)),
            index < text.chips.count
        {
            actions.openChip(text.chips[index])
        } else {
            actions.openLink(url)
        }
        return .handled
    }
}

// MARK: - Work shown

/// One quiet line while it works ("Searching your mail for heater"); afterwards the whole in one
/// line, unfolding into its steps.
struct ActivityView: View {
    let item: AssistantItem
    let activity: ActivityItem
    let store: AssistantChatStore
    let actions: AssistantItemActions

    var body: some View {
        let unfolds = AssistantPresentation.activityUnfolds(activity)
        let open = unfolds && store.unfolded.contains(item.id)
        VStack(alignment: .leading, spacing: 6) {
            Button {
                if unfolds { store.toggleUnfolded(item.id) }
            } label: {
                HStack(spacing: 6) {
                    if activity.state == .running {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "eye").imageScale(.small)
                    }
                    Text(activity.summary).multilineTextAlignment(.leading)
                    if activity.steps.contains(where: \.external) {
                        Image(systemName: AssistantSymbols.external).imageScale(.small)
                            .accessibilityLabel("Sent outside this server")
                    }
                    if unfolds {
                        Image(systemName: open ? "chevron.up" : "chevron.down").imageScale(.small)
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!unfolds)
            if open {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(activity.steps, id: \.id) { step in
                        let failed = step.state == .failed
                        VStack(alignment: .leading, spacing: 4) {
                            Label {
                                Text(step.sentence)
                            } icon: {
                                Image(
                                    systemName: failed
                                        ? "xmark.circle.fill"
                                        : step.external ? AssistantSymbols.external : "circle.fill"
                                )
                                .imageScale(.small)
                                .foregroundStyle(failed ? Color.red : Color.secondary)
                            }
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            if failed, let error = step.error {
                                Text(error).font(.footnote).foregroundStyle(.red).padding(.leading, 24)
                            }
                            AssistantChipFlow(chips: step.chips, actions: actions)
                        }
                    }
                }
                .padding(.leading, 8)
            }
        }
    }
}

/// Changes made, one line each. The changes one call made to many things of a kind are one line
/// with one Undo, unfolding to the things it names (`AssistantPresentation.receiptLines`). A failed
/// line says what did not happen and why.
struct ReceiptView: View {
    let item: AssistantItem
    let receipt: ReceiptItem
    let store: AssistantChatStore
    let actions: AssistantItemActions

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(AssistantPresentation.receiptLines(receipt.rows)) { line in
                lineView(line)
            }
            if let error = store.itemErrors[item.id] {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.secondary.opacity(0.25)))
    }

    private func lineView(_ line: AssistantReceiptLine) -> some View {
        let row = line.first
        let unfolded = store.unfolded.contains(line.id)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: row.status == .failed ? "xmark.circle.fill" : AssistantSymbols.receipt(row.icon))
                .foregroundStyle(row.status == .failed ? Color.red : Color.green)
            VStack(alignment: .leading, spacing: 4) {
                Text(line.sentence)
                    .strikethrough(line.isUndone)
                    .foregroundStyle(line.isUndone ? .secondary : .primary)
                if let error = row.error, row.status == .failed {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
                if line.isUndone {
                    Text("Undone").font(.footnote).foregroundStyle(.secondary)
                }
                if line.isFolded {
                    Button {
                        store.toggleUnfolded(line.id)
                    } label: {
                        Label(
                            unfolded ? "Hide Them" : "Show All \(line.rows.count)",
                            systemImage: unfolded ? "chevron.up" : "chevron.down")
                    }
                    .buttonStyle(.plain)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    if unfolded { AssistantChipFlow(chips: line.chips, actions: actions) }
                } else {
                    AssistantChipFlow(chips: row.chips, actions: actions)
                }
            }
            Spacer(minLength: 0)
            if !line.isFolded, row.canUndo, row.undoUntil != nil {
                // A send's undo window closes by the clock, with no event from the server.
                // The closed button keeps its space, so the row's measured height holds.
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let open = row.offersUndo(at: context.date)
                    undoButton(line, title: "Undo")
                        .opacity(open ? 1 : 0)
                        .disabled(!open)
                        .accessibilityHidden(!open)
                }
            } else {
                let undoable = line.undoable(at: .now)
                if !undoable.isEmpty {
                    undoButton(
                        line,
                        title: line.isFolded && undoable.count < line.rows.count ? "Undo \(undoable.count)" : "Undo")
                }
            }
        }
        .font(.subheadline)
    }

    private func undoButton(_ line: AssistantReceiptLine, title: String) -> some View {
        Button(title) {
            let ids = line.undoable(at: .now).map(\.id)
            Task { await store.undo(item, rowIds: ids) }
        }
        .font(.footnote)
        .disabled(store.busyItems.contains(item.id))
    }
}

// MARK: - Waiting for a yes

struct ConfirmationCard: View {
    let item: AssistantItem
    let confirmation: ConfirmationItem
    let store: AssistantChatStore
    let actions: AssistantItemActions

    var body: some View {
        let open = confirmation.state == .open
        AssistantCard(
            title: confirmation.title, systemImage: "hand.raised",
            danger: AssistantPresentation.hasDanger(confirmation.warnings)
        ) {
            ForEach(confirmation.rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if confirmation.selectable && open {
                        Button {
                            store.toggleTick(row.id, in: item.id)
                        } label: {
                            Image(systemName: store.isTicked(row.id, in: item.id) ? "checkmark.square.fill" : "square")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(store.isTicked(row.id, in: item.id) ? "Ticked" : "Not ticked")
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.sentence).fixedSize(horizontal: false, vertical: true)
                        ForEach(Array(row.changes.enumerated()), id: \.offset) { _, change in
                            FieldChangeLine(change: change)
                        }
                        AssistantChipFlow(chips: Array(row.chips.prefix(5)), actions: actions)
                        if let more = AssistantPresentation.moreLine(
                            shown: min(row.chips.count, 5), total: row.totalCount)
                        {
                            Text(more).font(.footnote).foregroundStyle(.secondary)
                        }
                        if let outcome = row.outcomeText {
                            Text(outcome).font(.footnote).foregroundStyle(
                                row.outcome == .failed ? Color.red : Color.secondary)
                        }
                    }
                }
            }
            AssistantWarningsView(warnings: confirmation.warnings)
            AssistantItemButtons(item: item, store: store)
            AssistantStateLine(state: confirmation.state, answer: confirmation.answer)
        }
    }
}

/// "Time: Thu 14:00, becomes Fri 10:00", old and new as the server wrote them.
struct FieldChangeLine: View {
    let change: FieldChange

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(change.label).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let before = change.before {
                    Text(before).strikethrough().foregroundStyle(.secondary)
                }
                if change.before != nil && change.after != nil {
                    Image(systemName: "arrow.right").imageScale(.small).foregroundStyle(.secondary)
                }
                if let after = change.after {
                    Text(after)
                } else {
                    Text("cleared").foregroundStyle(.secondary)
                }
            }
            .font(.footnote)
        }
    }
}

/// The whole mail before anything leaves: sender (changeable among the server's options),
/// recipients with the unknown ones marked, subject, text, attachments.
struct SendPreviewCard: View {
    let item: AssistantItem
    let preview: SendPreviewItem
    let store: AssistantChatStore
    let actions: AssistantItemActions

    var body: some View {
        let open = preview.state == .open
        let sender = store.sender(of: item) ?? preview.fromIdentity
        AssistantCard(
            title: preview.subject.isEmpty ? "(no subject)" : preview.subject, systemImage: "paperplane",
            danger: AssistantPresentation.hasDanger(preview.warnings)
        ) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text("From").foregroundStyle(.secondary)
                    if open && preview.fromOptions.count > 1 {
                        Menu {
                            ForEach(preview.fromOptions, id: \.self) { option in
                                Button(identityLine(option)) { store.chooseSender(option, for: item.id) }
                            }
                        } label: {
                            Text(identityLine(sender)).underline()
                        }
                    } else {
                        Text(identityLine(sender))
                    }
                }
                recipients("To", preview.to)
                recipients("Cc", preview.cc)
                recipients("Bcc", preview.bcc)
            }
            .font(.footnote)
            if let reply = preview.inReplyTo {
                AssistantChipView(chip: reply, actions: actions)
            }
            Text(preview.bodyText)
                .font(.subheadline)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(preview.attachments.enumerated()), id: \.offset) { _, attachment in
                Label(attachment.filename, systemImage: "paperclip").font(.footnote)
            }
            AssistantWarningsView(warnings: preview.warnings)
            AssistantItemButtons(item: item, store: store) { action in
                Task {
                    let updated = await store.answer(item, with: action)
                    if action.id == "edit", updated != nil, let draft = preview.draftMessageId {
                        actions.editDraft(draft)
                    }
                }
            }
            AssistantStateLine(state: preview.state, answer: preview.answer)
        }
    }

    private func identityLine(_ identity: SendIdentity) -> String {
        identity.name.map { "\($0) <\(identity.address)>" } ?? identity.address
    }

    @ViewBuilder
    private func recipients(_ label: String, _ list: [SendRecipient]) -> some View {
        if !list.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(label).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(list.enumerated()), id: \.offset) { _, recipient in
                        HStack(spacing: 4) {
                            Text(recipient.name.map { "\($0) <\(recipient.address)>" } ?? recipient.address)
                            if !recipient.known {
                                Text("Not in contacts").font(.caption2.weight(.semibold)).foregroundStyle(.orange)
                            }
                        }
                    }
                }
            }
        }
    }
}

/// A change to the rules, each rule as a sentence, its test result as real mails, every warning
/// above Accept. The rule data unfolds under Show Details.
struct RuleProposalCard: View {
    let item: AssistantItem
    let proposal: RuleProposalItem
    let store: AssistantChatStore
    let actions: AssistantItemActions

    var body: some View {
        let details = store.unfolded.contains(item.id)
        AssistantCard(
            title: proposal.title, systemImage: AssistantSymbols.chip(.rule),
            danger: AssistantPresentation.hasDanger(proposal.warnings)
        ) {
            ForEach(Array(proposal.rules.enumerated()), id: \.offset) { _, rule in
                VStack(alignment: .leading, spacing: 4) {
                    Text(rule.name).font(.subheadline.weight(.semibold))
                    if let before = rule.sentenceBefore, rule.sentenceAfter != nil, before != rule.sentenceAfter {
                        Text(before).strikethrough().foregroundStyle(.secondary).font(.subheadline)
                    }
                    if let sentence = rule.sentenceAfter ?? rule.sentenceBefore {
                        Text(sentence)
                            .font(.subheadline)
                            .strikethrough(rule.change == .removed)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if details {
                        if !rule.diff.isEmpty {
                            RuleDiffView(rows: rule.diff)
                        } else if let json = rule.textAfter ?? rule.textBefore {
                            Text(json).font(.caption.monospaced()).textSelection(.enabled)
                        }
                    }
                }
            }
            AssistantChipFlow(chips: proposal.accounts, actions: actions)
            if let test = proposal.test {
                VStack(alignment: .leading, spacing: 4) {
                    Text(
                        "Would have caught \(test.matchedAfter) of your last \(test.sampleSize) mails (now: \(test.matchedBefore))"
                    )
                    .font(.footnote)
                    AssistantChipFlow(chips: test.examples, actions: actions)
                }
            }
            AssistantWarningsView(warnings: proposal.warnings)
            Button(details ? "Hide Details" : "Show Details") { store.toggleUnfolded(item.id) }
                .font(.footnote)
            AssistantItemButtons(item: item, store: store)
            AssistantStateLine(state: proposal.state, answer: proposal.answer)
        }
    }
}

/// The assistant needs a value only the person has: a secure field and Save. The value lives in
/// the field until Save sends it on the secret route, then the field is emptied.
struct SecretRequestCard: View {
    let item: AssistantItem
    let request: SecretRequestItem
    let store: AssistantChatStore
    let actions: AssistantItemActions

    @State private var value = ""

    var body: some View {
        AssistantCard(title: request.prompt, systemImage: AssistantSymbols.keys) {
            if request.state == .open {
                SecureField(request.fieldLabel, text: $value)
                    .textContentType(.password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.done)
                    .onSubmit(save)
                HStack {
                    Button("Save", action: save)
                        .buttonStyle(.borderedProminent)
                        .disabled(value.isEmpty || store.busyItems.contains(item.id))
                    AssistantItemButtons(item: item, store: store)
                }
                Text("Passwords go in the key field, never in the message.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Label(request.secretName, systemImage: AssistantSymbols.keys).font(.subheadline)
                AssistantStateLine(state: request.state, answer: nil)
            }
            if let help = request.helpUrl.flatMap(AssistantMarkdown.allowedURL) {
                Button(request.helpLabel ?? help.absoluteString) { actions.openLink(help) }
                    .font(.footnote)
            }
            if let error = store.itemErrors[item.id] {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
        .onDisappear { value = "" }
    }

    private func save() {
        let entered = value
        guard !entered.isEmpty else { return }
        Task {
            if await store.saveSecret(name: request.secretName, value: entered, for: item.id) { value = "" }
        }
    }
}

/// A sign-in test, one row per half, and on success the account and its first sync.
struct ConnectionTestCard: View {
    let test: ConnectionTestItem
    let actions: AssistantItemActions

    var body: some View {
        AssistantCard(title: test.title, systemImage: "powerplug") {
            ForEach(Array(test.rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if row.status == .pending && test.state == .running {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: AssistantSymbols.connectionStatus(row.status))
                            .foregroundStyle(row.status == .ok ? .green : row.status == .failed ? .red : .secondary)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.host.map { "\(row.label), \($0)" } ?? row.label).font(.subheadline.weight(.medium))
                        Text(row.text).font(.footnote).foregroundStyle(row.status == .failed ? .red : .secondary)
                    }
                }
            }
            if test.state == .passed, let account = test.account {
                if let synced = test.foldersSynced, let total = test.foldersTotal, total > 0 {
                    ProgressView(value: Double(min(synced, total)), total: Double(total))
                }
                AssistantChipView(chip: account, actions: actions)
            }
        }
    }
}

// MARK: - Lines from the app

struct SummaryDividerView: View {
    let item: AssistantItem
    let divider: SummaryDividerItem
    let store: AssistantChatStore

    var body: some View {
        let open = store.unfolded.contains(item.id)
        // The rule sits above the text so the sentence gets the full width rather than a narrow
        // column between two rules.
        VStack(spacing: 6) {
            Divider()
            Text(divider.text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let note = divider.note {
                Text(note).font(.caption2).foregroundStyle(.tertiary).multilineTextAlignment(.center)
            }
            Button(open ? "Hide Summary" : "Show Summary") { store.toggleUnfolded(item.id) }.font(.caption)
            if open {
                Text(divider.summary).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

struct NoticeView: View {
    let item: AssistantItem
    let notice: NoticeItem
    let store: AssistantChatStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(notice.text).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: symbol)
            }
            .font(.subheadline)
            .foregroundStyle(tint)
            AssistantItemButtons(item: item, store: store)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(tint.opacity(0.1)))
    }

    private var symbol: String {
        switch notice.level {
        case .error: return "xmark.octagon"
        case .warning: return "exclamationmark.triangle"
        default: return "info.circle"
        }
    }

    private var tint: Color {
        switch notice.level {
        case .error: return .red
        case .warning: return .orange
        default: return .secondary
        }
    }
}

extension Color {
    /// A `#rrggbb` colour, as a calendar's colour arrives.
    init?(hexString: String) {
        var text = hexString.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count >= 6, let value = UInt64(text.prefix(6), radix: 16) else { return nil }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255)
    }
}
