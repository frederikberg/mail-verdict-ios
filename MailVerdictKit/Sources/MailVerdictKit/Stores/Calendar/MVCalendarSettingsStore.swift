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

    /// The calendar new events go to on this phone: the answer the quick sheet, the form and the
    /// calendars sheet's "New events go here" read too, with a change on its way already applied.
    public var calendar: MVCalendar? { defaults.calendar }

    /// The setting's own calendar: the chosen one, else the first writable, the way a new event
    /// picks it when the phone has used none.
    public var defaultCalendar: MVCalendar? {
        let choices = calendarChoices
        return choices.first { $0.id == settings?.defaultCalendarId } ?? choices.first
    }

    /// Under the row while the calendar used last on this phone outranks the setting: "Used last on
    /// this phone. Your default is Personal: pick it to go back to it."
    public var lastPickNote: String? {
        guard let used = calendar, let setting = defaultCalendar, used.id != setting.id else { return nil }
        return "Used last on this phone. Your default is \(setting.displayName): pick it to go back to it."
    }

    private var defaults: MVNewEventDefaults {
        MVNewEventDefaults(writable: calendarChoices, last: calendarStore.lastCalendar, settings: settings)
    }

    public var lengthText: String { Self.lengthText(settings?.defaultEventDurationMinutes) }

    /// "30 min", "1 h", "1 h 30 min": the words the reminder beside it and the event's pills use.
    public static func lengthText(_ minutes: Int?) -> String {
        guard let minutes else { return "—" }
        return MVCalendarRelativeText.duration(minutes: minutes)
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

    /// Picking a calendar is the newer word on where new events go, so the phone's last pick is
    /// forgotten: picking the setting's own calendar writes nothing and takes the phone back to it.
    public func setCalendar(_ calendar: MVCalendar) async {
        guard calendar.id != settings?.defaultCalendarId else {
            calendarStore.forgetCalendarPick()
            return
        }
        let written = await write(.calendar, MVCalendarSettingsUpdate(defaultCalendarId: .some(calendar.id))) {
            $0.with(calendar: calendar.id)
        }
        if written { calendarStore.forgetCalendarPick() }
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

    @discardableResult
    private func write(
        _ field: Field, _ update: MVCalendarSettingsUpdate, change: (MVCalendarSettings) -> MVCalendarSettings
    ) async -> Bool {
        guard let before = settings else {
            failure = "The settings are not read yet. Nothing was changed."
            return false
        }
        failure = nil
        settings = change(before)
        saving.insert(field)
        defer { saving.remove(field) }
        do {
            let saved = try await backend.updateCalendarSettings(update)
            settings = saved
            calendarStore.takeEventSettings(saved)
            return true
        } catch {
            guard !error.mvIsCancellation else { return false }
            settings = before
            let kept = MVNewEventDefaults(writable: calendarChoices, last: calendarStore.lastCalendar, settings: before)
            failure = "Not saved: \(error.mvUserMessage). \(Self.keeps(field, before, calendar: kept.calendar))"
            return false
        }
    }

    /// "The length stays 1 h."; `calendar` is where new events on this phone go while the change is
    /// not kept.
    static func keeps(_ field: Field, _ settings: MVCalendarSettings, calendar: MVCalendar?) -> String {
        switch field {
        case .calendar:
            return calendar.map { "New events still go to \($0.displayName)." } ?? "Nothing was changed."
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
