import MailVerdictKit
import SwiftUI

/// The week strip, or open, the month strip: week numbers, the days with up to three calendar
/// dots each (one hollow dot for a day not known yet), today's number red, the selected day in a
/// filled circle. Swiping sideways moves a week (a month when open), the strip following the
/// finger and settling on the next page or back; pulling the week strip down opens the month,
/// pushing the month up closes it. The open month always has six week rows, so it never changes
/// height under the List. Its type stops growing at the largest of the standard text sizes: seven
/// day numbers and a week number have to fit one row of a phone, and the List below is where
/// large text is read.
struct CalendarStripView: View {
    let store: MVCalendarStore
    @Binding var showsMonth: Bool

    /// How far the finger has pulled the pages sideways.
    @State private var dragX: CGFloat = 0
    /// Decided by the first movement of a drag: sideways pages, up or down opens or closes.
    @State private var dragsSideways: Bool?
    @State private var width: CGFloat = 0

    var body: some View {
        VStack(spacing: 4) {
            pager
            if showsMonth {
                Capsule()
                    .fill(Color(uiColor: .tertiaryLabel))
                    .frame(width: 36, height: 4)
                    .padding(.top, 4)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .contentShape(Rectangle())
        .gesture(drag)
    }

    /// The page on screen between its two neighbours, moved by the finger.
    private var pager: some View {
        HStack(alignment: .top, spacing: 0) {
            if width > 0 { page(-1).frame(width: width).accessibilityHidden(true) }
            page(0).frame(width: width > 0 ? width : nil)
            if width > 0 { page(1).frame(width: width).accessibilityHidden(true) }
        }
        .offset(x: width > 0 ? dragX - width : 0)
        // `minWidth: 0` makes the frame as wide as offered, not as wide as the three pages.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            width = newWidth
        }
        .clipped()
    }

    /// The week (or month) `step` pages away from the selected day's.
    private func page(_ step: Int) -> some View {
        CalendarStripPage(store: store, showsMonth: showsMonth, step: step)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if dragsSideways == nil { dragsSideways = abs(dx) > abs(dy) }
                if dragsSideways == true { dragX = dx }
            }
            .onEnded { value in
                let sideways = dragsSideways
                dragsSideways = nil
                if sideways == true {
                    settle(predicted: value.predictedEndTranslation.width)
                } else if value.translation.height > 24, !showsMonth {
                    showsMonth = true
                } else if value.translation.height < -24, showsMonth {
                    showsMonth = false
                }
            }
    }

    /// Slides on to the neighbour the finger threw towards (or back), then makes it the page on
    /// screen in the same frame the slide ends, so nothing jumps.
    private func settle(predicted: CGFloat) {
        let step: Int
        if width > 0, predicted < -width / 3 {
            step = 1
        } else if width > 0, predicted > width / 3 {
            step = -1
        } else {
            step = 0
        }
        withAnimation(.snappy(duration: 0.25)) {
            dragX = -CGFloat(step) * width
        } completion: {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                if step != 0 {
                    if showsMonth { store.shift(months: step) } else { store.shift(days: 7 * step) }
                }
                dragX = 0
            }
        }
    }
}

/// One page of the strip: the week `step` weeks from the selected day's, or open, the month
/// `step` months from it.
struct CalendarStripPage: View {
    let store: MVCalendarStore
    let showsMonth: Bool
    let step: Int

    var body: some View {
        let builder = store.strip
        let day = store.selectedDay
        VStack(spacing: 4) {
            if showsMonth {
                let weeks = builder.month(day.calendarMonth.adding(months: step))
                ForEach(weeks) { week in
                    CalendarStripWeekRow(
                        week: week, showsLetters: week.id == weeks.first?.id, showsNumber: store.showsWeekNumbers
                    ) { store.open($0) }
                }
            } else {
                CalendarStripWeekRow(
                    week: builder.week(containing: day.adding(days: 7 * step)), showsLetters: true,
                    showsNumber: store.showsWeekNumbers
                ) {
                    store.open($0)
                }
            }
        }
    }
}

struct CalendarStripWeekRow: View {
    let week: MVCalendarStripWeek
    let showsLetters: Bool
    /// Off: the column keeps its width, so the days stand where they always do.
    let showsNumber: Bool
    let open: (MVCalendarDay) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Text("W\(week.number)")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: 36)
                .padding(.top, showsLetters ? 30 : 12)
                .opacity(showsNumber ? 1 : 0)
                .accessibilityLabel("Week \(week.number)")
                .accessibilityHidden(!showsNumber)
            ForEach(week.days) { day in
                Button {
                    open(day.day)
                } label: {
                    // The whole column answers a tap, not only the number's circle.
                    CalendarStripDayCell(day: day, showsLetter: showsLetters)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct CalendarStripDayCell: View {
    let day: MVCalendarStripDay
    let showsLetter: Bool
    /// One line, the letter beside a smaller number and no dots: a day column's header on a short
    /// window, where the grid under it shows the day's events anyway.
    var compact = false

    var body: some View {
        if compact { compactCell } else { fullCell }
    }

    private var compactCell: some View {
        HStack(spacing: 4) {
            Text(day.letter)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Text("\(day.day.day)")
                .font(.subheadline.weight(day.isToday || day.isSelected ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(numberStyle)
                .frame(minWidth: 28, minHeight: 28)
                .background {
                    if day.isSelected {
                        Circle().fill(day.isToday ? MVPalette.calendarNow : Color.primary)
                    }
                }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(day.isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var fullCell: some View {
        VStack(spacing: 4) {
            if showsLetter {
                Text(day.letter)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            Text("\(day.day.day)")
                .font(.title3.weight(day.isToday || day.isSelected ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(numberStyle)
                .frame(width: 40, height: 40)
                .background {
                    if day.isSelected {
                        Circle().fill(day.isToday ? MVPalette.calendarNow : Color.primary)
                    }
                }
            HStack(spacing: 3) {
                if day.isNotKnown {
                    Circle().strokeBorder(Color.secondary, lineWidth: 1).frame(width: 6, height: 6)
                } else {
                    ForEach(Array(day.dots.enumerated()), id: \.offset) { _, hex in
                        Circle().fill(MVPalette.calendarColor(hex: hex)).frame(width: 6, height: 6)
                    }
                }
            }
            .frame(height: 6)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(day.isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var numberStyle: AnyShapeStyle {
        // White on today's red in light and dark alike; the dark circle of another day inverts.
        if day.isSelected { return AnyShapeStyle(day.isToday ? Color.white : Color(uiColor: .systemBackground)) }
        if day.isToday { return AnyShapeStyle(MVPalette.calendarNow) }
        // Grey in the strip means only "another month"; a weekend is a day like any other.
        if day.isOtherMonth { return AnyShapeStyle(.tertiary) }
        return AnyShapeStyle(.primary)
    }

    private var accessibilityText: String {
        let base = "\(day.day.weekday.name) \(day.day.day)"
        let state =
            day.isNotKnown ? "not loaded yet" : day.dots.isEmpty ? "nothing planned" : "has events"
        return [base, day.isToday ? "today" : nil, state].compactMap { $0 }.joined(separator: ", ")
    }
}
