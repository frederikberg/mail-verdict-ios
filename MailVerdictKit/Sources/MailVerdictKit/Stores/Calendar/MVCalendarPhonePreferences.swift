import Foundation

/// The calendar choices that belong to this phone, not to the server: whether declined events are
/// shown, whether the phone's own Birthdays calendar is, and whether week numbers are. Kept in the
/// app's preferences, so they hold across launches.
public struct MVCalendarPhonePreferences {
    public enum Key: String, CaseIterable {
        case showsDeclined = "calendar.showsDeclined"
        case showsBirthdays = "calendar.showsBirthdays"
        case showsWeekNumbers = "calendar.showsWeekNumbers"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// `nil` while the person never chose.
    public func value(for key: Key) -> Bool? {
        defaults.object(forKey: key.rawValue) as? Bool
    }

    public func set(_ value: Bool, for key: Key) {
        defaults.set(value, forKey: key.rawValue)
    }
}
