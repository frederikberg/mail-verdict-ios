import MailVerdictKit
import Push
import SwiftUI
import UIKit

/// This phone's two calendar switches, Event reminders and Invitations, as rows for the "This
/// phone" section of Calendar settings, which embeds them. A line under each says what it does,
/// or, amber, that it is on and nothing it promises can show.
struct CalendarNotificationRows: View {
    let settings: MVCalendarNotificationSettings
    let environment: AppEnvironment

    var body: some View {
        reminders
            .task { await settings.refreshState() }
        invitations
    }

    private var reminders: some View {
        CalendarNotificationToggle(row: settings.section.reminders, settings: settings, isReminders: true)
    }

    private var invitations: some View {
        CalendarNotificationToggle(row: settings.section.invitations, settings: settings, isReminders: false)
    }
}

private struct CalendarNotificationToggle: View {
    let row: MVCalendarNotificationSection.Row
    let settings: MVCalendarNotificationSettings
    let isReminders: Bool

    var body: some View {
        Toggle(isOn: binding) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                Text(row.line)
                    .font(.subheadline)
                    .foregroundStyle(row.lineIsWarning ? MVPalette.calendarWaits : .secondary)
            }
        }
    }

    private var binding: Binding<Bool> {
        let isOn = row.isOn
        let settings = settings
        let isReminders = isReminders
        return Binding(
            get: { isOn },
            set: { on in
                Task {
                    if isReminders {
                        await settings.setReminders(on)
                    } else {
                        await settings.setInvitations(on)
                    }
                }
            })
    }
}

/// The line on top of Calendar settings when something keeps reminders or invitations from
/// showing: notifications off in the phone's settings, or no push from the server. Draws nothing
/// otherwise.
struct CalendarNotificationsWarning: View {
    let settings: MVCalendarNotificationSettings
    let environment: AppEnvironment
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let warning = settings.section.warning {
            card(warning)
        }
    }

    private func card(_ warning: MVCalendarNotificationSection.Warning) -> some View {
        var paragraph = AttributedString(warning.lead)
        paragraph.font = .subheadline.weight(.semibold)
        paragraph += AttributedString(" \(warning.text)")
        paragraph += EventParagraphCard.link(warning.actionTitle, url: EventParagraphCard.firstLink)
        return EventParagraphCard(
            symbol: "bell.slash", tint: MVPalette.calendarWaits, background: MVPalette.calendarWaits.opacity(0.12),
            outline: MVPalette.calendarWaitsOutline, paragraph: paragraph
        ) { _ in
            act(warning.action)
        }
    }

    private func act(_ action: MVCalendarNotificationSection.Warning.Action) {
        switch action {
        case .systemSettings:
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        case .pushSettings:
            environment.navigationPath.append(.notificationSettings)
        }
    }
}

/// The question the first time Calendar opens: whether this phone reminds at all. Asked once per
/// launch until it is answered; nothing reminds before the answer.
struct CalendarReminderQuestion: ViewModifier {
    let environment: AppEnvironment
    @State private var asking = false
    /// The question's own height with its answers: the sheet opens that tall, so no sentence of
    /// its reason is cut at the buttons.
    @State private var questionHeight: CGFloat = 0
    @State private var detent: PresentationDetent = .medium

    /// A swipe down leaves the question for the next launch rather than asking on every visit.
    @MainActor private static var askedThisLaunch = false

    func body(content: Content) -> some View {
        content
            .task { decide() }
            .sheet(isPresented: $asking) {
                ReminderQuestionSheet(height: $questionHeight) { remind in
                    asking = false
                    Task { await CalendarNotifications.shared.settings?.answer(remind: remind) }
                }
                .presentationDetents(detents, selection: $detent)
                .onChange(of: questionHeight) { _, height in
                    if height > 0 { detent = .height(height + Self.sheetChrome) }
                }
            }
    }

    private var detents: Set<PresentationDetent> {
        questionHeight > 0 ? [.height(questionHeight + Self.sheetChrome), .large] : [.medium, .large]
    }

    /// The sheet's own room beyond its content: the grabber above it.
    private static let sheetChrome: CGFloat = 24

    private func decide() {
        #if DEBUG
            if MVFixtureLaunch.targetScreenId() == "c8-5" { asking = true }
            if MVFixtureLaunch.isEnabled() { return }
        #endif
        guard !Self.askedThisLaunch, CalendarNotifications.shared.calendarShown,
            CalendarNotifications.shared.settings?.asksQuestion == true
        else { return }
        Self.askedThisLaunch = true
        asking = true
    }
}

/// The question with its two answers pinned under it, so they are on screen at every text size;
/// what the words do not fit scrolls above them.
private struct ReminderQuestionSheet: View {
    @Binding var height: CGFloat
    let answer: (Bool) -> Void
    @State private var wordsHeight: CGFloat = 0
    @State private var pinnedHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "bell")
                    .font(.title)
                    .foregroundStyle(MVPalette.tint)
                    .frame(width: 56, height: 56)
                    .background(MVPalette.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityHidden(true)
                Text("Should this phone remind you of events?")
                    .font(.title2.weight(.bold))
                Text(
                    "MailVerdict can show each event's reminder as a notification here, also when the phone has no reception."
                )
                .foregroundStyle(.secondary)
                Text(
                    "If the iPhone's own Calendar app has the same calendars, every reminder comes twice. Let only one of them remind you."
                )
                .foregroundStyle(.secondary)
                Text("Invitations notify like the mail they come in. Both are changed any time in Calendar settings.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                wordsHeight = $0
                height = wordsHeight + pinnedHeight
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            pinned.onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                pinnedHeight = $0
                height = wordsHeight + pinnedHeight
            }
        }
    }

    private var pinned: some View {
        VStack(spacing: 0) {
            Divider()
            buttons.padding(.horizontal, 20).padding(.vertical, 12)
        }
        .background(.bar)
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            Button {
                answer(true)
            } label: {
                Text("Remind me on this phone").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            Button {
                answer(false)
            } label: {
                Text("Not on this phone").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
        }
    }
}

/// Accept or Decline tapped on an invitation's notification: once the page can answer, its reply
/// confirmation opens for that answer; when it cannot, a toast says why. Nothing is sent from the
/// notification itself.
struct NotificationAnswerOpener: ViewModifier {
    let key: MVEventKey
    let ownSide: MVEventOwnSideStore
    let environment: AppEnvironment

    func body(content: Content) -> some View {
        content.task(id: CalendarNotifications.shared.pendingAnswer?.key) { await open() }
    }

    private func open() async {
        guard let pending = CalendarNotifications.shared.pendingAnswer, pending.key == key else { return }
        CalendarNotifications.shared.pendingAnswer = nil
        // The calendar's address and identity arrive after the event; up to ten seconds.
        for _ in 0..<200 where !ownSide.canAnswer {
            try? await Task.sleep(for: .milliseconds(50))
        }
        if let reason = ownSide.whyNotAnswerable {
            environment.toasts.show(MVToast(variant: .warning, message: reason, duration: 0))
            return
        }
        if let reason = await ownSide.answer(pending.accept ? .accepted : .declined, wholeSeries: true) {
            environment.toasts.show(MVToast(variant: .warning, message: reason, duration: 0))
        }
    }
}
