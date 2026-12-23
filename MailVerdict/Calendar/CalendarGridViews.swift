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

/// How a block's text is set for the width a view gives a column: in Week's seven narrow columns
/// the title is small, breaks at spaces and inside a word only where the word is longer than a
/// line (`MVCalendarBlockTitle`), fills the block, and has no second line.
struct CalendarGridDensity: Equatable {
    let isNarrow: Bool
    /// The width of an average letter of the narrow title at the text size in use.
    let letterWidth: CGFloat

    init(columns: Int, dynamicTypeSize: DynamicTypeSize = .large) {
        isNarrow = columns >= 7
        letterWidth = isNarrow ? Self.letterWidth(dynamicTypeSize) : 0
    }

    var titleFont: Font { isNarrow ? .caption2 : .caption }
    var titleLines: Int? { isNarrow ? nil : 2 }

    /// The title as a block `textWidth` wide sets it; `nil` when it is too narrow for one.
    func title(_ text: String, textWidth: CGFloat) -> String? {
        guard isNarrow else { return text }
        return MVCalendarBlockTitle.narrow(
            text,
            lettersPerLine: MVCalendarBlockTitle.lettersPerLine(
                width: Double(textWidth), letterWidth: Double(letterWidth)))
    }

    /// Measured on the semibold caption the narrow title uses, with a tenth to spare, so a word
    /// counted as fitting does fit.
    private static func letterWidth(_ size: DynamicTypeSize) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
        let base = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traits)
        let font = UIFont.systemFont(ofSize: base.pointSize, weight: .semibold)
        let sample = "Abcdefghijklmnopqrstuvwxyz" as NSString
        return sample.size(withAttributes: [.font: font]).width / CGFloat(sample.length) * 1.1
    }
}

struct CalendarGridPageCanvas: View {
    let page: MVCalendarGridPage
    let width: CGFloat
    let shakeKey: MVEventKey?
    let shakes: Int
    let open: (MVEventKey) -> Void

    private let geometry = MVCalendarGridGeometry()
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var columnWidth: CGFloat { width / CGFloat(max(page.columns.count, 1)) }

