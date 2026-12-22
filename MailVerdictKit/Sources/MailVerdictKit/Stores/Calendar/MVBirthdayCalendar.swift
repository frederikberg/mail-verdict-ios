import Foundation

/// One contact's birthday in one year, as the phone's own Birthdays calendar draws it: an all-day
/// entry marked Free that cannot be edited and opens the person's page.
public struct MVBirthdayEntry: Equatable, Sendable {
    public let key: MVEventKey
    public let contactId: UUID
    public let day: MVCalendarDay
    /// "Clara Neumann’s birthday": the whole name, so two Claras in the address book stay apart.
    public let title: String
    /// "turns 34", only when the year of birth is known.
    public let age: String?

    /// The day as an all-day occurrence: its UTC midnight to the next.
    public var occurrence: MVCalendarOccurrence {
        let start = Date(timeIntervalSince1970: TimeInterval(day.dayNumber) * 86_400)
        return MVCalendarOccurrence(key: key, start: start, end: start.addingTimeInterval(86_400), allDay: true)
    }
}

/// The calendar the phone draws from the birthdays in its copy of the contacts, on any server: it
/// is not a server calendar, so it is shown or hidden on this phone only and never reminds.
public enum MVBirthdayCalendar {
    public static let name = "Birthdays"
    public static let colorHex = "#db2777"
    static let keyPrefix = "birthday:"

    /// Every birthday of `contacts` on a day of the years `years`. A year of birth that is not known
    /// (`--MM-DD`, or 1604, which the phone's own address book writes for "no year") gives no age;
    /// 29 February falls on 28 February in a year without one; nothing is drawn before the year
    /// of birth.
    public static func entries(_ contacts: [ContactResponse], years: ClosedRange<Int>) -> [MVBirthdayEntry] {
        var entries: [MVBirthdayEntry] = []
        for contact in contacts {
            guard let birthday = MVContactBirthday(contact.birthday) else { continue }
            let born = birthday.year.flatMap { $0 == 1604 ? nil : $0 }
            let name = MVContactNames.withoutTitle(MVContactNames.shownName(contact))
            let title = name.isEmpty ? "Birthday" : "\(name)’s birthday"
            for year in years {
                if let born, year < born { continue }
                let leap = MVContactBirthday.isLeapYear(year)
                let dayOfMonth = birthday.month == 2 && birthday.day == 29 && !leap ? 28 : birthday.day
                let day = MVCalendarDay(year: year, month: birthday.month, day: dayOfMonth)
                let age = born.map { year - $0 }.flatMap { $0 > 0 ? "turns \($0)" : nil }
                entries.append(
                    MVBirthdayEntry(
                        key: key(contactId: contact.id, year: year), contactId: contact.id, day: day, title: title,
                        age: age))
            }
        }
        return entries
    }

    static func key(contactId: UUID, year: Int) -> MVEventKey {
        MVEventKey(objectId: "\(keyPrefix)\(contactId.uuidString.lowercased())", recurrenceId: String(year))
    }

    /// The contact a birthday's key names; `nil` for any other event's key.
    public static func contactId(of key: MVEventKey) -> UUID? {
        guard key.objectId.hasPrefix(keyPrefix) else { return nil }
        return UUID(uuidString: String(key.objectId.dropFirst(keyPrefix.count)))
    }
}
