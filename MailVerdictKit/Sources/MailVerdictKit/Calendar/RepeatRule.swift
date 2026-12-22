import Foundation

/// A repeat rule as the event form edits it, and the RRULE it is written as — the editing half of
/// the web's `lib/recurrence.ts`; `RecurrenceSentence` is the reading half and says the rule in
/// words. The form covers every n days, weeks on chosen weekdays, months on a day of the month or an
/// nth weekday, and years, ending never, on a day or after a number of times. A stored rule using
/// anything else has no `RepeatRule`: the form shows its sentence and keeps it as stored.
public struct RepeatRule: Equatable, Sendable {
    public enum Frequency: String, Sendable, CaseIterable {
        case daily = "DAILY", weekly = "WEEKLY", monthly = "MONTHLY", yearly = "YEARLY"
    }

    public enum Monthly: Equatable, Sendable {
        /// A day of the month; -1 for the last.
        case day(Int)
        /// The nth weekday of the month; -1 for the last.
        case weekday(nth: Int, MVWeekday)
    }

    public enum End: Equatable, Sendable {
        case never
        /// The last day an occurrence may fall on, in the event's own zone.
        case until(MVCalendarDay)
        case count(Int)
    }

    public var frequency: Frequency
    public var interval: Int
    /// Weekly only; empty means the start's own weekday.
    public var weekdays: [MVWeekday]
    /// Monthly only; nil means the start's own day of the month.
    public var monthly: Monthly?
    public var end: End

    public init(
        frequency: Frequency, interval: Int = 1, weekdays: [MVWeekday] = [], monthly: Monthly? = nil,
        end: End = .never
    ) {
        self.frequency = frequency
        self.interval = interval
        self.weekdays = weekdays
        self.monthly = monthly
        self.end = end
    }

    private static let knownParts: Set<String> = ["FREQ", "INTERVAL", "BYDAY", "BYMONTHDAY", "UNTIL", "COUNT", "WKST"]

    /// The RRULE for an event that is all-day or timed in `timeZone`. A timed event's end day is
    /// written as the last second of that day in its zone, as the UTC instant RFC 5545 requires
    /// beside a zoned start; an all-day event's as the date itself.
    public func rrule(allDay: Bool, timeZone: TimeZone) -> String {
        var parts = ["FREQ=\(frequency.rawValue)"]
        if interval > 1 { parts.append("INTERVAL=\(interval)") }
        if frequency == .weekly, !weekdays.isEmpty {
            parts.append("BYDAY=" + MVWeekday.allCases.filter(weekdays.contains).map(\.code).joined(separator: ","))
        }
        if frequency == .monthly, let monthly {
            switch monthly {
            case .day(let day): parts.append("BYMONTHDAY=\(day)")
            case .weekday(let nth, let weekday): parts.append("BYDAY=\(nth)\(weekday.code)")
            }
        }
        switch end {
        case .never: break
        case .count(let n): parts.append("COUNT=\(n)")
        case .until(let day):
            if allDay {
                parts.append("UNTIL=" + String(format: "%04d%02d%02d", day.year, day.month, day.day))
            } else {
                let lastSecond = MVWallClock(day: day, hour: 23, minute: 59).instant(in: timeZone)
                    .addingTimeInterval(59)
                parts.append("UNTIL=" + CalendarTimeRules.utcText(lastSecond).filter { $0 != "-" && $0 != ":" })
            }
        }
        return parts.joined(separator: ";")
    }

    /// The form's reading of a stored rule, or nil when the form cannot show all of it.
    public static func parse(_ rrule: String, timeZone: TimeZone) -> RepeatRule? {
        var body = rrule.trimmingCharacters(in: .whitespaces)
        if body.uppercased().hasPrefix("RRULE:") { body = String(body.dropFirst(6)) }
        var parts: [String: String] = [:]
        for piece in body.split(separator: ";") {
            let pair = piece.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2 else { continue }
            parts[pair[0].trimmingCharacters(in: .whitespaces).uppercased()] =
                pair[1].trimmingCharacters(in: .whitespaces).uppercased()
        }
        guard let frequency = parts["FREQ"].flatMap(Frequency.init(rawValue:)),
            parts.keys.allSatisfy(knownParts.contains)
        else { return nil }
        var rule = RepeatRule(frequency: frequency, interval: max(1, parts["INTERVAL"].flatMap { Int($0) } ?? 1))

        if let until = parts["UNTIL"] {
            guard let day = untilDay(until, timeZone: timeZone) else { return nil }
            rule.end = .until(day)
        } else if let count = parts["COUNT"] {
            rule.end = .count(max(1, Int(count) ?? 1))
        }

        let byDay = parts["BYDAY"]?.split(separator: ",").map(String.init) ?? []
        let byMonthDay = parts["BYMONTHDAY"]?.split(separator: ",").map(String.init) ?? []
        switch frequency {
        case .weekly:
            guard byMonthDay.isEmpty else { return nil }
            let days = byDay.map(MVWeekday.init(code:))
            guard !days.contains(nil) else { return nil }
            rule.weekdays = MVWeekday.allCases.filter { days.contains($0) }
        case .monthly:
            if byDay.count == 1, byMonthDay.isEmpty {
                guard let (nth, weekday) = nthWeekday(byDay[0]) else { return nil }
                rule.monthly = .weekday(nth: nth, weekday)
            } else if byMonthDay.count == 1, byDay.isEmpty {
                guard let day = Int(byMonthDay[0]), day == -1 || (1...31).contains(day) else { return nil }
                rule.monthly = .day(day)
            } else if !byDay.isEmpty || !byMonthDay.isEmpty {
                return nil
            }
        case .daily, .yearly:
            guard byDay.isEmpty, byMonthDay.isEmpty else { return nil }
        }
        return rule
    }

