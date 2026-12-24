import MailVerdictKit
import SwiftUI

/// What the phone's own reminder check says, for every screen where a reminder is seen or set.
/// Read in a view's body, so the line follows a change of the check while the screen is open.
@MainActor
enum ReminderObstacleSource {
    static var current: MVReminderObstacle? {
        #if DEBUG
            if MVFixtureLaunch.isEnabled() { return CalendarFixtures.reminderObstacle }
        #endif
        return CalendarNotifications.shared.settings?.obstacle
    }
}

/// The grey line, amber while it warns, that says this phone will not remind: the same
/// one-paragraph card on the event's page, the form, the quick sheet and the reply confirmation.
/// "Turn on" is offered only where `turnOn` is given (the event's page); elsewhere the line
/// only says it.
struct ReminderObstacleLine: View {
    let line: MVEventPage.ObstacleLine
    var turnOn: ((MVEventPage.ObstacleLine.TurnOn) -> Void)?

    var body: some View {
        EventParagraphCard(
            symbol: "bell.slash", tint: tint,
            background: line.isWarning ? MVPalette.calendarWaits.opacity(0.12) : Color(uiColor: .secondarySystemFill),
            outline: line.isWarning ? MVPalette.calendarWaitsOutline : nil, paragraph: paragraph
        ) { _ in
            if let target = line.turnOn { turnOn?(target) }
        }
    }

    private var tint: Color { line.isWarning ? MVPalette.calendarWaits : .secondary }

    private var paragraph: AttributedString {
        var paragraph = AttributedString(line.lead)
        paragraph.font = .subheadline.weight(.semibold)
        if line.isWarning { paragraph.foregroundColor = tint }
        if let text = line.text { paragraph += AttributedString(" \(text)") }
        if let target = line.turnOn, turnOn != nil {
            paragraph += EventParagraphCard.link(target.title, url: EventParagraphCard.firstLink)
        }
        return paragraph
    }
}
