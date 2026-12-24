import Foundation

/// A stored repeat rule (RFC 5545 RRULE) as a sentence — the reading half of the web's
/// `lib/recurrence.ts`. The editor half has no counterpart here: this app shows events, never
/// edits them.
public enum RecurrenceSentence {
    private enum Freq: String { case daily = "DAILY", weekly = "WEEKLY", monthly = "MONTHLY", yearly = "YEARLY" }

    private enum End {
        case never
        /// The last day an occurrence may fall on, as (year, month, day) in the reader's time zone.
        case until(DateComponents)
        case count(Int)
    }

    private enum MonthlyBy {
        case monthday(Int)
        case weekday(nth: Int, code: String)
    }

    private struct Rule {
        var freq: Freq
        var interval = 1
        var weekdays: [String] = []
        var monthly: MonthlyBy?
        var end = End.never
        /// False when the rule carries parts the sentence cannot state.
        var editable = true
    }

    private static let weekdayCodes = ["MO", "TU", "WE", "TH", "FR", "SA", "SU"]
    private static let weekdayNames = [
        "MO": "Monday", "TU": "Tuesday", "WE": "Wednesday", "TH": "Thursday", "FR": "Friday", "SA": "Saturday",
        "SU": "Sunday",
    ]
    private static let ordinalWords = [1: "first", 2: "second", 3: "third", 4: "fourth", 5: "fifth", -1: "last"]
    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    private static let knownParts: Set<String> = ["FREQ", "INTERVAL", "BYDAY", "BYMONTHDAY", "UNTIL", "COUNT", "WKST"]

    /// A sentence for a stored rule read against the event's start, or nil when it does not repeat.
    public static func describe(rrule: String?, start: Date, timeZone: TimeZone = .current) -> String? {
        guard let rrule, !rrule.isEmpty else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let rule = parse(rrule, calendar: calendar) else { return "Repeats (\(rrule))" }
        return sentence(rule, start: start, calendar: calendar)
    }

    /// The rule in two or three words, for a row that has a line for it and no more: "repeats
    /// monthly", "repeats every 2 weeks", or "repeats" for a rule it cannot read; nil when it does
    /// not repeat. Days, ends and conditions are left to the event's page.
    public static func short(rrule: String?) -> String? {
        guard let rrule, !rrule.isEmpty else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        guard let rule = parse(rrule, calendar: calendar) else { return "repeats" }
        guard rule.interval > 1 else { return "repeats \(rule.freq.rawValue.lowercased())" }
        let unit = ["DAILY": "days", "WEEKLY": "weeks", "MONTHLY": "months", "YEARLY": "years"][rule.freq.rawValue]!
        return "repeats every \(rule.interval) \(unit)"
    }

    private static func parse(_ rrule: String, calendar: Calendar) -> Rule? {
        var parts: [String: String] = [:]
        var body = rrule
        if body.uppercased().hasPrefix("RRULE:") { body = String(body.dropFirst(6)) }
        for piece in body.split(separator: ";", omittingEmptySubsequences: false) {
            let pair = piece.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2, !pair[0].isEmpty else { continue }
            parts[pair[0].trimmingCharacters(in: .whitespaces).uppercased()] =
                pair[1].trimmingCharacters(in: .whitespaces).uppercased()
        }
        guard let freq = parts["FREQ"].flatMap(Freq.init(rawValue:)) else { return nil }
        var rule = Rule(freq: freq)
        rule.editable = parts.keys.allSatisfy(knownParts.contains)
        rule.interval = max(1, parts["INTERVAL"].flatMap { Int($0) } ?? 1)

        if let until = parts["UNTIL"] {
            if let day = untilDay(until, calendar: calendar) {
                rule.end = .until(day)
            } else {
                rule.editable = false
            }
        } else if let count = parts["COUNT"] {
            rule.end = .count(max(1, Int(count) ?? 1))
        }

        let byDay = parts["BYDAY"]?.split(separator: ",").map(String.init) ?? []
        let byMonthDay = parts["BYMONTHDAY"]?.split(separator: ",").map(String.init) ?? []
        switch freq {
        case .weekly:
            if !byMonthDay.isEmpty { rule.editable = false }
            for code in byDay {
                if weekdayCodes.contains(code) { rule.weekdays.append(code) } else { rule.editable = false }
            }
            rule.weekdays = weekdayCodes.filter(rule.weekdays.contains)
        case .monthly:
            if byDay.count == 1, byMonthDay.isEmpty {
                if let (nth, code) = nthWeekday(byDay[0]) {
                    rule.monthly = .weekday(nth: nth, code: code)
                } else {
                    rule.editable = false
                }
            } else if byMonthDay.count == 1, byDay.isEmpty {
                if let day = Int(byMonthDay[0]), day == -1 || (1...31).contains(day) {
                    rule.monthly = .monthday(day)
                } else {
                    rule.editable = false
                }
            } else if !byDay.isEmpty || !byMonthDay.isEmpty {
                rule.editable = false
            }
        case .daily, .yearly:
            if !byDay.isEmpty || !byMonthDay.isEmpty { rule.editable = false }
        }
        return rule
    }

