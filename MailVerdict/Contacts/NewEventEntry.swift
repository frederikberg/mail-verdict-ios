import MailVerdictKit

/// The one way into the calendar's quick sheet from outside the calendar: "New event with Lena" on
/// a person's page and "New Event from This Mail" in the reader's Options. Both lines are offered
/// only where the calendar and contacts areas are reachable (`MVConnections`, the reader's Options
/// context), so with the areas off neither shows.
@MainActor
enum NewEventEntry {
    static var isAvailable: Bool { true }

    /// Opens the quick sheet with the person's name or the mail's subject in the line, on today,
    /// over the screen it was asked from.
    static func open(_ request: MVNewEventRequest, environment: AppEnvironment, connection: AppEnvironment.Connection) {
        CalendarEditing.shared.openQuick(
            MVQuickEventStore.Context(request), connection: connection, serverURL: environment.backendURL)
    }
}
