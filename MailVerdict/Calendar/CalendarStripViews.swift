import MailVerdictKit
import SwiftUI

/// The week strip, or open, the month strip: week numbers, the days with up to three calendar
/// dots each (one hollow dot for a day not known yet), today's number red, the selected day in a
/// filled circle. Swiping sideways moves a week (a month when open); pulling the week strip down
/// opens the month, pushing the month up closes it. Its type stops growing at the largest of the
/// standard text sizes: seven day numbers and a week number have to fit one row of a phone, and
/// the List below is where large text is read.
struct CalendarStripView: View {
    let store: MVCalendarStore
    @Binding var showsMonth: Bool

    var body: some View {
        let builder = store.strip
        VStack(spacing: 4) {
            if showsMonth {
                let weeks = builder.month(store.selectedDay.calendarMonth)
                ForEach(weeks) { week in
                    CalendarStripWeekRow(week: week, showsLetters: week.id == weeks.first?.id) { store.open($0) }
                }
                Capsule()
                    .fill(Color(uiColor: .tertiaryLabel))
                    .frame(width: 36, height: 4)
                    .padding(.top, 4)
                    .accessibilityHidden(true)
            } else {
                CalendarStripWeekRow(week: builder.week(containing: store.selectedDay), showsLetters: true) {
                    store.open($0)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    if abs(dx) > abs(dy) {
                        let step = dx < 0 ? 1 : -1
                        if showsMonth { store.shift(months: step) } else { store.shift(days: 7 * step) }
                    } else if dy > 0, !showsMonth {
                        showsMonth = true
                    } else if dy < 0, showsMonth {
                        showsMonth = false
                    }
                })
    }
}

struct CalendarStripWeekRow: View {
    let week: MVCalendarStripWeek
    let showsLetters: Bool
    let open: (MVCalendarDay) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Text("W\(week.number)")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
                .frame(width: 36)
                .padding(.top, showsLetters ? 30 : 12)
                .accessibilityLabel("Week \(week.number)")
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

    var body: some View {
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
        if day.isSelected { return AnyShapeStyle(Color(uiColor: .systemBackground)) }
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