    /// "2FR", "-1MO", "+3TU": one digit, as the web's pattern allows.
    private static func nthWeekday(_ value: String) -> (Int, MVWeekday)? {
        guard value.count >= 3, let weekday = MVWeekday(code: String(value.suffix(2))) else { return nil }
        let prefix = value.dropLast(2)
        guard prefix.count <= 2, prefix.last?.isNumber == true, let nth = Int(prefix),
            nth == -1 || (1...5).contains(nth)
        else { return nil }
        return (nth, weekday)
    }

    /// A date or a floating time names its own day; a UTC instant the day it falls on in `timeZone`.
    private static func untilDay(_ value: String, timeZone: TimeZone) -> MVCalendarDay? {
        let chars = Array(value)
        guard chars.count == 8 || chars.count == 15 || chars.count == 16, chars.allSatisfy({ $0.isASCII }) else {
            return nil
        }
        func number(_ range: Range<Int>) -> Int? { Int(String(chars[range])) }
        guard let y = number(0..<4), let m = number(4..<6), let d = number(6..<8) else { return nil }
        let day = MVCalendarDay(year: y, month: m, day: d)
        guard day.exists else { return nil }
        if chars.count == 8 { return day }
        guard chars[8] == "T", let h = number(9..<11), let mi = number(11..<13), let s = number(13..<15) else {
            return nil
        }
        if chars.count == 15 { return day }
        guard chars[15] == "Z" else { return nil }
        let instant = day.utcMidnight.addingTimeInterval(TimeInterval(h * 3600 + mi * 60 + s))
        return MVWallClock(instant, in: timeZone).day
    }

    public struct Preset: Equatable, Sendable {
        public let label: String
        public let rrule: String
    }

    /// The common rules for an event on `day`, each named for that day: "Every week on Thursday",
    /// "Every month on the first Thursday".
    public static func presets(for day: MVCalendarDay) -> [Preset] {
        let weekday = day.weekday
        let nth = (day.day - 1) / 7 + 1
        var presets = [
            Preset(label: "Every day", rrule: "FREQ=DAILY"),
            Preset(label: "Every weekday (Monday to Friday)", rrule: "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"),
            Preset(label: "Every week on \(weekday.name)", rrule: "FREQ=WEEKLY;BYDAY=\(weekday.code)"),
            Preset(label: "Every 2 weeks on \(weekday.name)", rrule: "FREQ=WEEKLY;INTERVAL=2;BYDAY=\(weekday.code)"),
            Preset(label: "Every month on the \(ordinalDay(day.day))", rrule: "FREQ=MONTHLY;BYMONTHDAY=\(day.day)"),
        ]
        if nth <= 4 {
            presets.append(
                Preset(
                    label: "Every month on the \(ordinalWords[nth]!) \(weekday.name)",
                    rrule: "FREQ=MONTHLY;BYDAY=\(nth)\(weekday.code)"))
        }
        if day.adding(days: 7).month != day.month {
            presets.append(
                Preset(label: "Every month on the last \(weekday.name)", rrule: "FREQ=MONTHLY;BYDAY=-1\(weekday.code)"))
        }
        presets.append(Preset(label: "Every year on \(day.day) \(months[day.month - 1])", rrule: "FREQ=YEARLY"))
        return presets
    }

    private static let ordinalWords = [1: "first", 2: "second", 3: "third", 4: "fourth"]
    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    private static func ordinalDay(_ day: Int) -> String {
        let suffix =
            day % 10 == 1 && day != 11
            ? "st" : day % 10 == 2 && day != 12 ? "nd" : day % 10 == 3 && day != 13 ? "rd" : "th"
        return "\(day)\(suffix)"
    }
}
