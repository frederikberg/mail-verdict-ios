import MailVerdictKit
import SwiftUI

/// What a List row opens: the event as the phone knows it, at once — its calendar, title, when and
/// where. The full page (guests, answering, reminders, actions) replaces this screen's body.
struct CalendarEventPage: View {
    let key: MVEventKey
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: MVCalendarStore

    init(key: MVEventKey, environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.key = key
        self.environment = environment
        self.connection = connection
        _store = State(
            initialValue: CalendarStoreHolder.shared.store(for: connection, serverURL: environment.backendURL))
    }

    var body: some View {
        content
            .navigationBarTitleDisplayMode(.inline)
            .task { await store.load() }
    }

    @ViewBuilder
    private var content: some View {
        if let row = row {
            List {
                Section {
                    if let calendar = calendarName {
                        Label(calendar, systemImage: "circle.fill")
                            .foregroundStyle(MVPalette.calendarColor(hex: row.colorHex))
                            .font(.subheadline)
                    }
                    Text(row.title)
                        .font(.title2.weight(.semibold))
                        .strikethrough(row.isStruck)
                    Text([row.timeTop, row.timeBottom].compactMap { $0 }.joined(separator: " – "))
                        .foregroundStyle(.secondary)
                    if let detail = row.detail {
                        Label(detail, systemImage: row.detailSymbol ?? "info.circle")
                            .foregroundStyle(
                                row.detailTone == .refused
                                    ? AnyShapeStyle(MVPalette.destructive) : AnyShapeStyle(.secondary))
                    }
                }
            }
        } else {
            ContentUnavailableView(
                "This event is not on this phone", systemImage: "calendar.badge.exclamationmark",
                description: Text("It may have been deleted or moved."))
        }
    }

    /// The row the List drew for this event, so the page shows exactly what was tapped.
    private var row: MVCalendarEventRow? {
        for case .event(let event) in store.rows where event.key == key { return event }
        return nil
    }

    private var calendarName: String? {
        if let event = store.event(key) { return store.calendar(event.calendarId)?.displayName }
        if let queued = store.queued(key) { return store.calendar(queued.calendarId)?.displayName }
        return nil
    }
}
