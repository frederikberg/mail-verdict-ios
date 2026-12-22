import MailVerdictKit
import SwiftUI

/// The bottom row of the three root screens: the tabs Mail, Calendar and Contacts in one glass
/// capsule, then the round search and create buttons of the area on show. Shown only to a person
/// with a calendar server (`MVShell.barShows`).
struct ShellBar: View {
    let shell: MVShell
    /// Waiting invitation items, the Calendar tab's amber badge.
    let invitations: Int?
    let search: () -> Void
    let create: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            tabs
            if shell.shownArea.offersSearch {
                ShellRoundButton(
                    symbol: "magnifyingglass", label: "Search \(shell.shownArea.title.lowercased())", filled: false,
                    action: search)
            }
            if shell.shownArea.offersCreate {
                ShellRoundButton(
                    symbol: createSymbol, label: createLabel, filled: true, action: create)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(MVRootArea.allCases) { area in
                ShellTab(
                    area: area, selected: area == shell.shownArea,
                    badge: area == .calendar ? MVShellBadge.text(invitations) : nil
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
        case .mail: return "New message"
        case .calendar: return "New event"
        case .contacts: return "New contact"
        }
    }
}

/// One tab: its symbol over its name, tinted and on a pale capsule when it is the area on show.
private struct ShellTab: View {
    let area: MVRootArea
    let selected: Bool
    let badge: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                icon
                    .frame(height: 24)
                    .overlay(alignment: .topTrailing) { badgeView }
                Text(area.title)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(selected ? MVPalette.tint : Color.primary)
            .background(Capsule().fill(selected ? MVPalette.tint.opacity(0.15) : Color.clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier("shell-tab-\(area.rawValue)")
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
        }
    }

    private var accessibilityText: String {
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

/// The round search and create buttons beside the tabs.
private struct ShellRoundButton: View {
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
