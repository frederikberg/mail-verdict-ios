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

/// How a block's text is set for the width a view gives a column: line by line by
/// `MVCalendarBlockTitle` in every grid, the title smaller in Week's seven narrow columns. A block
/// draws only the lines whose whole height it holds (`MVCalendarBlockTitle.linesThatFit` with the
/// title's line height at the text size in use).
struct CalendarGridDensity: Equatable {
    let isNarrow: Bool
    /// The width of an average letter of the title at the text size in use.
    let letterWidth: CGFloat
    /// The height of one line of the title at the text size in use.
    let lineHeight: CGFloat
    let pointSize: CGFloat

    init(columns: Int, dynamicTypeSize: DynamicTypeSize = .large) {
        isNarrow = columns >= 7
        letterWidth = Self.letterWidth(dynamicTypeSize, narrow: columns >= 7)
        let font = Self.titleUIFont(dynamicTypeSize, narrow: columns >= 7)
        lineHeight = font.lineHeight
        pointSize = font.pointSize
    }

    var titleFont: Font { isNarrow ? .caption2 : .caption }

    /// The title's lines in a block `textWidth` wide that holds `maxLines` whole lines; a cut on
    /// the last line ends in "…" from `MVCalendarBlockTitle.ellipsisWidth` on.
    func titleSetting(_ text: String, textWidth: CGFloat, maxLines: Int) -> MVCalendarBlockTitle.Setting {
        MVCalendarBlockTitle.setting(
            text,
            lettersPerLine: MVCalendarBlockTitle.lettersPerLine(
                width: Double(textWidth), letterWidth: Double(letterWidth)),
            maxLines: maxLines, ellipsis: Double(textWidth) >= MVCalendarBlockTitle.ellipsisWidth)
    }

    /// Measured on the semibold caption the title uses, with a tenth to spare, so a word counted
    /// as fitting does fit.
    static func letterWidth(_ size: DynamicTypeSize, narrow: Bool) -> CGFloat {
        let font = titleUIFont(size, narrow: narrow)
        let sample = "Abcdefghijklmnopqrstuvwxyz" as NSString
        return sample.size(withAttributes: [.font: font]).width / CGFloat(sample.length) * 1.1
    }

    /// The semibold caption the title is set in: `.caption2` in Week, `.caption` elsewhere.
    private static func titleUIFont(_ size: DynamicTypeSize, narrow: Bool) -> UIFont {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
        let base = UIFont.preferredFont(forTextStyle: narrow ? .caption2 : .caption1, compatibleWith: traits)
        return UIFont.systemFont(ofSize: base.pointSize, weight: .semibold)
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
        let blockHeight = max(CGFloat(height) - 1, 4)
        return CalendarGridBlockView(block: block, density: density, width: blockWidth, height: blockHeight) {
            open(block.key)
        }
        .frame(width: blockWidth, height: blockHeight)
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
    /// The block's height, which decides how many whole lines it draws.
    let height: CGFloat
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

    /// The ground fills the frame the block is given and the words are laid over it, so a line
    /// of Week's title longer than the block is cut at its edge and never widens it.
    private var label: some View {
        CalendarBlockBackground(style: groundStyle, color: color, lifted: lifted)
            .overlay(alignment: .topLeading) {
                words
                    .padding(.leading, edgeWidth)
            }
            .overlay(alignment: .leading) { edge }
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            title
            detail
        }
        .opacity(textOpacity)
        .padding(.horizontal, density.isNarrow ? 2 : 4)
        .padding(
            .top,
            CGFloat(
                MVCalendarBlockTitle.topPadding(blockHeight: Double(height), lineHeight: Double(density.lineHeight))))
    }

    /// How many whole lines of the title the block holds: at least one, set smaller where the block of
    /// a quarter of an hour is lower than a line, since an empty block names nothing.
    private var linesThatFit: Int { max(wholeLines, 1) }

    private var wholeLines: Int {
        MVCalendarBlockTitle.linesThatFit(blockHeight: Double(height), lineHeight: Double(density.lineHeight))
    }

