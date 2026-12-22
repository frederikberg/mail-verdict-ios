import MailVerdictKit
import SwiftUI

/// What a time grid's pages share while an event is being moved: where it would land, and which
/// block shakes because it cannot be moved.
@Observable
@MainActor
final class CalendarGridDragModel {
    var preview: MVCalendarDragPreview?
    var shakeKey: MVEventKey?
    var shakes = 0
}

/// One page of a time grid: hour lines, the now line behind the blocks on today's column, and the
/// blocks where `MVCalendarGridBuilder` placed them. A day not known says so instead of looking
/// free. Text stops growing at the second-largest standard size: a block's height is its length,
/// not its text, and the List is the view for large text.
struct CalendarGridPageView: View {
    let store: MVCalendarStore
    let moves: MVCalendarMoveStore
    let drag: CalendarGridDragModel
    let firstDay: MVCalendarDay
    let columns: Int
    let open: (MVEventKey) -> Void

    var body: some View {
        let page = MVCalendarGridBuilder.page(
            firstDay: firstDay, columns: columns,
            input: MVCalendarGridInput(store: store, placed: moves.placed, drag: drag.preview))
        GeometryReader { proxy in
            CalendarGridPageCanvas(
                page: page, width: proxy.size.width, shakeKey: drag.shakeKey, shakes: drag.shakes, open: open)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

struct CalendarGridPageCanvas: View {
    let page: MVCalendarGridPage
    let width: CGFloat
    let shakeKey: MVEventKey?
    let shakes: Int
    let open: (MVEventKey) -> Void

    private let geometry = MVCalendarGridGeometry()

    private var columnWidth: CGFloat { width / CGFloat(max(page.columns.count, 1)) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            CalendarGridLines(columns: page.columns.count)
            ForEach(Array(page.columns.enumerated()), id: \.element.id) { index, column in
                columnLayer(column, index: index)
            }
        }
        .frame(width: width, height: CGFloat(geometry.contentHeight), alignment: .topLeading)
    }

    private func columnLayer(_ column: MVCalendarGridColumn, index: Int) -> some View {
        ZStack(alignment: .topLeading) {
            if let text = column.unknownText {
                CalendarGridUnknownDay(text: text, isLoading: column.known == .loading)
            }
            if let now = column.nowMinute {
                CalendarGridNowLine()
                    .offset(y: CGFloat(geometry.y(minute: Double(now))) - 1)
            }
            ForEach(column.blocks) { block in
                blockView(block)
            }
        }
        .frame(width: columnWidth, height: CGFloat(geometry.contentHeight), alignment: .topLeading)
        .offset(x: columnWidth * CGFloat(index))
    }

    private func blockView(_ block: MVCalendarGridBlock) -> some View {
        let span = geometry.blockSpan(block, columnWidth: Double(columnWidth))
        let top = geometry.y(minute: Double(block.startMinute))
        let height = geometry.y(minute: Double(block.endMinute)) - top
        let shaking = shakeKey == block.key && block.phase == .normal
        return CalendarGridBlockView(block: block) { open(block.key) }
            .frame(width: max(CGFloat(span.width) - 2, 4), height: max(CGFloat(height) - 1, 4))
            .modifier(CalendarShake(shakes: shaking ? CGFloat(shakes) : 0))
            .offset(x: CGFloat(span.x) + 1, y: CGFloat(top))
            .zIndex(block.phase == .lifted ? 1 : 0)
    }
}

/// The hour lines across the page and the lines between its day columns.
struct CalendarGridLines: View {
    let columns: Int

    var body: some View {
        Canvas { context, size in
            let geometry = MVCalendarGridGeometry()
            var lines = Path()
            for hour in 0...24 {
                let y = CGFloat(geometry.y(minute: Double(hour * 60))).rounded() + 0.25
                lines.move(to: CGPoint(x: 0, y: y))
                lines.addLine(to: CGPoint(x: size.width, y: y))
            }
            for column in 0..<max(columns, 1) {
                let x = (size.width / CGFloat(max(columns, 1)) * CGFloat(column)).rounded() + 0.25
                lines.move(to: CGPoint(x: x, y: 0))
                lines.addLine(to: CGPoint(x: x, y: size.height))
            }
            context.stroke(lines, with: .color(Color(uiColor: .separator)), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }
}

/// The time now, as a red line under the blocks of today's column.
struct CalendarGridNowLine: View {
    var body: some View {
        Rectangle()
            .fill(MVPalette.calendarNow)
            .frame(height: 2)
            .accessibilityHidden(true)
    }
}

/// A day whose month the phone does not know: loading, not saved, or failed, in words.
struct CalendarGridUnknownDay: View {
    let text: String
    let isLoading: Bool

    var body: some View {
        VStack(spacing: 8) {
            if isLoading { ProgressView() }
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .padding(.top, CGFloat(MVCalendarGridGeometry().y(minute: 8 * 60)))
        .background(Color(uiColor: .secondarySystemFill).opacity(0.5))
    }
}

/// One event's block: the calendar's colour as tint and left edge (an outline for an invitation
/// not answered, stripes for Tentative, a pale block without the edge for Free), its title and,
/// with room, a second line. A finished block of today is faded; a lifted one is solid and shows
/// its new times.
struct CalendarGridBlockView: View {
    let block: MVCalendarGridBlock
    let open: () -> Void

    private var color: Color { MVPalette.calendarColor(hex: block.colorHex) }
    private var lifted: Bool { block.phase == .lifted }

    var body: some View {
        Button(action: open) {
            label
        }
        .buttonStyle(.plain)
        .opacity(opacity)
        .shadow(color: .black.opacity(lifted ? 0.25 : 0), radius: lifted ? 8 : 0, y: lifted ? 4 : 0)
        .accessibilityLabel(block.accessibilityLabel)
        .accessibilityHint("Opens the event")
    }

    private var opacity: Double {
        switch block.phase {
        case .ghost: return 0.35
        case .lifted: return 1
        case .normal: return block.isDimmed || block.isStruck ? 0.5 : 1
        }
    }

    private var label: some View {
        HStack(spacing: 0) {
            if block.style != .free && !lifted {
                Rectangle().fill(color).frame(width: 3)
            }
            VStack(alignment: .leading, spacing: 0) {
                title
                detail
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { CalendarBlockBackground(style: block.style, color: color, lifted: lifted) }
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
    }

    private var title: some View {
        Text(block.title)
            .font(.caption.weight(block.style == .free ? .regular : .semibold))
            .strikethrough(block.isStruck)
            .foregroundStyle(lifted ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
            .lineLimit(2)
    }

    @ViewBuilder
    private var detail: some View {
        if let detail = block.detail {
            Text(detail)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(detailStyle)
                .lineLimit(1)
        }
    }

    private var detailStyle: AnyShapeStyle {
        if lifted { return AnyShapeStyle(Color.white) }
        if block.isRefused { return AnyShapeStyle(MVPalette.destructive) }
        return AnyShapeStyle(.secondary)
    }
}

/// A block's or bar's ground by its style; always the calendar's colour, nothing else.
struct CalendarBlockBackground: View {
    let style: MVCalendarGridBlock.Style
    let color: Color
    let lifted: Bool

    var body: some View {
        if lifted {
            color
        } else {
            switch style {
            case .solid:
                color.opacity(0.22)
            case .free:
                color.opacity(0.1)
            case .outlined:
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(color, lineWidth: 1.5)
                    .background(Color(uiColor: .systemBackground))
            case .striped:
                CalendarStripes(color: color)
            }
        }
    }
}

/// Diagonal stripes in the calendar's colour: answered Tentative.
struct CalendarStripes: View {
    let color: Color

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(color.opacity(0.12)))
            var stripes = Path()
            var x: CGFloat = -size.height
            while x < size.width {
                stripes.move(to: CGPoint(x: x, y: size.height))
                stripes.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 10
            }
            context.stroke(stripes, with: .color(color.opacity(0.3)), lineWidth: 4)
        }
    }
}

/// A short shake sideways: the event cannot be moved.
struct CalendarShake: GeometryEffect {
    var shakes: CGFloat

    var animatableData: CGFloat {
        get { shakes }
        set { shakes = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 6 * sin(shakes * .pi * 4), y: 0))
    }
}

/// The hour column left of the grid, scrolling with it: an hour's label at its line, and while
/// today is on the page the time now in red with a dot where the now line starts. An hour label
/// the time now would sit on is left out. Labels shrink rather than cut at large text.
struct CalendarGridGutter: View {
    let store: MVCalendarStore
    /// The page shows today: the time now is drawn.
    let showsNow: Bool
    let width: CGFloat

    private let geometry = MVCalendarGridGeometry()

    var body: some View {
        let now = MVWallClock(store.now, in: store.clock.timeZone).minuteOfDay
        ZStack(alignment: .topLeading) {
            ForEach(0...24, id: \.self) { hour in
                if !showsNow || abs(hour * 60 - now) > 15 {
                    label(store.clock.hourLabel(hour), minute: hour * 60, color: .secondary)
                }
            }
            if showsNow {
                label(store.clock.time(minuteOfDay: now), minute: now, color: MVPalette.calendarNow)
                Circle()
                    .fill(MVPalette.calendarNow)
                    .frame(width: 8, height: 8)
                    .offset(x: width - 4, y: CGFloat(geometry.y(minute: Double(now))) - 4)
            }
        }
        .frame(width: width, height: CGFloat(geometry.contentHeight), alignment: .topLeading)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityHidden(true)
    }

    private func label(_ text: String, minute: Int, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(color == .secondary ? .regular : .semibold).monospacedDigit())
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(width: width - 6, height: 16, alignment: .trailing)
            .offset(y: CGFloat(geometry.y(minute: Double(minute))) - 8)
    }
}

/// Above the grid, paging with it: the day columns' headers in 3 Days and Week (each opens that
/// day in Day), and the all-day row of two lanes. The row is two lanes high on every page; a day
/// with more folds into "+3", which opens that day in the List.
struct CalendarGridHeaderPage: View {
    let store: MVCalendarStore
    let firstDay: MVCalendarDay
    let columns: Int
    let showsDays: Bool
    let openDay: (MVCalendarDay) -> Void
    let openList: (MVCalendarDay) -> Void
    let open: (MVEventKey) -> Void

    static let laneHeight: CGFloat = 24

    var body: some View {
        let page = MVCalendarGridBuilder.page(
            firstDay: firstDay, columns: columns, input: MVCalendarGridInput(store: store))
        VStack(spacing: 4) {
            if showsDays {
                days(page)
            }
            CalendarAllDayRow(page: page, openList: openList, open: open)
                .frame(height: Self.laneHeight * CGFloat(MVCalendarGridPage.allDayLanes))
        }
        .padding(.bottom, 4)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func days(_ page: MVCalendarGridPage) -> some View {
        let strip = store.strip
        return HStack(spacing: 0) {
            ForEach(page.days, id: \.self) { day in
                Button {
                    openDay(day)
                } label: {
                    CalendarStripDayCell(day: stripDay(day, strip: strip), showsLetter: true)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the day")
            }
        }
    }

    private func stripDay(_ day: MVCalendarDay, strip: MVCalendarStripBuilder) -> MVCalendarStripDay {
        let week = strip.week(containing: day)
        return week.days.first { $0.day == day } ?? week.days[0]
    }
}

/// The all-day row's bars, each across the days it covers on the page.
struct CalendarAllDayRow: View {
    let page: MVCalendarGridPage
    let openList: (MVCalendarDay) -> Void
    let open: (MVEventKey) -> Void

    var body: some View {
        GeometryReader { proxy in
            let columnWidth = proxy.size.width / CGFloat(max(page.columns.count, 1))
            ZStack(alignment: .topLeading) {
                ForEach(page.allDay) { item in
                    bar(item, columnWidth: columnWidth)
                }
                ForEach(Array(page.foldedPerColumn.enumerated()), id: \.offset) { index, folded in
                    if folded > 0 {
                        fold(folded, day: page.days[index])
                            .frame(width: columnWidth - 2, height: CalendarGridHeaderPage.laneHeight - 2)
                            .offset(x: columnWidth * CGFloat(index) + 1, y: CalendarGridHeaderPage.laneHeight)
                    }
                }
            }
        }
    }

    private func bar(_ item: MVCalendarAllDayItem, columnWidth: CGFloat) -> some View {
        let color = MVPalette.calendarColor(hex: item.colorHex)
        let span = CGFloat(item.endColumn - item.startColumn + 1)
        return Button {
            open(item.key)
        } label: {
            Text(item.title)
                .font(.caption.weight(.semibold))
                .strikethrough(item.isStruck)
                .foregroundStyle(item.style == .solid ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background { allDayBackground(item.style, color: color) }
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(item.isStruck ? 0.5 : 1)
        .accessibilityLabel(item.accessibilityLabel)
        .frame(width: columnWidth * span - 2, height: CalendarGridHeaderPage.laneHeight - 2)
        .offset(
            x: columnWidth * CGFloat(item.startColumn) + 1, y: CalendarGridHeaderPage.laneHeight * CGFloat(item.lane))
    }

    @ViewBuilder
    private func allDayBackground(_ style: MVCalendarGridBlock.Style, color: Color) -> some View {
        if style == .solid {
            color
        } else {
            CalendarBlockBackground(style: style, color: color, lifted: false)
        }
    }

    private func fold(_ count: Int, day: MVCalendarDay) -> some View {
        Button {
            openList(day)
        } label: {
            Text("+\(count)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(count) more all-day events")
        .accessibilityHint("Opens the day in the List")
    }
}
