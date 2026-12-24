import MailVerdictKit
import SwiftUI

/// One row of the calendar's List, drawn from its row model. Every kind reserves the same lines
/// whatever it holds (`lineLimit(_:reservesSpace:)`), so one height per kind and text size is the
/// truth for every row of that kind. At the accessibility text sizes the rows stack their parts
/// instead of setting them side by side; that is still one layout per kind and size, measured once.
/// An event with a pill is a kind of its own because the stacked layout gives the pill a line.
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
            if notLoaded.state == .loading {
                CalendarLoadingMonthRow(row: notLoaded)
            } else {
                CalendarMissingMonthRow(row: notLoaded)
            }
        case .edge(_, let text):
            CalendarEdgeRow(text: text)
        case .truncated(_, let text):
            CalendarTruncatedRow(text: text)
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
            // The relative words come from the kit, at distances that give its longest forms.
            let far: [MVCalendarRow] = [23, 45, 700].map { distance -> MVCalendarRow in
                MVCalendarRow.dayHeader(
                    MVCalendarDayHeaderRow(
                        day: day, title: "Wednesday 23 September 2027",
                        relative: MVCalendarRelativeText.dayHeader(fromToday: distance), isToday: false))
            }
            let near = MVCalendarRow.dayHeader(
                MVCalendarDayHeaderRow(
                    day: day, title: "Tomorrow · Wednesday 23 September", relative: nil, isToday: false))
            return far + [near]
        case .event:
            return [eventSample(pill: false)]
        case .eventWithPill:
            return [eventSample(pill: true)]
        case .truncated:
            return [.truncated(month, text: "Some events may be missing in September 2027.")]
        case .nowLine:
            return [.nowLine(time: "12:02 PM")]
        case .emptyDay:
            return [.emptyDay(day, text: "Nothing known for this day yet")]
        case .notLoaded:
            return [
                .notLoaded(
                    MVCalendarNotLoadedRow(month: month, state: .loading, title: "Loading September…", text: nil))
            ]
        case .missingMonth:
            return [
                .notLoaded(
                    MVCalendarNotLoadedRow(
                        month: month, through: MVCalendarMonth(year: 2028, month: 12), state: .notSaved,
                        title: "September 2027 to December 2028 are not saved on this phone.",
                        text: "They may hold events. They load when there is a connection.")),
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
                        "The list ends here, 24 months from September 2027. For later days, open the month at the top and pick a day."
                )
            ]
        }
    }

    private static func eventSample(pill: Bool) -> MVCalendarRow {
        .event(
            MVCalendarEventRow(
                key: MVEventKey(objectId: "sample", recurrenceId: nil),
                day: MVCalendarDay(year: 2026, month: 12, day: 23),
                timeTop: "12:30 PM", timeBottom: "day 30/30", colorHex: "#2563eb", bar: .solid,
                title: "Design review: navigation", isStruck: false, isDimmed: false, isRegularWeight: false,
                detailSymbol: "mappin", detail: "until Tue 12:00 AM · Room Kopenhagen, 3rd floor, Büchel 12",
                detailTone: .plain, pill: pill ? MVCalendarRelativeText.pill(.running(minutesLeft: 150)) : nil,
                pillTone: pill ? .now : nil,
                repeats: true,
                timeLine: "12:30 PM – until Tue 12:00 AM"))
    }
}

/// The time column's width: as wide as the widest time this phone writes, at the current text
/// size, measured by the List's controller. Every row reads the same value, so the titles line up.
private struct CalendarTimeColumnWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = 64
}

extension EnvironmentValues {
    var calendarTimeColumnWidth: CGFloat {
        get { self[CalendarTimeColumnWidthKey.self] }
        set { self[CalendarTimeColumnWidthKey.self] = newValue }
    }
}

/// Where the List's columns sit, shared by every kind so text that belongs under a title starts
/// where the titles start.
enum CalendarRowMetrics {
    static let edge: CGFloat = 16
    static let spacing: CGFloat = 10
    static let barWidth: CGFloat = 4

    /// The leading edge of an event's title: past the time column and the colour bar, or past the
    /// bar alone in the stacked layout of the largest text sizes.
    static func titleLeading(timeColumn: CGFloat, stacked: Bool) -> CGFloat {
        stacked ? edge + barWidth + spacing : edge + timeColumn + spacing + barWidth + spacing
    }

    /// The time-column font of each line, which the controller measures the column with.
    static var timeTopFont: Font { .subheadline.weight(.semibold).monospacedDigit() }
    static var timeBottomFont: Font { .footnote.monospacedDigit() }
}

struct CalendarMonthRow: View {
    let title: String

