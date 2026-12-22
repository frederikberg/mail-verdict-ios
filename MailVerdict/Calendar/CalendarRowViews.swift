import MailVerdictKit
import SwiftUI

/// One row of the calendar's List, drawn from its row model. Every kind reserves the same lines
/// whatever it holds (`lineLimit(_:reservesSpace:)`), so one height per kind and text size is the
/// truth for every row of that kind.
struct CalendarRowView: View {
    let row: MVCalendarRow
    var showsDetail = true

    var body: some View {
        switch row {
        case .month(_, let title):
            CalendarMonthRow(title: title)
        case .dayHeader(let header):
            CalendarDayHeaderRow(header: header)
        case .event(let event):
            CalendarEventRowView(row: event, showsDetail: showsDetail)
        case .nowLine(let time):
            CalendarNowLineRow(time: time)
        case .emptyDay(_, let text):
            CalendarEmptyDayRow(text: text)
        case .notLoaded(let notLoaded):
            CalendarNotLoadedRow(row: notLoaded)
        case .edge(_, let text):
            CalendarEdgeRow(text: text)
        }
    }

    /// The fullest row of each kind, every reserved line filled: what each kind's one height is
    /// measured from.
    static func measurementSamples(for kind: MVCalendarRowKind) -> [MVCalendarRow] {
        let day = MVCalendarDay(year: 2026, month: 12, day: 23)
        let month = MVCalendarMonth(year: 2027, month: 3)
        switch kind {
        case .month:
            return [.month(month, title: "September 2027")]
        case .dayHeader:
            return [
                .dayHeader(
                    MVCalendarDayHeaderRow(
                        day: day, title: "Wednesday 23 September 2027", relative: "in 23 days", isToday: false)),
                .dayHeader(
                    MVCalendarDayHeaderRow(
                        day: day, title: "Tomorrow · Wednesday 23 September", relative: nil, isToday: false)),
            ]
        case .event:
            return [
                .event(
                    MVCalendarEventRow(
                        key: MVEventKey(objectId: "sample", recurrenceId: nil), day: day, timeTop: "12:30 PM",
                        timeBottom: "until Tue 12:00 AM", colorHex: "#2563eb", bar: .solid,
                        title: "Design review: navigation", isStruck: false, isDimmed: false,
                        isRegularWeight: false, detailSymbol: "mappin.and.ellipse",
                        detail: "Room Kopenhagen, 3rd floor", detailTone: .plain, pill: "Now, 2 h 30 min left",
                        pillTone: .now, repeats: true))
            ]
        case .nowLine:
            return [.nowLine(time: "12:02 PM")]
        case .emptyDay:
            return [.emptyDay(day, text: "Nothing planned today")]
        case .notLoaded:
            return [
                .notLoaded(
                    MVCalendarNotLoadedRow(month: month, state: .loading, title: "Loading September…", text: nil)),
                .notLoaded(
                    MVCalendarNotLoadedRow(
                        month: month, state: .notSaved, title: "September 2027 is not saved on this phone.",
                        text: "It may hold events. They load when there is a connection.")),
                .notLoaded(
                    MVCalendarNotLoadedRow(
                        month: month, state: .failed, title: "September 2027 could not be loaded.",
                        text: "The calendar service failed to answer. Tap to try again.")),
            ]
        case .edge:
            return [
                .edge(
                    .end,
                    text:
                        "The list ends here, 24 months from September 2027. Later days open from the month strip above."
                )
            ]
        }
    }
}

private let timeColumnWidth: CGFloat = 64