    private var shrink: CGFloat { wholeLines > 0 ? 1 : max(height / density.lineHeight, 0.5) }

    /// The second line, under a title drawn whole, in a block wide enough for it and with a
    /// line left.
    private var showsDetail: Bool {
        Double(textWidth) >= MVCalendarBlockTitle.ellipsisWidth && titleSetting.isWhole
            && titleSetting.lines.count < linesThatFit
    }

    private var hasEdge: Bool { block.style != .free && !lifted }
    private var edgeWidth: CGFloat { hasEdge ? 3 : 0 }

    @ViewBuilder
    private var edge: some View {
        if hasEdge {
            Rectangle().fill(color.opacity(block.isStruck ? 0.5 : 1)).frame(width: 3)
        }
    }

    /// The edge and the text's padding: what is left of the width for the words.
    private var textWidth: CGFloat {
        width - edgeWidth - 2 * (density.isNarrow ? 2 : 4)
    }

    private var titleFont: Font {
        let weight: Font.Weight = block.style == .free ? .regular : .semibold
        return shrink < 1
            ? .system(size: density.pointSize * shrink, weight: weight) : density.titleFont.weight(weight)
    }

    private var titleColor: AnyShapeStyle {
        lifted ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary)
    }

    /// The title, one line each, in no more lines than the block holds whole.
    private var titleSetting: MVCalendarBlockTitle.Setting {
        density.titleSetting(block.title, textWidth: textWidth / shrink, maxLines: linesThatFit)
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(titleSetting.lines.enumerated()), id: \.offset) {
                _, line in
                Text(line)
                    .font(titleFont)
                    .strikethrough(block.isStruck)
                    .foregroundStyle(titleColor)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let detail = block.detail, showsDetail {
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
/// day in Day; a birthday's cake opens the person), and under them the all-day area: every all-day
/// event of the page as a pill in its
/// lane, `allDayRows` rows of `rowHeight` high (`MVCalendarAllDayArea`, which the controller keeps
/// for every page), scrolling the lanes that do not fit. A page without any has no area. The
/// area's scroll position belongs to its page: a new page opens at its first lane.
struct CalendarGridHeaderPage: View {
    let store: MVCalendarStore
    /// Which pill shakes because it was long-pressed.
    let drag: CalendarGridDragModel
    let firstDay: MVCalendarDay
    let columns: Int
    let showsDays: Bool
    /// The day headers on one line (a short window).
    let compactDays: Bool
    /// Birthdays stand as the cake in the day headers (or the strip above Day), not in the area.
    let birthdaysInHeaders: Bool
    let allDayRows: Double
    let rowHeight: CGFloat
    /// Where the area's lanes open: the first, or for a screenshot of a scrolled area the last.
    let allDayAnchor: UnitPoint
    let openDay: (MVCalendarDay) -> Void
    let open: (MVEventKey) -> Void
    let refuseLift: (MVEventKey) -> Void

    var body: some View {
        let page = MVCalendarGridBuilder.page(
            firstDay: firstDay, columns: columns,
            input: MVCalendarGridInput(store: store, birthdaysInHeaders: birthdaysInHeaders))
        VStack(spacing: 4) {
            if showsDays {
                days(page)
            }
            if allDayRows > 0 {
                allDayArea(page)
            }
        }
        .padding(.bottom, 4)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func allDayArea(_ page: MVCalendarGridPage) -> some View {
        ScrollView(.vertical) {
            CalendarAllDayLanes(
                page: page, rowHeight: rowHeight, shakeKey: drag.shakeKey, shakes: drag.shakes, open: open,
                refuseLift: refuseLift)
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(allDayAnchor)
        .frame(height: rowHeight * CGFloat(allDayRows))
        .id(page.firstDay)
    }

    private func days(_ page: MVCalendarGridPage) -> some View {
        let strip = store.strip
        return HStack(spacing: 0) {
            ForEach(page.days, id: \.self) { day in
                CalendarStripDayCell(
                    day: stripDay(day, strip: strip), showsLetter: true, compact: compactDays, openBirthday: open
                ) {
                    openDay(day)
                }
                .frame(maxWidth: .infinity)
                .accessibilityHint("Opens the day")
            }
        }
    }

    private func stripDay(_ day: MVCalendarDay, strip: MVCalendarStripBuilder) -> MVCalendarStripDay {
        let week = strip.week(containing: day)
        return week.days.first { $0.day == day } ?? week.days[0]
    }
}

/// The all-day area's lanes: each pill across the days it covers on the page, a lane a row.
struct CalendarAllDayLanes: View {
    let page: MVCalendarGridPage
    let rowHeight: CGFloat
    let shakeKey: MVEventKey?
    let shakes: Int
    let open: (MVEventKey) -> Void
    let refuseLift: (MVEventKey) -> Void

    var body: some View {
        GeometryReader { proxy in
            let columnWidth = proxy.size.width / CGFloat(max(page.columns.count, 1))
            ZStack(alignment: .topLeading) {
                ForEach(page.allDay) { item in
                    placed(item, columnWidth: columnWidth)
                }
            }
        }
        .frame(height: rowHeight * CGFloat(page.allDayLaneCount))
    }

    private func placed(_ item: MVCalendarAllDayItem, columnWidth: CGFloat) -> some View {
        let frame = item.frame(
            columnWidth: Double(columnWidth), rowHeight: Double(rowHeight), gap: Double(CalendarAllDayPill.gap))
        return CalendarAllDayPill(
            item: item, isNarrow: page.columns.count >= 7, shakes: shakeKey == item.key ? shakes : 0,
            open: { open(item.key) }, refuseLift: { refuseLift(item.key) }
        )
        .frame(width: CGFloat(frame.width), height: CGFloat(frame.height))
        .offset(x: CGFloat(frame.x), y: CGFloat(frame.y))
    }
}

/// One all-day event, drawn like a timed block so the area stays as quiet as the hours under it:
/// the calendar's tint over the page (outlined, striped or pale for the same reasons as a block),
/// the calendar's colour as a strong leading edge unless it is marked Free, its title in ink on
/// one line, a gift for a birthday and the repeat mark for a series. In Week's narrow columns the
/// title is smaller, has no marks and is cut at the pill's end without an ellipsis, which would
/// take half of what fits; its first letters are what tells one event from another there.
/// Elsewhere a title too long for the pill drops the marks first, then ends in an ellipsis. An
/// end that runs on past the page is square. A cancelled or declined one sits on the pale ground
/// with faded, struck words. A long press shakes it and says why it does not lift.
///
/// The pill is exactly as wide as the frame it is given (`MVCalendarAllDayItem.frame`): its
/// ground fills that frame and the words are laid over it, so a title can never widen it.
struct CalendarAllDayPill: View {
    let item: MVCalendarAllDayItem
    let isNarrow: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// How many times it was refused a lift: each one more shakes it once.
    var shakes: Int = 0
    let open: () -> Void
    var refuseLift: () -> Void = {}

    /// Room above and below the title inside the pill, and between one lane's pill and the next.
    static let verticalPadding: CGFloat = 4
    static let gap: CGFloat = 2

    /// One lane's height at the text size `category`: the title's line in the font the pill draws
    /// it in, its padding and the gap under it. The header stops growing its text at the largest
    /// standard size, so the lane does too. The pill is framed to exactly this height less the
    /// gap, so a title never outgrows its lane at any size.
    static func rowHeight(for category: UIContentSizeCategory) -> CGFloat {
        let capped: UIContentSizeCategory = category.isAccessibilityCategory ? .extraExtraExtraLarge : category
        let font = UIFont.preferredFont(
            forTextStyle: .caption1, compatibleWith: UITraitCollection(preferredContentSizeCategory: capped))
        return (font.lineHeight + 2 * verticalPadding).rounded(.up) + gap
    }

    private var color: Color { MVPalette.calendarColor(hex: item.colorHex) }

    /// A tap opens it; a long press does not lift it as it would a timed block, and says so
    /// instead of doing nothing.
    var body: some View {
        label
            .onTapGesture(perform: open)
            .onLongPressGesture(minimumDuration: 0.4, perform: refuseLift)
            .modifier(CalendarShake(shakes: CGFloat(shakes)))
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(item.accessibilityLabel)
            .accessibilityHint(item.isBirthday ? "Opens the person" : "Opens the event")
            .accessibilityAction(.default, open)
    }

    private var label: some View {
        CalendarBlockBackground(style: groundStyle, color: color, lifted: false)
            .overlay(alignment: .leading) {
                words
                    .opacity(item.isStruck ? 0.55 : 1)
                    .padding(.leading, edgeWidth)
            }
            .overlay(alignment: .leading) { edge }
            .clipShape(UnevenRoundedRectangle(cornerRadii: corners))
            .contentShape(Rectangle())
    }

    /// A cancelled or declined one is drawn on the pale ground whatever its style, as a block is.
    private var groundStyle: MVCalendarGridBlock.Style { item.isStruck ? .free : item.style }
    private var hasEdge: Bool { item.style != .free }
    private var edgeWidth: CGFloat { hasEdge ? 3 : 0 }

    @ViewBuilder
    private var edge: some View {
        if hasEdge {
            Rectangle().fill(color.opacity(item.isStruck ? 0.5 : 1)).frame(width: 3)
        }
    }

    /// Laid over the ground, so the words take the pill's width and never set it.
    @ViewBuilder
    private var words: some View {
        if isNarrow {
            narrowTitle
                .foregroundStyle(textStyle)
                .padding(.horizontal, 3)
        } else {
            ViewThatFits(in: .horizontal) {
                titleWithMarks
                titleOnly
            }
            .foregroundStyle(textStyle)
            .padding(.horizontal, 6)
        }
    }

    private var titleWithMarks: some View {
        HStack(spacing: 3) {
            if item.isBirthday {
                mark("birthday.cake.fill")
            }
            Text(item.title)
                .font(.caption.weight(item.style == .free ? .regular : .semibold))
                .strikethrough(item.isStruck)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            if item.repeats {
                Spacer(minLength: 0)
                mark("repeat")
            }
        }
    }

    private var titleOnly: some View {
        Text(item.title)
            .font(.caption.weight(item.style == .free ? .regular : .semibold))
            .strikethrough(item.isStruck)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var textStyle: AnyShapeStyle { AnyShapeStyle(.primary) }

    private var corners: RectangleCornerRadii {
        RectangleCornerRadii(
            topLeading: item.continuesBefore ? 0 : 6, bottomLeading: item.continuesBefore ? 0 : 6,
            bottomTrailing: item.continuesAfter ? 0 : 6, topTrailing: item.continuesAfter ? 0 : 6)
    }

    /// One line, by the grids' title rule: cut at the last whole letter that fits the pill, never
    /// inside a letter, with "…" only where the pill is wide enough for one.
    private var narrowTitle: some View {
        GeometryReader { proxy in
            let width = Double(proxy.size.width)
            let line =
                MVCalendarBlockTitle.setting(
                    item.title,
                    lettersPerLine: MVCalendarBlockTitle.lettersPerLine(
                        width: width,
                        letterWidth: Double(CalendarGridDensity.letterWidth(dynamicTypeSize, narrow: true))),
                    maxLines: 1, ellipsis: width >= MVCalendarBlockTitle.ellipsisWidth
                ).lines.first ?? ""
            Text(line)
                .font(.caption2.weight(item.style == .free ? .regular : .semibold))
                .strikethrough(item.isStruck)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(maxHeight: .infinity, alignment: .leading)
        }
    }

    private func mark(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.caption2.weight(.semibold))
            .opacity(0.8)
            .accessibilityHidden(true)
    }
}