    var body: some View {
        // One line at every size: a reserved second line would stand empty under every month.
        Text(title)
            .font(.title3.weight(.bold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, CalendarRowMetrics.edge)
            .padding(.top, 18)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

struct CalendarDayHeaderRow: View {
    let header: MVCalendarDayHeaderRow
    @Environment(\.dynamicTypeSize) private var typeSize

    private var titleText: Text {
        Text(header.title)
            .fontWeight(.semibold)
            .foregroundStyle(header.isToday ? MVPalette.calendarNow : .secondary)
    }

    /// The distance from today, its spaces unbreakable; led by two spaces where it runs on.
    private var relativeText: Text {
        guard let relative = header.relative else { return Text("") }
        let whole = relative.replacingOccurrences(of: " ", with: "\u{00A0}")
        return Text(typeSize.isAccessibilitySize ? "  \(whole)" : whole).foregroundStyle(.tertiary)
    }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                // One text, so "in 3 weeks" runs on after the date inside the header's two lines
                // instead of sitting under them on top of the first row; it never breaks inside.
                Text("\(titleText)\(relativeText)")
                    .lineLimit(2, reservesSpace: true)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    titleText.lineLimit(1)
                    if header.relative != nil { relativeText.lineLimit(1) }
                }
            }
        }
        .font(.subheadline)
        .padding(.horizontal, CalendarRowMetrics.edge)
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
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.calendarTimeColumnWidth) private var timeColumnWidth

    private var color: Color { MVPalette.calendarColor(hex: row.colorHex) }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                stacked
            } else {
                sideBySide
            }
        }
        .opacity(row.isDimmed || row.isStruck ? 0.55 : 1)
        .padding(.horizontal, CalendarRowMetrics.edge)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// Time column, bar, then the title sharing its line only with the marks, and the second line
    /// running to the edge.
    private var sideBySide: some View {
        HStack(alignment: .center, spacing: CalendarRowMetrics.spacing) {
            timeColumn
            bar
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    title.lineLimit(1, reservesSpace: true)
                    Spacer(minLength: 4)
                    // Rows with and without a pill are one height side by side.
                    CalendarRowMarks(row: row, reservesPillHeight: true)
                }
                detailLine.lineLimit(1, reservesSpace: true)
            }
        }
    }

    /// The largest text sizes: the time on one line with the repeat symbol at its end, the title
    /// with room for two lines, the second line, and the pill on a line of its own only on a row
    /// that has one (a kind of its own, `eventWithPill`).
    private var stacked: some View {
        HStack(alignment: .top, spacing: CalendarRowMetrics.spacing) {
            bar
            VStack(alignment: .leading, spacing: 2) {
                stackedTimeLine
                title.lineLimit(2, reservesSpace: true)
                detailLine.lineLimit(1, reservesSpace: true)
                stackedPill
            }
        }
    }

    private var stackedTimeLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(row.timeLine)
                .font(CalendarRowMetrics.timeTopFont)
                .foregroundStyle(row.isDimmed ? .secondary : .primary)
                .lineLimit(1)
                // Only the longest times at the very largest sizes come near the edge; smaller is
                // better there than a time without its minutes.
                .minimumScaleFactor(0.75)
            Spacer(minLength: 4)
            if row.repeats { CalendarRepeatMark() }
        }
    }

    @ViewBuilder
    private var stackedPill: some View {
        if let pill = row.pill, let tone = row.pillTone {
            CalendarPill(text: pill, tone: tone).padding(.top, 2)
        }
    }

    private var timeColumn: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(row.timeTop)
                .font(CalendarRowMetrics.timeTopFont)
                .foregroundStyle(row.isDimmed ? .secondary : .primary)
            Text(row.timeBottom ?? " ")
                .font(CalendarRowMetrics.timeBottomFont)
                .foregroundStyle(.secondary)
                // A space holding the line's height says nothing aloud.
                .accessibilityHidden(row.timeBottom == nil)
        }
        .lineLimit(1)
        .frame(width: timeColumnWidth, alignment: .trailing)
    }

    private var bar: some View {
        CalendarBar(style: row.bar, color: color)
            .frame(width: row.bar == .thin ? 2 : CalendarRowMetrics.barWidth)
            .frame(width: CalendarRowMetrics.barWidth)
            .frame(maxHeight: .infinity)
            .padding(.vertical, 2)
    }

    private var title: some View {
        Text(row.title)
            .font(.body.weight(row.isRegularWeight ? .regular : .semibold))
            .strikethrough(row.isStruck)
            .foregroundStyle(row.isStruck ? .secondary : .primary)
    }

    private var detailLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if showsDetail, let symbol = row.detailSymbol {
                Image(systemName: symbol).imageScale(.small)
            }
            Text(showsDetail ? (row.detail ?? " ") : " ")
                .accessibilityHidden(!showsDetail || row.detail == nil)
        }
        .font(.subheadline)
        .foregroundStyle(detailStyle)
    }

    private var detailStyle: AnyShapeStyle {
        switch row.detailTone {
        case .plain, .waiting: AnyShapeStyle(.secondary)
        case .refused: AnyShapeStyle(MVPalette.destructive)
        }
    }
}

/// The marks at the end of a row's title: the repeat symbol, then the pill. With
/// `reservesPillHeight` a row without a pill is as high as one with it, taking no width.
struct CalendarRowMarks: View {
    let row: MVCalendarEventRow
    var reservesPillHeight = false

