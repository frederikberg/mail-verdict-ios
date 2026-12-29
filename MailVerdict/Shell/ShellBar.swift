import MailVerdictKit
import SwiftUI

/// The bottom row of the three root screens: the tabs Mail, Calendar and Contacts in one glass
/// capsule, then the round search and create buttons of the area on show. Shown only to a person
/// with a calendar server (`MVShell.barShows`).
///
/// The capsule keeps one width on every area, the buttons' room kept empty where an area has
/// none, so a tab is under the thumb where it was a moment ago. Behind the row the screen fades
/// to its own background, so what scrolls under the bar ends softly instead of reading through
/// the glass. Its text stops growing at the largest ordinary size; a long press on a tab shows
/// its name large, as the system's tab bars do. As a rail (a short window) the same pieces stand
/// one under the other at the leading edge, beside the content rather than over it, scrolling
/// when the window is lower than they are.
struct ShellBar: View {
    let shell: MVShell
    /// Waiting invitation items, the Calendar tab's amber badge.
    let invitations: Int?
    /// Something waits behind Mailboxes' bell (`MVDeviceBadgeStore.showsMailDot`): the Mail tab's
    /// dot, in the bell's own red, since it stands for the same thing.
    let mailDot: Bool
    var isRail = false
    let search: () -> Void
    let create: () -> Void

    var body: some View {
        if isRail { rail } else { row }
    }

