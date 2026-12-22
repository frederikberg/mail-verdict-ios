import MailVerdictKit
import SwiftUI

/// What the calendar screen adds beyond its List: the calendars sheet, the phone's own Birthdays
/// fed from the contacts on the phone, and
/// forgetting the events declined here once the person leaves the calendar.
@MainActor
struct CalendarScreenExtras: ViewModifier {
    let store: MVCalendarStore
    let manage: MVCalendarManageStore
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection
    @Binding var showsCalendars: Bool

    @State private var contacts: MVContactsStore?

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $showsCalendars) {
                CalendarsSheet(manage: manage, report: report)
            }
            .task { await feedBirthdays() }
            .onChange(of: contacts?.contacts) { _, latest in
                if let latest { store.setBirthdays(from: latest) }
            }
            .onDisappear {
                // A page pushed from the calendar keeps the person in it; anything else is leaving.
                if !MVCalendarStore.staysInCalendar(top: environment.navigationPath.last) { store.leftCalendar() }
            }
    }

    private func feedBirthdays() async {
        let book = ContactsStoreHolder.shared.store(for: connection, serverURL: environment.backendURL)
        #if DEBUG
            // Making the contacts store in a fixture run registers the shared corpus at the real
            // clock; the calendar's events are placed at the fixture clock's 14:02, and later
            // registrations win, so the calendar's are put back.
            if MVFixtureLaunch.isEnabled() {
                CalendarContactsFixtureCorpus.register(now: CalendarFixtures.now, calendar: .current)
            }
        #endif
        contacts = book
        store.setBirthdays(from: book.contacts)
        await book.load()
    }

    private func report(_ failure: String?) {
        guard let failure else { return }
        environment.toasts.show(.init(variant: .warning, message: failure))
    }
}
