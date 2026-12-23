import MailVerdictKit
import SwiftUI

/// One card of the invitations list: the calendar's dot and the title (a tap opens the event or
/// the mail) with "Not now" beside the title alone; under it, across the card's whole width, the
/// lines about when, how soon, how it repeats, where and from whom, the overlap in amber, and the
/// buttons that decide it. Every line wraps instead of being cut. At large text the buttons stand
/// one under the other.
struct CalendarInvitationRow: View {
    let row: MVInvitationRow
    let offline: Bool
    let working: Bool
    /// The confirmation for this row is being prepared or shown.
    let answering: Bool
    /// The answer pressed on this row, while its confirmation is prepared.
    let preparing: MVInvitationRow.Button?
    /// Another row's answer is under way: this row's answers wait for it.
    let answersWait: Bool
    let act: (MVInvitationRow.Button) -> Void
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                header
                Button(action: open) { lines }
                    .buttonStyle(.plain)
                    .disabled(row.opens == .nothing)
                    .accessibilityHidden(true)
            }
            if let overlap = row.overlap { overlapLine(overlap) }
            if let failure = row.failure {
                Text(failure).font(.subheadline).foregroundStyle(MVPalette.destructive)
                    .fixedSize(horizontal: false, vertical: true)
            }
            CalendarInvitationButtons(
                buttons: row.buttons, offline: offline, busy: working || answering, preparing: preparing,
                answersWait: answersWait, act: act)
        }
        .padding(.vertical, 6)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button(action: open) { title }
                .buttonStyle(.plain)
                .disabled(row.opens == .nothing)
                .accessibilityHint(row.opens == .nothing ? "" : "Opens it")
            Spacer(minLength: 4)
            if let aside = row.aside { asideButton(aside) }
        }
    }

    private var title: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let hex = row.colorHex {
                Circle().fill(MVPalette.calendarColor(hex: hex)).frame(width: 10, height: 10)
                    .accessibilityHidden(true)
            }
            Text(row.title).font(.headline).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .contentShape(Rectangle())
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(row.lines.enumerated()), id: \.offset) { index, line in
                lineView(line, first: index == 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func lineView(_ line: MVInvitationLine, first: Bool) -> some View {
        let text = Text(EventEmphasis.paragraph(line.text, bold: line.bold))
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        if first, let pill = row.pill {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                text
                CalendarInvitationPill(pill: pill)
            }
        } else {
            text
        }
    }

    private func asideButton(_ button: MVInvitationRow.Button) -> some View {
        Button(button.title) { act(button) }
            .buttonStyle(.borderless)
            .font(.subheadline)
            .fixedSize()
            .disabled(offline || working)
    }

    private func overlapLine(_ overlap: MVInvitationLine) -> some View {
        Label {
            Text(EventEmphasis.paragraph(overlap.text, bold: overlap.bold))
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle")
        }
        .font(.subheadline)
        .foregroundStyle(MVPalette.calendarWaits)
    }
}

/// "in 1 h 28 min" in blue, "Now · 28 min left" in red: the event page's and search's pill.
struct CalendarInvitationPill: View {
    let pill: MVEventPage.Pill

    var body: some View {
        let color = pill.tone == .now ? MVPalette.calendarNow : MVPalette.calendarSoon
        return Text(pill.text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
            .fixedSize()
    }
}

/// The deciding buttons of a card, side by side while they fit, one under the other at large text.
/// Each is its own button style, so in a list row a tap reaches only the button pressed.
struct CalendarInvitationButtons: View {
    let buttons: [MVInvitationRow.Button]
    let offline: Bool
    let busy: Bool
    /// Shows a spinner in place of its words, keeping its colour and width.
    let preparing: MVInvitationRow.Button?
    let answersWait: Bool
    let act: (MVInvitationRow.Button) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { items }
            VStack(alignment: .leading, spacing: 8) { items }
        }
    }

    private var items: some View {
        ForEach(Array(buttons.enumerated()), id: \.offset) { index, button in
            item(button, first: index == 0)
        }
    }

    private func title(_ button: MVInvitationRow.Button) -> some View {
        Text(button.title).fontWeight(.semibold).lineLimit(1).fixedSize()
            .opacity(button == preparing ? 0 : 1)
            .overlay { if button == preparing { ProgressView().controlSize(.small) } }
            .frame(maxWidth: .infinity)
    }

    /// The pressed answer keeps its colour while it works; a second press on it is ignored by the
    /// screen, which answers one row at a time.
    private func isDisabled(_ button: MVInvitationRow.Button) -> Bool {
        guard button != preparing else { return false }
        return busy || (offline && button.needsConnection) || (answersWait && Self.isAnswer(button))
    }

    @ViewBuilder
    private func item(_ button: MVInvitationRow.Button, first: Bool) -> some View {
        let label = title(button)
        let disabled = isDisabled(button)
        if first && !Self.isAnswer(button) {
            Button {
                act(button)
            } label: {
                label
            }
            .buttonStyle(.borderedProminent)
            .disabled(disabled)
        } else {
            Button {
                act(button)
            } label: {
                label
            }
            .buttonStyle(.bordered)
            .tint(Self.tint(button))
            .disabled(disabled)
        }
    }

    private static func isAnswer(_ button: MVInvitationRow.Button) -> Bool {
        button == .accept || button == .tentative || button == .decline
    }

    private static func tint(_ button: MVInvitationRow.Button) -> Color {
        switch button {
        case .accept: return MVPalette.calendarAccepted
        case .tentative: return MVPalette.calendarWaits
        case .decline: return MVPalette.destructive
        default: return MVPalette.tint
        }
    }
}

/// "4 invitations wait for you" above the List and the grids: amber, with the chevron of
/// something that opens, and one line at every text size so nothing above the calendar changes
/// height with the text size or the count.
struct CalendarInvitationsLine: View {
    let text: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(systemName: "envelope").accessibilityHidden(true)
                Text(text).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).accessibilityHidden(true)
            }
            .font(.subheadline)
            .foregroundStyle(MVPalette.calendarWaits)
            .padding(.horizontal, 12)
            .frame(minHeight: 40)
            .background(MVPalette.calendarWaits.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(MVPalette.calendarWaitsOutline, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .accessibilityHint("Opens the invitations")
    }
}
