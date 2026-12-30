import MailVerdictKit
import SwiftUI

/// Says above the mail that a message was not sent, or may have been, until it is put away: here, in the
/// bell or on another device.
struct UnsentNoticeView: View {
    let notice: MVUnsentNotice
    let openAccounts: () -> Void
    let open: (UUID) -> Void
    let putAway: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(MVAddressBreaks.wrappable(notice.text)).fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(notice.text)
                if let outboxId = notice.outboxId {
                    Button {
                        open(outboxId)
                    } label: {
                        Text("Open").fontWeight(.semibold).frame(minWidth: 44, minHeight: 32, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("unsent-notice-open")
                }
                if notice.pointsToAccounts {
                    // The borderless style centres its label's lines unless the text itself says otherwise.
                    Button(action: openAccounts) {
                        Text("Open Account Settings").fontWeight(.semibold).multilineTextAlignment(.leading)
                    }
                }
            }
            Spacer(minLength: 0)
            Button("Put Away", systemImage: "xmark", action: putAway)
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44, alignment: .topTrailing)
                .contentShape(Rectangle())
                .accessibilityHint("On every device")
        }
        .font(.subheadline)
        // Two buttons in one list row each need their own target.
        .buttonStyle(.borderless)
        .foregroundStyle(notice.kind == .failed ? MVPalette.deadBannerText : Color.primary)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("unsent-notice")
    }

    static func background(_ notice: MVUnsentNotice) -> Color {
        notice.kind == .failed ? MVPalette.deadBannerBackground : Color(uiColor: .secondarySystemFill)
    }
}

/// The notices above a list's rows, each on a card of its own.
struct UnsentNoticeCards: View {
    let notices: [MVUnsentNotice]
    let openAccounts: () -> Void
    let open: (UUID) -> Void
    let putAway: (MVUnsentNotice) -> Void

    var body: some View {
        VStack(spacing: 8) {
            ForEach(notices) { notice in
                UnsentNoticeView(
                    notice: notice, openAccounts: openAccounts, open: open, putAway: { putAway(notice) }
                )
                .padding(12)
                .background(UnsentNoticeView.background(notice), in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}
