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
    /// A tap on a day's cake: the person whose birthday it is.
    let openBirthday: (MVEventKey) -> Void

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
        CalendarStripPage(store: store, showsMonth: showsMonth, step: step, openBirthday: openBirthday)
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
    let openBirthday: (MVEventKey) -> Void

    var body: some View {
        let builder = store.strip
        let day = store.selectedDay
        VStack(spacing: 4) {
            if showsMonth {
                let weeks = builder.month(day.calendarMonth.adding(months: step))
                ForEach(weeks) { week in
                    CalendarStripWeekRow(
                        week: week, showsLetters: week.id == weeks.first?.id, showsNumber: store.showsWeekNumbers,
                        openBirthday: openBirthday
                    ) { store.open($0) }
                }
            } else {
                CalendarStripWeekRow(
                    week: builder.week(containing: day.adding(days: 7 * step)), showsLetters: true,
                    showsNumber: store.showsWeekNumbers, openBirthday: openBirthday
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
    let openBirthday: (MVEventKey) -> Void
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
                // The whole column answers a tap, not only the number's circle; the cake inside it
                // is a button of its own and takes the taps that land on it.
                CalendarStripDayCell(day: day, showsLetter: showsLetters, openBirthday: openBirthday) {
                    open(day.day)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

/// A day in a strip or above a grid's column: its letter, its number, its calendars' dots, and on
/// someone's birthday a cake beside the number. A tap on the cell opens the day; a tap on the cake
/// opens the person (a menu of names when it is several people's).
struct CalendarStripDayCell: View {
    let day: MVCalendarStripDay
    let showsLetter: Bool
    /// One line, the letter beside a smaller number and no dots: a day column's header on a short
    /// window, where the grid under it shows the day's events anyway.
    var compact = false
    let openBirthday: (MVEventKey) -> Void
    let open: () -> Void

    var body: some View {
        Group {
            if compact { compactCell } else { fullCell }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(day.isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, open)
        .accessibilityActions {
            ForEach(day.birthdays, id: \.key) { birthday in
                Button(birthday.title) { openBirthday(birthday.key) }
            }
        }
    }

    /// The cake, answering taps only inside `target`, which never reaches over the day's number.
    @ViewBuilder
    private func cake(target: CGSize) -> some View {
        if !day.birthdays.isEmpty {
            CalendarBirthdayCake(birthdays: day.birthdays, target: target, open: openBirthday)
        }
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
                // Beside the number's circle, never on it or on today's red: a tap on the number is
                // the day's.
                .overlay(alignment: .trailing) {
                    cake(target: CGSize(width: 18, height: 22)).offset(x: 20)
                }
        }
        .padding(.vertical, 2)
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
            // The cake stands in the row of dots under the number, where the Birthdays dot would
            // be: beside the number it lay on today's red circle.
            HStack(spacing: 3) {
                if day.isNotKnown {
                    Circle().strokeBorder(Color.secondary, lineWidth: 1).frame(width: 6, height: 6)
                } else {
                    ForEach(Array(day.dots.enumerated()), id: \.offset) { _, hex in
                        Circle().fill(MVPalette.calendarColor(hex: hex)).frame(width: 6, height: 6)
                    }
                    // Its target is the band under the number, never the number's circle above.
                    cake(target: CGSize(width: 22, height: 10)).frame(width: 10, height: 6)
                }
            }
            .frame(height: 6)
        }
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
            day.isNotKnown
            ? "not loaded yet" : day.dots.isEmpty && day.birthdays.isEmpty ? "nothing planned" : "has events"
        let birthdays = day.birthdays.map(\.title)
        return ([base, day.isToday ? "today" : nil, state] + birthdays).compactMap { $0 }.joined(separator: ", ")
    }
}

/// The cake beside a day's number on someone's birthday, in the Birthdays colour: a tap opens the
/// person, or with several birthdays that day a menu naming each. It stands for the day's
/// birthdays where a strip or a grid's day header shows the day, so a full day never hides one.
struct CalendarBirthdayCake: View {
    let birthdays: [MVBirthdayEntry]
    /// The box that answers a tap, centred on the mark.
    var target = CGSize(width: 22, height: 22)
    let open: (MVEventKey) -> Void

    var body: some View {
        if birthdays.count == 1, let birthday = birthdays.first {
            Button {
                open(birthday.key)
            } label: {
                mark
            }
            .buttonStyle(.plain)
        } else {
            Menu {
                ForEach(birthdays, id: \.key) { birthday in
                    Button(birthday.title) { open(birthday.key) }
                }
            } label: {
                mark
            }
        }
    }

    /// Small, with as large a target around it as its place allows.
    private var mark: some View {
        Image(systemName: "birthday.cake.fill")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(MVPalette.calendarColor(hex: MVBirthdayCalendar.colorHex))
            .frame(width: target.width, height: target.height)
            .contentShape(Rectangle())
    }
}