    private var density: CalendarGridDensity {
        CalendarGridDensity(columns: page.columns.count, dynamicTypeSize: dynamicTypeSize)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            CalendarGridLines(columns: page.columns.count)
            weekNowLine
            ForEach(Array(page.unknownRuns.enumerated()), id: \.offset) { _, run in
                unknownRun(run)
            }
            ForEach(Array(page.columns.enumerated()), id: \.element.id) { index, column in
                columnLayer(column, index: index)
            }
        }
        .frame(width: width, height: CGFloat(geometry.contentHeight), alignment: .topLeading)
    }

    /// With several columns, a hairline across the page joins the hour column's dot to today's
    /// stronger line, so the two read as one mark.
    @ViewBuilder
    private var weekNowLine: some View {
        if page.columns.count > 1, let now = page.nowMinute {
            Rectangle()
                .fill(MVPalette.calendarNow.opacity(0.5))
                .frame(width: width, height: 1)
                .offset(y: CGFloat(geometry.y(minute: Double(now))) - 0.5)
                .accessibilityHidden(true)
        }
    }

    /// Days not known, said once across the columns they share.
    private func unknownRun(_ run: MVCalendarUnknownRun) -> some View {
        let span = CGFloat(run.endColumn - run.startColumn + 1)
        return CalendarGridUnknownDay(text: run.text, isLoading: run.isLoading)
            .frame(width: columnWidth * span, alignment: .top)
            .offset(x: columnWidth * CGFloat(run.startColumn))
    }

    private func columnLayer(_ column: MVCalendarGridColumn, index: Int) -> some View {
        ZStack(alignment: .topLeading) {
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
        let blockWidth = max(CGFloat(span.width) - 2, 4)
        return CalendarGridBlockView(block: block, density: density, width: blockWidth) { open(block.key) }
            .frame(width: blockWidth, height: max(CGFloat(height) - 1, 4))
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

/// Days whose month the phone does not know: loading, not saved, or failed, in words, once.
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
/// not answered, stripes for Tentative, a pale block without the edge for Free), its title at the
/// top, where the eye reads the start, and with room a second line. The ground is opaque, so no
/// hour line or now line runs through the words. A finished block of today keeps its ground and
/// fades only its words, so it never looks like a Free one; a cancelled or declined one is struck
/// through on a pale ground; a lifted one is solid and shows its new times.
struct CalendarGridBlockView: View {
    let block: MVCalendarGridBlock
    let density: CalendarGridDensity
    /// The block's width, which decides how its title breaks in a narrow column.
    let width: CGFloat
    let open: () -> Void

    private var color: Color { MVPalette.calendarColor(hex: block.colorHex) }
    private var lifted: Bool { block.phase == .lifted }

    var body: some View {
        Button(action: open) {
            label
        }
        .buttonStyle(.plain)
        .opacity(block.phase == .ghost ? 0.35 : 1)
        .shadow(color: .black.opacity(lifted ? 0.25 : 0), radius: lifted ? 8 : 0, y: lifted ? 4 : 0)
        .accessibilityLabel(block.accessibilityLabel)
        .accessibilityHint("Opens the event")
    }

    /// The words fade when the event is over today, or cancelled or declined.
    private var textOpacity: Double {
        guard block.phase == .normal else { return 1 }
        return block.isDimmed || block.isStruck ? 0.55 : 1
    }

    /// A cancelled or declined block is drawn on the pale ground whatever its style.
    private var groundStyle: MVCalendarGridBlock.Style { block.isStruck ? .free : block.style }

    private var label: some View {
        HStack(alignment: .top, spacing: 0) {
            edge
            VStack(alignment: .leading, spacing: 0) {
                title
                detail
            }
            .opacity(textOpacity)
            .padding(.horizontal, density.isNarrow ? 2 : 4)
            .padding(.vertical, 2)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { CalendarBlockBackground(style: groundStyle, color: color, lifted: lifted) }
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var edge: some View {
        if block.style != .free && !lifted {
            Rectangle().fill(color.opacity(block.isStruck ? 0.5 : 1)).frame(width: 3)
        }
    }

    /// The edge and the text's padding: what is left of the width for the words.
    private var textWidth: CGFloat {
        width - (block.style != .free && !lifted ? 3 : 0) - 2 * (density.isNarrow ? 2 : 4)
    }

    @ViewBuilder
    private var title: some View {
        if let text = density.title(block.title, textWidth: textWidth) {
            Text(text)
                .font(density.titleFont.weight(block.style == .free ? .regular : .semibold))
                .strikethrough(block.isStruck)
                .foregroundStyle(lifted ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
                .lineLimit(density.titleLines)
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let detail = block.detail, !density.isNarrow {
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

/// A block's or bar's ground by its style; always the calendar's colour, nothing else, mixed
/// over the page's own background so it is opaque: a line under it never shows through.
struct CalendarBlockBackground: View {
    let style: MVCalendarGridBlock.Style
    let color: Color
    let lifted: Bool

    var body: some View {
        if lifted {
            color
        } else {
            ZStack {
                Color(uiColor: .systemBackground)
                tint
            }
        }
    }

    @ViewBuilder
    private var tint: some View {
        switch style {
        case .solid:
            color.opacity(0.22)
        case .free:
            color.opacity(0.1)
        case .outlined:
            RoundedRectangle(cornerRadius: 5).strokeBorder(color, lineWidth: 1.5)
        case .striped:
            CalendarStripes(color: color)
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

/// The hour column left of the grid, scrolling with it: an hour's label at its line; while today
/// is on the page the time now in red with a dot where the now line starts; while an event is
/// moved or placed, where it would start and end, in the tint, at the block's edges, where the
/// finger does not cover them. Which labels show is `MVCalendarGridBuilder.gutterLabels`'s.
/// Labels shrink rather than cut at large text.
struct CalendarGridGutter: View {
    let store: MVCalendarStore
    let drag: CalendarGridDragModel
    /// The page shows today: the time now is drawn.
    let showsNow: Bool
    let width: CGFloat

    private let geometry = MVCalendarGridGeometry()

    var body: some View {
        let labels = MVCalendarGridBuilder.gutterLabels(
            clock: store.clock, now: store.now, showsNow: showsNow, moving: drag.preview)
        ZStack(alignment: .topLeading) {
            ForEach(labels, id: \.minute) { item in
                label(item)
            }
            if showsNow {
                Circle()
                    .fill(MVPalette.calendarNow)
                    .frame(width: 8, height: 8)
                    .offset(x: width - 4, y: CGFloat(geometry.y(minute: Double(nowMinute))) - 4)
            }
        }
        .frame(width: width, height: CGFloat(geometry.contentHeight), alignment: .topLeading)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityHidden(true)
    }

    private var nowMinute: Int { MVWallClock(store.now, in: store.clock.timeZone).minuteOfDay }

    private func label(_ item: MVCalendarGutterLabel) -> some View {
        let color: Color =
            switch item.kind {
            case .hour: .secondary
            case .now: MVPalette.calendarNow
            case .moving: MVPalette.tint
            }
        return Text(item.text)
            .font(.caption2.weight(item.kind == .hour ? .regular : .semibold).monospacedDigit())
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(width: width - 6, height: 16, alignment: .trailing)
            .background {
                if item.kind == .moving { Color(uiColor: .systemBackground) }
            }
            .offset(y: CGFloat(geometry.y(minute: Double(item.minute))) - 8)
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
                .frame(height: Self.laneHeight * CGFloat(page.allDayLanes))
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
                        foldPlaced(folded, index: index, columnWidth: columnWidth)
                    }
                }
            }
        }
    }

    /// With two lanes the fold takes the second; with one it stands at the lane's end, where the
    /// bar beside it stops short.
    private var foldsAtLaneEnd: Bool { page.allDayLanes == 1 }
    private static let endFoldWidth: CGFloat = 40

    private func foldPlaced(_ count: Int, index: Int, columnWidth: CGFloat) -> some View {
        let lane = CalendarGridHeaderPage.laneHeight
        let x =
            foldsAtLaneEnd ? columnWidth * CGFloat(index + 1) - Self.endFoldWidth : columnWidth * CGFloat(index) + 1
        return fold(count, day: page.days[index])
            .frame(width: foldsAtLaneEnd ? Self.endFoldWidth - 1 : columnWidth - 2, height: lane - 2)
            .offset(x: x, y: foldsAtLaneEnd ? 0 : lane)
    }

    private func bar(_ item: MVCalendarAllDayItem, columnWidth: CGFloat) -> some View {
        let color = MVPalette.calendarColor(hex: item.colorHex)
        let span = CGFloat(item.endColumn - item.startColumn + 1)
        let shortened =
            foldsAtLaneEnd && page.foldedPerColumn.indices.contains(item.endColumn)
            && page.foldedPerColumn[item.endColumn] > 0
        let corners = RectangleCornerRadii(
            topLeading: item.continuesBefore ? 0 : 5, bottomLeading: item.continuesBefore ? 0 : 5,
            bottomTrailing: item.continuesAfter ? 0 : 5, topTrailing: item.continuesAfter ? 0 : 5)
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
                .clipShape(UnevenRoundedRectangle(cornerRadii: corners))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(item.isStruck ? 0.5 : 1)
        .accessibilityLabel(item.accessibilityLabel)
        .frame(
            width: columnWidth * span - 2 - (shortened ? Self.endFoldWidth : 0),
            height: CalendarGridHeaderPage.laneHeight - 2
        )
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
