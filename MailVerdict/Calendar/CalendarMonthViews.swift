import MailVerdictKit
import SwiftUI

/// One week of the month view: the week number at the left edge, each day's number (today red,
/// the selected day in a filled circle, days of other months grey), up to `lanes` titles a day as
/// tinted chips (an event over several days a filled bar across its days) and
/// "+3" for what does not fit. A day not known yet shows a hollow dot instead of looking free.
/// The whole day is one target: a tap opens it in List or Day. Text stops growing at the default
/// size: seven columns of titles have to fit a phone, and the List is the view for large text.
struct CalendarMonthWeekRow: View {
    let store: MVCalendarStore
    let week: Int
    let index: MVCalendarMonthIndex
    let focus: MVCalendarMonth
    let openDay: (MVCalendarDay) -> Void
    let create: ((MVCalendarDay) -> Void)?
    /// Four upright; fewer on a short window, so three weeks stand in sight.
    var lanes = MVCalendarMonthWeek.lanes

    static let numberColumn: CGFloat = 26
    static let dayHeight: CGFloat = 32
    static let laneHeight: CGFloat = 19
    static let moreHeight: CGFloat = 15

    /// A row's height without its lanes: the divider, the day number, the "+3" and the room under it.
    static let fixedHeight: CGFloat = 1 + dayHeight + moreHeight + 6

    /// A row as it is measured: every row has the same height whatever it holds.
    static func sample(store: MVCalendarStore, lanes: Int) -> CalendarMonthWeekRow {
        let index = MVCalendarMonthIndex(around: store.today, firstWeekday: store.clock.firstWeekday)
        return CalendarMonthWeekRow(
            store: store, week: index.week(of: store.today), index: index, focus: store.today.calendarMonth,
            openDay: { _ in }, create: nil, lanes: lanes)
    }

    var body: some View {
        let row = MVCalendarMonthBuilder.week(
            week, in: index, focus: focus, input: MVCalendarGridInput(store: store), lanes: lanes)
        VStack(spacing: 0) {
            Divider()
            HStack(alignment: .top, spacing: 0) {
                Text("\(row.number)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(width: Self.numberColumn, height: Self.dayHeight)
                    .opacity(store.showsWeekNumbers ? 1 : 0)
                    .accessibilityLabel("Week \(row.number)")
                    .accessibilityHidden(!store.showsWeekNumbers)
                CalendarMonthWeekBody(row: row, openDay: openDay, create: create)
            }
        }
        .frame(height: Self.fixedHeight + Self.laneHeight * CGFloat(lanes))
        .dynamicTypeSize(...DynamicTypeSize.large)
    }
}

/// The seven days of a week row and the events laid over them.
struct CalendarMonthWeekBody: View {
    let row: MVCalendarMonthWeek
    let openDay: (MVCalendarDay) -> Void
    let create: ((MVCalendarDay) -> Void)?

    var body: some View {
        GeometryReader { proxy in
            let columnWidth = proxy.size.width / 7
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(row.days) { day in
                        CalendarMonthDayCell(day: day, open: { openDay(day.day) })
                            .modifier(CalendarLongPress(action: longPress(day.day)))
                            .frame(width: columnWidth)
                    }
                }
                ForEach(row.items) { item in
                    chip(item, columnWidth: columnWidth)
                }
            }
        }
    }

    private func longPress(_ day: MVCalendarDay) -> (() -> Void)? {
        guard let create else { return nil }
        return { create(day) }
    }

    private func chip(_ item: MVCalendarMonthItem, columnWidth: CGFloat) -> some View {
        let span = CGFloat(item.endColumn - item.startColumn + 1)
        let top = CalendarMonthWeekRow.dayHeight + CalendarMonthWeekRow.laneHeight * CGFloat(item.lane)
        // A chip in the week's last column keeps a margin from the screen's edge, as the first
        // column's keeps the week number's.
        let edgeMargin: CGFloat = item.endColumn == 6 && !item.continuesAfter ? 6 : 0
        return CalendarMonthChip(item: item)
            .frame(width: columnWidth * span - 2 - edgeMargin, height: CalendarMonthWeekRow.laneHeight - 2)
            .offset(x: columnWidth * CGFloat(item.startColumn) + 1, y: top)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// One day of a week row: its number, and the whole column as the target that opens it.
struct CalendarMonthDayCell: View {
    let day: MVCalendarMonthDay
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(spacing: 0) {
                number
                Spacer(minLength: 0)
                if day.more > 0 {
                    Text("+\(day.more)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 4)
                        .frame(height: CalendarMonthWeekRow.moreHeight)
                }
            }
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.accessibilityLabel)
        .accessibilityHint("Opens the day")
        .accessibilityAddTraits(day.isSelected ? .isSelected : [])
    }

    private var number: some View {
        ZStack(alignment: .bottom) {
            Text(day.numberText)
                .font(.callout.weight(day.isToday || day.isSelected ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(numberStyle)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, day.numberText.count > 2 ? 6 : 0)
                .frame(minWidth: 28, minHeight: 28)
                .background {
                    if day.isSelected {
                        Capsule().fill(day.isToday ? MVPalette.calendarNow : Color.primary)
                    }
                }
            if day.isNotKnown {
                Circle().strokeBorder(Color.secondary, lineWidth: 1).frame(width: 5, height: 5).offset(y: 4)
            }
        }
        .frame(height: CalendarMonthWeekRow.dayHeight)
    }

    private var numberStyle: AnyShapeStyle {
        if day.isSelected { return AnyShapeStyle(day.isToday ? Color.white : Color(uiColor: .systemBackground)) }
        if day.isToday { return AnyShapeStyle(MVPalette.calendarNow) }
        if day.isOtherMonth { return AnyShapeStyle(.tertiary) }
        return AnyShapeStyle(.primary)
    }
}

/// An event in a week row: a filled bar for one over several days, else a chip tinted in the
/// calendar's colour with its title (an all-day event of one day too), cut at the chip's edge
/// without an "…",
/// which in a chip this narrow would cost a letter and say nothing.
struct CalendarMonthChip: View {
    let item: MVCalendarMonthItem

    private var color: Color { MVPalette.calendarColor(hex: item.colorHex) }

    var body: some View {
        // The chip takes the size it is given; the title at its full width overlays it from the
        // leading edge and the chip's shape cuts it.
        Color.clear
            .overlay(alignment: .leading) { title }
            .background { background }
            .clipShape(UnevenRoundedRectangle(cornerRadii: corners))
            .opacity(item.isStruck ? 0.5 : 1)
    }

    private var title: some View {
        Text(item.title)
            .font(.caption2.weight(.medium))
            .strikethrough(item.isStruck)
            .foregroundStyle(
                item.isFilled && item.style == .solid ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary)
            )
            .lineLimit(1)
            .fixedSize()
            .padding(.leading, 4)
    }

    @ViewBuilder
    private var background: some View {
        if item.isFilled && item.style == .solid {
            color
        } else {
            CalendarBlockBackground(style: item.style, color: color, lifted: false)
        }
    }

    /// Square where the event runs on into the week before or after.
    private var corners: RectangleCornerRadii {
        RectangleCornerRadii(
            topLeading: item.continuesBefore ? 0 : 4, bottomLeading: item.continuesBefore ? 0 : 4,
            bottomTrailing: item.continuesAfter ? 0 : 4, topTrailing: item.continuesAfter ? 0 : 4)
    }
}

/// A long press, where there is something for it to do.
struct CalendarLongPress: ViewModifier {
    let action: (() -> Void)?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let action {
            content.onLongPressGesture(perform: action)
        } else {
            content
        }
    }
}
