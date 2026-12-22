import MailVerdictKit
import SwiftUI

/// One row of the contacts list: photo or initials, the shown name, one line under it, and a
/// birthday pill or (for someone from the mail) Add. Every row reserves the same two lines, so the
/// list can give every row one measured height.
struct ContactRowView: View {
    let data: MVContactRowData
    /// Whether the photo may load now; during a fast scroll rows draw initials and fill in on settle.
    var loadsPhoto = true
    /// Add for a recent correspondent; `nil` until the contact form exists, which greys the button.
    var onAdd: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            AvatarView(
                identity: data.avatarIdentity, displayName: data.title, photo: loadsPhoto ? data.photo : nil,
                diameter: 44)
            VStack(alignment: .leading, spacing: 2) {
                ContactMatchText(segments: data.titleSegments, fallback: data.title)
                    .font(.body)
                    .foregroundStyle(.primary)
                HStack(spacing: 4) {
                    if let symbol = data.subtitleSymbol {
                        Image(systemName: symbol).font(.caption)
                    }
                    ContactMatchText(segments: data.subtitleSegments, fallback: " ")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var trailing: some View {
        if data.isRecent {
            Button {
                onAdd?()
            } label: {
                Label("Add", systemImage: "plus")
                    .font(.subheadline.weight(.medium))
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .disabled(onAdd == nil)
        } else if let pill = data.birthdayPill {
            BirthdayPill(text: pill, isToday: data.birthdayIsToday)
        }
    }

    /// The row the height is measured from: every line it reserves filled, a pill beside it.
    static let measurementSample = MVContactRowData(
        item: .recent("measure"), avatarIdentity: "measure", title: "Measured Name",
        titleSegments: [MVTextSegment(text: "Measured Name", isBold: false)],
        subtitleSegments: [MVTextSegment(text: "measured.address@example.com", isBold: false)],
        subtitleSymbol: "building.2", birthdayPill: "today", birthdayIsToday: true, photo: nil, isRecent: false)
}

/// Text with the words a search found marked behind them.
struct ContactMatchText: View {
    let segments: [MVTextSegment]
    let fallback: String

    var body: some View {
        Text(attributed)
    }

    private var attributed: AttributedString {
        guard !segments.isEmpty else { return AttributedString(fallback) }
        var result = AttributedString()
        for segment in segments {
            var run = AttributedString(segment.text)
            if segment.isBold { run.backgroundColor = MVPalette.searchMatch }
            result += run
        }
        return result
    }
}

/// "today" in red, a weekday in the coming week in blue: the list's only colours on a row.
struct BirthdayPill: View {
    let text: String
    let isToday: Bool

    var body: some View {
        let tint = isToday ? MVPalette.birthdayToday : MVPalette.birthdaySoon
        Label(text, systemImage: "birthday.cake")
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(tint)
            .background(Capsule().fill(tint.opacity(0.15)))
            .accessibilityLabel(isToday ? "Birthday today" : "Birthday \(text)")
    }
}