struct CalendarMonthRow: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.title3.weight(.bold))
            .lineLimit(1)
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CalendarDayHeaderRow: View {
    let header: MVCalendarDayHeaderRow

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(header.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(header.isToday ? MVPalette.calendarNow : .secondary)
            if let relative = header.relative {
                Text(relative)
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

struct CalendarEventRowView: View {
    let row: MVCalendarEventRow
    var showsDetail = true

    private var color: Color { MVPalette.calendarColor(hex: row.colorHex) }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(row.timeTop)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(row.isDimmed ? .secondary : .primary)
                Text(row.timeBottom ?? " ")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: timeColumnWidth, alignment: .trailing)

            CalendarBar(style: row.bar, color: color)
                .frame(width: row.bar == .thin ? 2 : 4)
                .frame(maxHeight: .infinity)
                .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.body.weight(row.isRegularWeight ? .regular : .semibold))
                    .strikethrough(row.isStruck)
                    .lineLimit(1, reservesSpace: true)
                HStack(spacing: 4) {
                    if showsDetail, let symbol = row.detailSymbol {
                        Image(systemName: symbol).imageScale(.small)
                    }
                    Text(showsDetail ? (row.detail ?? " ") : " ")
                }
                .font(.subheadline)
                .foregroundStyle(detailStyle)
                .lineLimit(1, reservesSpace: true)
            }
            .foregroundStyle(row.isStruck ? .secondary : .primary)

            Spacer(minLength: 4)

            if let pill = row.pill, let tone = row.pillTone {
                CalendarPill(text: pill, tone: tone)
            } else if row.repeats {
                Image(systemName: "repeat")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .accessibilityLabel("Repeats")
            }
        }
        .opacity(row.isDimmed || row.isStruck ? 0.55 : 1)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var detailStyle: AnyShapeStyle {
        switch row.detailTone {
        case .plain, .waiting: AnyShapeStyle(.secondary)
        case .refused: AnyShapeStyle(MVPalette.destructive)
        }
    }
}

/// The colour bar left of a row: solid, outlined, striped or thin, always the calendar's colour.
struct CalendarBar: View {
    let style: MVCalendarEventRow.Bar
    let color: Color

    var body: some View {
        switch style {
        case .solid, .thin:
            Capsule().fill(color)
        case .outlined:
            Capsule().strokeBorder(color, lineWidth: 1.5)
        case .striped:
            Canvas { context, size in
                context.fill(
                    Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 2),
                    with: .color(color.opacity(0.3)))
                var y: CGFloat = 0
                while y < size.height {
                    context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 3)), with: .color(color))
                    y += 6
                }
            }
        }
    }
}

struct CalendarPill: View {
    let text: String
    let tone: MVCalendarEventRow.PillTone

    private var color: Color {
        switch tone {
        case .now: MVPalette.calendarNow
        case .soon: MVPalette.calendarSoon
        case .waits: MVPalette.calendarWaits
        }
    }

    var body: some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(color)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule())
    }
}

struct CalendarNowLineRow: View {
    let time: String

    var body: some View {
        HStack(spacing: 6) {
            Text(time)
                .font(.caption.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .frame(width: timeColumnWidth, alignment: .trailing)
            Rectangle().frame(height: 2)
        }
        .foregroundStyle(MVPalette.calendarNow)
        .padding(.horizontal, 16)
        .padding(.vertical, 2)
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Now, \(time)")
    }
}

struct CalendarEmptyDayRow: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.leading, 16 + timeColumnWidth + 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// A month the phone does not know: "Loading March…" with placeholders, "not saved on this
/// phone" while offline, or the server's refusal with a tap to try again.
struct CalendarNotLoadedRow: View {
    let row: MVCalendarNotLoadedRow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch row.state {
            case .loading:
                Label(row.title, systemImage: "arrow.triangle.2.circlepath")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                ForEach(0..<3, id: \.self) { _ in placeholder }
            case .notSaved, .failed:
                Text(row.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2, reservesSpace: true)
                if let text = row.text {
                    Text(text)
                        .font(.subheadline)
                        .foregroundStyle(
                            row.state == .failed ? AnyShapeStyle(MVPalette.destructive) : AnyShapeStyle(.secondary)
                        )
                        .lineLimit(3, reservesSpace: true)
                }
            }
        }
        .padding(.leading, row.state == .loading ? 16 : 16 + timeColumnWidth + 14)
        .padding(.trailing, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    private var placeholder: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 6).frame(width: timeColumnWidth - 8, height: 24)
            Capsule().frame(width: 3, height: 40)
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 6).frame(width: 180, height: 14)
                RoundedRectangle(cornerRadius: 6).frame(width: 110, height: 10)
            }
        }
        .foregroundStyle(Color(uiColor: .tertiarySystemFill))
        .accessibilityHidden(true)
    }
}

struct CalendarEdgeRow: View {
    let text: String

    var body: some View {
        VStack(spacing: 12) {
            Divider()
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(4, reservesSpace: true)
                .padding(.horizontal, 24)
        }
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