    /// "2FR", "-1MO", "+3TU" — a single digit ordinal, as the web's pattern allows.
    private static func nthWeekday(_ value: String) -> (Int, String)? {
        guard value.count >= 3, let code = Optional(String(value.suffix(2))), weekdayCodes.contains(code),
            let nth = Int(value.dropLast(2)), nth == -1 || (1...5).contains(nth), value.dropLast(2).count <= 2
        else { return nil }
        return (nth, code)
    }

    /// A date-only or floating UNTIL names its own day; a UTC instant names the day it falls on
    /// in the reader's time zone.
    private static func untilDay(_ value: String, calendar: Calendar) -> DateComponents? {
        let digits = Array(value)
        func number(_ range: Range<Int>) -> Int? {
            range.upperBound <= digits.count ? Int(String(digits[range])) : nil
        }
        guard digits.count == 8 || digits.count == 15 || digits.count == 16,
            let y = number(0..<4), let mo = number(4..<6), let d = number(6..<8)
        else { return nil }
        if digits.count == 8 || digits.last != "Z" {
            if digits.count > 8, digits[8] != "T" { return nil }
            return DateComponents(year: y, month: mo, day: d)
        }
        guard digits[8] == "T", let h = number(9..<11), let mi = number(11..<13), let s = number(13..<15) else {
            return nil
        }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        guard let instant = utc.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))
        else { return nil }
        return calendar.dateComponents([.year, .month, .day], from: instant)
    }

    private static func sentence(_ rule: Rule, start: Date, calendar: Calendar) -> String {
        let unit = ["DAILY": "day", "WEEKLY": "week", "MONTHLY": "month", "YEARLY": "year"][rule.freq.rawValue]!
        let every = rule.interval == 1 ? "Every \(unit)" : "Every \(rule.interval) \(unit)s"
        let day = calendar.component(.day, from: start)
        var text = every
        switch rule.freq {
        case .daily:
            break
        case .weekly:
            let days = rule.weekdays.isEmpty ? [weekdayCode(of: start, calendar)] : rule.weekdays
            let weekdaysOnly = days.count == 5 && !days.contains("SA") && !days.contains("SU")
            text =
                weekdaysOnly && rule.interval == 1
                ? "Every weekday" : "\(every) on \(listWords(days.map { weekdayNames[$0]! }))"
        case .monthly:
            switch rule.monthly ?? .monthday(day) {
            case .monthday(let d): text = "\(every) on the \(ordinalDay(d))"
            case .weekday(let nth, let code): text = "\(every) on the \(ordinalWords[nth]!) \(weekdayNames[code]!)"
            }
        case .yearly:
            text = "\(every) on \(day) \(months[calendar.component(.month, from: start) - 1])"
        }
        switch rule.end {
        case .never: break
        case .until(let d): text += ", until \(d.day!) \(months[d.month! - 1]) \(d.year!)"
        case .count(let n): text += ", \(n) time\(n == 1 ? "" : "s")"
        }
        if !rule.editable { text += " (with further conditions)" }
        return text
    }

    private static func weekdayCode(of date: Date, _ calendar: Calendar) -> String {
        weekdayCodes[(calendar.component(.weekday, from: date) + 5) % 7]
    }

    private static func ordinalDay(_ day: Int) -> String {
        if day == -1 { return "last day" }
        let suffix =
            day % 10 == 1 && day != 11
            ? "st" : day % 10 == 2 && day != 12 ? "nd" : day % 10 == 3 && day != 13 ? "rd" : "th"
        return "\(day)\(suffix)"
    }

    private static func listWords(_ words: [String]) -> String {
        guard words.count > 1 else { return words.joined() }
        return words.dropLast().joined(separator: ", ") + " and " + words[words.count - 1]
    }
}
