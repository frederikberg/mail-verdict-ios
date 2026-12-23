import Foundation
import Observation

/// The two calls the calendar settings screen makes for the person's defaults for new events.
public protocol MVCalendarSettingsBackend: Sendable {
    func getCalendarSettings() async throws -> MVCalendarSettings
    func updateCalendarSettings(_ update: MVCalendarSettingsUpdate) async throws -> MVCalendarSettings
}

extension MVApiClient: MVCalendarSettingsBackend {}

/// The calendar settings screen's "New events" section: the calendar, the length and the reminder a
/// new event starts with, the person's server settings, so the web and every phone start new
/// events the same way. Each change is written at once and shown at once; a refusal puts the value
/// back and says so under the section, naming the value that stays.
@Observable
@MainActor
public final class MVCalendarSettingsStore {
    public enum Field: Hashable, Sendable {
        case calendar, length, reminder
    }

    /// The lengths offered, in minutes.
    public static let lengths = [15, 30, 45, 60, 90, 120]

    /// The settings as shown: the server's, with a change on its way already applied.
    public private(set) var settings: MVCalendarSettings?
    public private(set) var saving: Set<Field> = []
    /// Why the last change was not kept, under the section.
    public private(set) var failure: String?
    /// The settings could not be read and nothing is known.
    public private(set) var loadFailure: String?

    public let calendarStore: MVCalendarStore
    private let backend: any MVCalendarSettingsBackend

    public init(calendarStore: MVCalendarStore, backend: any MVCalendarSettingsBackend) {
        self.calendarStore = calendarStore
        self.backend = backend
        settings = calendarStore.eventSettings
    }

    /// Reads the settings; what the calendar's copy holds shows meanwhile.
    public func load() async {
        do {
            let read = try await backend.getCalendarSettings()
            loadFailure = nil
            guard saving.isEmpty else { return }
            settings = read
            calendarStore.takeEventSettings(read)
        } catch {
            guard !error.mvIsCancellation else { return }
            if settings == nil { loadFailure = error.mvUserMessage }
        }
    }

    // MARK: - What the rows show

    /// The calendars a new event can go to.
    public var calendarChoices: [MVCalendar] { calendarStore.writableCalendars }

    /// The calendar new events go to: the chosen one, else the first writable, the way a new event
    /// picks it when the phone has used none yet.
    public var calendar: MVCalendar? {
        let choices = calendarChoices
        return choices.first { $0.id == settings?.defaultCalendarId } ?? choices.first
    }

    public var lengthText: String { Self.lengthText(settings?.defaultEventDurationMinutes) }

    public static func lengthText(_ minutes: Int?) -> String {
        guard let minutes else { return "—" }
        if minutes % 60 == 0 { return minutes == 60 ? "1 hour" : "\(minutes / 60) hours" }
        return minutes < 60 ? "\(minutes) minutes" : MVCalendarRelativeText.duration(minutes: minutes)
    }

    public var reminderText: String { Self.reminderText(settings?.defaultReminderMinutes) }

    /// "15 min before", "None".
    public static func reminderText(_ minutes: Int?) -> String {
        guard let minutes else { return "None" }
        return MVCalendarClock.reminderText(offsetMinutes: -minutes) ?? "None"
    }

    /// The reminders offered, in minutes before the start; `nil` is none.
    public static var reminderChoices: [Int?] { [nil] + MVReminderPresets.timedMinutesBefore.map { Optional($0) } }

    // MARK: - Writing

    public func setCalendar(_ calendar: MVCalendar) async {
        guard calendar.id != settings?.defaultCalendarId else { return }
        await write(.calendar, MVCalendarSettingsUpdate(defaultCalendarId: .some(calendar.id))) {
            $0.with(calendar: calendar.id)
        }
    }

    public func setLength(_ minutes: Int) async {
        guard minutes != settings?.defaultEventDurationMinutes else { return }
        await write(.length, MVCalendarSettingsUpdate(defaultEventDurationMinutes: minutes)) {
            $0.with(length: minutes)
        }
    }

    /// `nil`: new events start without a reminder.
    public func setReminder(_ minutes: Int?) async {
        guard settings == nil || minutes != settings?.defaultReminderMinutes else { return }
        await write(.reminder, MVCalendarSettingsUpdate(defaultReminderMinutes: .some(minutes))) {
            $0.with(reminder: minutes)
        }
    }

    private func write(
        _ field: Field, _ update: MVCalendarSettingsUpdate, change: (MVCalendarSettings) -> MVCalendarSettings
    ) async {
        guard let before = settings else {
            failure = "The settings are not read yet. Nothing was changed."
            return
        }
        failure = nil
        settings = change(before)
        saving.insert(field)
        defer { saving.remove(field) }
        do {
            let saved = try await backend.updateCalendarSettings(update)
            settings = saved
            calendarStore.takeEventSettings(saved)
        } catch {
            guard !error.mvIsCancellation else { return }
            settings = before
            failure = "Not saved: \(error.mvUserMessage). \(Self.keeps(field, before, calendars: calendarChoices))"
        }
    }

    /// "The length stays 1 hour."
    static func keeps(_ field: Field, _ settings: MVCalendarSettings, calendars: [MVCalendar]) -> String {
        switch field {
        case .calendar:
            let name =
                calendars.first { $0.id == settings.defaultCalendarId }?.displayName ?? calendars.first?.displayName
            return name.map { "New events still go to \($0)." } ?? "Nothing was changed."
        case .length:
            return "The length stays \(lengthText(settings.defaultEventDurationMinutes))."
        case .reminder:
            return settings.defaultReminderMinutes == nil
                ? "New events still start without a reminder."
                : "The reminder stays \(reminderText(settings.defaultReminderMinutes).lowercased())."
        }
    }
}

extension MVCalendarSettings {
    func with(calendar: UUID? = nil, length: Int? = nil) -> MVCalendarSettings {
        MVCalendarSettings(
            defaultEventDurationMinutes: length ?? defaultEventDurationMinutes,
            defaultCalendarId: calendar ?? defaultCalendarId, defaultReminderMinutes: defaultReminderMinutes)
    }

    func with(reminder: Int?) -> MVCalendarSettings {
        MVCalendarSettings(
            defaultEventDurationMinutes: defaultEventDurationMinutes, defaultCalendarId: defaultCalendarId,
            defaultReminderMinutes: reminder)
    }
}
