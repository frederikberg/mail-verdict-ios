import MailVerdictKit
import SwiftUI

/// One row of the contacts list: photo or initials, the shown name, one line under it, and a
/// birthday pill or (for someone from the mail) Add. Every row reserves the same lines, so the list
/// can give every row one measured height: two at the usual text sizes, and at the accessibility
/// sizes a name may take two lines of its own.
struct ContactRowView: View {
    let data: MVContactRowData
    /// Whether the photo may load now; during a fast scroll rows draw initials and fill in on settle.
    var loadsPhoto = true
    /// Add for a recent correspondent.
    var onAdd: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var avatarDiameter: CGFloat = 44

    var body: some View {
        HStack(spacing: 12) {
            AvatarView(
                identity: data.avatarIdentity, displayName: data.title, photo: loadsPhoto ? data.photo : nil,
                diameter: min(avatarDiameter, 64))
            VStack(alignment: .leading, spacing: 2) {
                ContactMatchText(segments: data.titleSegments, fallback: data.title)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                HStack(spacing: 4) {
                    if let symbol = data.subtitleSymbol {
                        Image(systemName: symbol).font(.caption)
                    }
                    ContactMatchText(segments: data.subtitleSegments, fallback: " ")
                        .accessibilityHidden(data.subtitleSegments.isEmpty)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var trailing: some View {
        if data.isRecent, let onAdd {
            Button(action: onAdd) {
                // At the accessibility sizes the plus alone; the word would be cut to "A…".
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                    if !dynamicTypeSize.isAccessibilitySize { Text("Add") }
                }
                .font(.subheadline.weight(.medium))
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .accessibilityLabel("Add to Contacts")
        } else if let pill = data.birthdayPill {
            // At the accessibility sizes the cake alone, in its colour: the word beside it would
            // cut the name, which is what the row is for.
            BirthdayPill(text: pill, isToday: data.birthdayIsToday, showsWord: !dynamicTypeSize.isAccessibilitySize)
        }
    }

    /// The row the height is measured from: every line it reserves filled (a name long enough to
    /// take the two lines the accessibility sizes allow), a pill beside it.
    static let measurementSample = MVContactRowData(
        item: .recent("measure"), avatarIdentity: "measure",
        title: "Measured Name With Enough Words To Fill Two Lines",
        titleSegments: [MVTextSegment(text: "Measured Name With Enough Words To Fill Two Lines", isBold: false)],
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
    var showsWord = true

    var body: some View {
        let tint = isToday ? MVPalette.birthdayToday : MVPalette.birthdaySoon
        // An HStack, not a Label: inside a list cell a Label keeps a column for its icon and leaves
        // a hole between the cake and the word.
        HStack(spacing: 4) {
            Image(systemName: "birthday.cake")
            if showsWord { Text(text) }
        }
        .font(.caption.weight(.semibold))
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .foregroundStyle(tint)
        .background(Capsule().fill(tint.opacity(0.15)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isToday ? "Birthday today" : "Birthday \(text)")
    }
}