    var body: some View {
        HStack(spacing: 6) {
            if row.repeats { CalendarRepeatMark() }
            if let pill = row.pill, let tone = row.pillTone {
                CalendarPill(text: pill, tone: tone)
            } else if reservesPillHeight {
                CalendarPill(text: " ", tone: .soon).hidden().frame(width: 0)
            }
        }
    }
}

struct CalendarRepeatMark: View {
    var body: some View {
        Image(systemName: "repeat")
            .font(.footnote)
            .foregroundStyle(.tertiary)
            .accessibilityLabel("Repeats")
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

    /// A pill that waits for the person carries the invitation's envelope and the amber outline,
    /// so it is told apart by shape where its hue stops standing out.
    var body: some View {
        HStack(spacing: 3) {
            if tone == .waits { Image(systemName: "envelope").imageScale(.small).accessibilityHidden(true) }
            Text(text)
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(color)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.15), in: Capsule())
        .overlay {
            if tone == .waits { Capsule().strokeBorder(MVPalette.calendarWaitsOutline, lineWidth: 1) }
        }
    }
}

struct CalendarNowLineRow: View {
    let time: String
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.calendarTimeColumnWidth) private var timeColumnWidth

    var body: some View {
        HStack(spacing: 6) {
            if typeSize.isAccessibilitySize {
                label.fixedSize()
            } else {
                label.frame(width: timeColumnWidth, alignment: .trailing)
            }
            Rectangle().frame(height: 2)
        }
        .foregroundStyle(MVPalette.calendarNow)
        .padding(.horizontal, CalendarRowMetrics.edge)
        .padding(.vertical, 2)
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Now · \(time)")
    }

    private var label: some View {
        Text(time)
            .font(.caption.weight(.semibold).monospacedDigit())
            .lineLimit(1)
    }
}

struct CalendarEmptyDayRow: View {
    let text: String
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.calendarTimeColumnWidth) private var timeColumnWidth

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1, reservesSpace: true)
            .padding(
                .leading,
                CalendarRowMetrics.titleLeading(timeColumn: timeColumnWidth, stacked: typeSize.isAccessibilitySize)
            )
            .padding(.trailing, CalendarRowMetrics.edge)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// A month being read: "Loading March…" with placeholders, which read as activity.
struct CalendarLoadingMonthRow: View {
    let row: MVCalendarNotLoadedRow
    @Environment(\.calendarTimeColumnWidth) private var timeColumnWidth

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(row.title).lineLimit(1)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            ForEach(0..<3, id: \.self) { _ in placeholder }
        }
        .padding(.horizontal, CalendarRowMetrics.edge)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    private var placeholder: some View {
        HStack(spacing: CalendarRowMetrics.spacing) {
            RoundedRectangle(cornerRadius: 6).frame(width: max(timeColumnWidth - 8, 24), height: 24)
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

/// A month the phone does not have: not saved while offline, or refused by the server with a tap
/// to try again. One paragraph, starting where the titles start.
struct CalendarMissingMonthRow: View {
    let row: MVCalendarNotLoadedRow
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.calendarTimeColumnWidth) private var timeColumnWidth

    private var tint: Color { row.state == .failed ? MVPalette.destructive : .secondary }

    private var paragraph: Text {
        let lead = Text(row.title).fontWeight(.semibold).foregroundStyle(.primary)
        guard let text = row.text else { return lead }
        return Text("\(lead) \(Text(text).foregroundStyle(tint))")
    }

    private var leading: CGFloat {
        CalendarRowMetrics.titleLeading(timeColumn: timeColumnWidth, stacked: typeSize.isAccessibilitySize)
    }

    var body: some View {
        paragraph
            .font(.subheadline)
            .lineLimit(typeSize.isAccessibilitySize ? 8 : 4, reservesSpace: true)
            .padding(.leading, leading)
            .padding(.trailing, CalendarRowMetrics.edge)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(alignment: .topLeading) { ring }
    }

    /// The strip's mark for a day not known, where an event row has its colour bar, so the two
    /// explain each other.
    private var ring: some View {
        Circle()
            .strokeBorder(Color.secondary, lineWidth: 1)
            .frame(width: 7, height: 7)
            .padding(.leading, max(leading - 14, 4))
            .padding(.top, 18)
            .accessibilityHidden(true)
    }
}

struct CalendarEdgeRow: View {
    let text: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 12) {
            Divider()
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(typeSize.isAccessibilitySize ? 8 : 4, reservesSpace: true)
                .padding(.horizontal, 24)
        }
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// Under a month's name: the server could not finish the month. Grey, like the other lines about
/// the copy on the phone (amber is for what waits for the person); the whole row reads the month
/// again.
struct CalendarTruncatedRow: View {
    let text: String
    @Environment(\.dynamicTypeSize) private var typeSize

    private var paragraph: Text {
        let action = Text("Load again").fontWeight(.semibold).foregroundStyle(MVPalette.tint)
        return Text("\(Text(text).foregroundStyle(.primary)) \(action)")
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
            paragraph.lineLimit(typeSize.isAccessibilitySize ? 5 : 2, reservesSpace: true)
            Spacer(minLength: 0)
        }
        .font(.subheadline)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Reads the month again")
    }
}
