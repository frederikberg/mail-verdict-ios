import MailVerdictKit

/// The one way into the calendar's quick sheet from outside the calendar: "New event with Lena" on
/// a person's page and "New Event from This Mail" in the reader's Options. Neither line shows while
/// `isAvailable` is false, so nothing pressable does nothing; the quick sheet's own code makes it
/// true and opens itself in `open`.
@MainActor
enum NewEventEntry {
    static var isAvailable: Bool { false }

    static func open(_ request: MVNewEventRequest, environment: AppEnvironment, connection: AppEnvironment.Connection) {
    }
}