    private var row: some View {
        HStack(spacing: 10) {
            tabs
            searchButton
            createButton
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .background(alignment: .bottom) { ShellBarBackdrop(area: shell.shownArea) }
    }

    private var rail: some View {
        ScrollView(.vertical) {
            VStack(spacing: 10) {
                tabs.frame(width: ShellBar.railWidth)
                searchButton
                createButton
            }
            .padding(.vertical, 8)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .background { ShellRailBackdrop(area: shell.shownArea) }
    }

    /// The rail's tabs: wide enough for a tab's name under its symbol.
    static let railWidth: CGFloat = 68

    @ViewBuilder
    private var searchButton: some View {
        if shell.shownArea.offersSearch {
            ShellRoundButton(
                symbol: "magnifyingglass", label: "Search \(shell.shownArea.title.lowercased())", filled: false,
                action: search)
        } else {
            ShellRoundButton.room
        }
    }

    @ViewBuilder
    private var createButton: some View {
        if shell.shownArea.offersCreate {
            ShellRoundButton(symbol: createSymbol, label: createLabel, filled: true, action: create)
        } else {
            ShellRoundButton.room
        }
    }

    private var tabs: some View {
        let layout = isRail ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            ForEach(MVRootArea.allCases) { area in
                ShellTab(
                    area: area, selected: area == shell.shownArea,
                    badge: area == .calendar ? MVShellBadge.text(invitations) : nil,
                    dot: area == .mail && mailDot, isRail: isRail
                ) {
                    shell.select(area)
                }
            }
        }
        .padding(4)
        .glassEffect(.regular, in: Capsule())
    }

    private var createSymbol: String {
        switch shell.shownArea {
        case .mail: return MVSymbols.compose
        case .calendar: return "plus"
        case .contacts: return "person.badge.plus"
        }
    }

    private var createLabel: String {
        switch shell.shownArea {
        case .mail: return "New Message"
        case .calendar: return "New Event"
        case .contacts: return "New Contact"
        }
    }
}

/// One tab: its symbol over its name, tinted and on a pale capsule when it is the area on show.
private struct ShellTab: View {
    let area: MVRootArea
    let selected: Bool
    let badge: String?
    let dot: Bool
    let isRail: Bool
    let action: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                icon
                    .frame(height: 24)
                    .overlay(alignment: .topTrailing) { badgeView }
                // The rail is too narrow for a name at the accessibility sizes; held, the tab shows it large.
                if !(isRail && typeSize.isAccessibilitySize) {
                    Text(area.title)
                        .font(.caption2.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(selected ? MVPalette.tint : Color.primary)
            .background(Capsule().fill(selected ? MVPalette.tint.opacity(0.15) : Color.clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier("shell-tab-\(area.rawValue)")
        .accessibilityShowsLargeContentViewer {
            Label(area.title, systemImage: largeSymbol)
        }
    }

    private var largeSymbol: String {
        switch area {
        case .mail: return "envelope"
        case .calendar: return "calendar"
        case .contacts: return "person.2"
        }
    }

    @ViewBuilder
    private var icon: some View {
        switch area {
        case .mail:
            Image(systemName: "envelope").font(.title3)
        case .calendar:
            CalendarDayIcon()
        case .contacts:
            Image(systemName: "person.2").font(.title3)
        }
    }

    @ViewBuilder
    private var badgeView: some View {
        if let badge {
            Text(badge)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .frame(minWidth: 18, minHeight: 18)
                .background(Capsule().fill(MVPalette.calendarWaits))
                .offset(x: 10, y: -6)
                .accessibilityHidden(true)
        } else if dot {
            // Centred where the number's capsule is centred: its 18 pt height, its offset.
            Circle()
                .fill(.red)
                .frame(width: 10, height: 10)
                .padding(4)
                .offset(x: 10, y: -6)
                .accessibilityHidden(true)
        }
    }

    private var accessibilityText: String {
        if dot { return "\(area.title), new notifications" }
        guard let badge else { return area.title }
        return badge == "1" ? "\(area.title), 1 invitation waits" : "\(area.title), \(badge) invitations wait"
    }
}

/// A calendar sheet with today's day number on it; the number changes at midnight.
private struct CalendarDayIcon: View {
    var body: some View {
        TimelineView(.everyMinute) { context in
            sheet(day: Calendar.current.component(.day, from: context.date))
        }
    }

    private func sheet(day: Int) -> some View {
        VStack(spacing: 0) {
            Rectangle().frame(height: 4)
            Text("\(day)")
                .font(.system(size: 10, weight: .bold))
                .monospacedDigit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 22, height: 20)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(lineWidth: 1.5))
    }
}

/// What lies behind the bar row: the screen's own background, faded in from a little above the
/// row down to the screen's bottom edge, so rows passing under the bar dissolve rather than show
/// between and through the glass.
private struct ShellBarBackdrop: View {
    let area: MVRootArea

    var body: some View {
        LinearGradient(
            stops: [
                .init(color: background.opacity(0), location: 0),
                .init(color: background.opacity(0.92), location: 0.35),
                .init(color: background, location: 1),
            ], startPoint: .top, endPoint: .bottom
        )
        .padding(.top, -28)
        .ignoresSafeArea(edges: .bottom)
        .allowsHitTesting(false)
    }

    /// Mailboxes is a grouped list on its grey; the calendar and the contacts are plain lists.
    private var background: Color {
        area == .mail ? Color(uiColor: .systemGroupedBackground) : Color(uiColor: .systemBackground)
    }
}

/// What lies behind the rail: the screen's own background, so the rail reads as the screen's
/// edge, not as a strip of another colour.
private struct ShellRailBackdrop: View {
    let area: MVRootArea

    var body: some View {
        (area == .mail ? Color(uiColor: .systemGroupedBackground) : Color(uiColor: .systemBackground))
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}

/// The round search and create buttons beside the tabs.
private struct ShellRoundButton: View {
    /// The room of a button an area does not have, kept so the tabs stay where they are.
    static var room: some View {
        Color.clear.frame(width: 56, height: 56).accessibilityHidden(true)
    }

    let symbol: String
    let label: String
    let filled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(filled ? Color.white : Color.primary)
                .frame(width: 56, height: 56)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(glass, in: Circle())
        .accessibilityLabel(label)
    }

    private var glass: Glass {
        if filled { return Glass.regular.tint(MVPalette.tint).interactive() }
        return Glass.regular.interactive()
    }
}
