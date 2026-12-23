import Foundation

/// What the line of the quick event sheet is read against. The phone's clock style, first day of
/// the week, language and region are deliberately not part of it: one line reads the same on every
/// phone.
public struct EventLineContext: Sendable {
    public struct CalendarName: Equatable, Sendable {
        public let id: String
        public let name: String

        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    public var now: Date
    public var timeZone: TimeZone
    /// The day selected when the sheet opened; nil means today.
    public var selectedDay: MVCalendarDay?
    public var defaultDurationMinutes: Int
    /// The writable calendars a "/name" can pick, in their own order.
    public var calendars: [CalendarName]

    public init(
        now: Date, timeZone: TimeZone, selectedDay: MVCalendarDay?, defaultDurationMinutes: Int,
        calendars: [CalendarName]
    ) {
        self.now = now
        self.timeZone = timeZone
        self.selectedDay = selectedDay
        self.defaultDurationMinutes = defaultDurationMinutes
        self.calendars = calendars
    }
}

/// A part of the line that was understood.
public struct EventLineReading: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case day, time, duration, place, `repeat`, calendar
    }

    public let kind: Kind
    /// UTF-16 offsets into the line, the unit a text view's ranges use.
    public let range: Range<Int>
}

/// The event a line describes.
public struct EventLineResult: Equatable, Sendable {
    public enum When: Equatable, Sendable {
        case allDay(first: MVCalendarDay, last: MVCalendarDay)
        case timed(start: MVWallClock, end: MVWallClock)
    }

    /// Everything not understood, in the order typed.
    public let title: String
    public let when: When
    /// A length typed in the line; nil when none was. Without a time the event stays all-day and the
    /// length waits for one.
    public let durationMinutes: Int?
    public let place: String?
    public let calendarId: String?
    public let repeatRule: RepeatRule?
    /// No day was typed: the day is the selected one, or today.
    public let dayFromContext: Bool
    /// The event is today, at a time already past.
    public let earlierToday: Bool
    /// What was understood, in line order.
    public let readings: [EventLineReading]
}

/// Reads one typed line ("Lunch with Lena tomorrow 12:30 at Pizzeria Roma") into an event, in
/// English and German at once. Whatever it understands is returned as a reading so it can be shown
/// and taken back; everything else is the title. Of two readings of one kind the later wins and the
/// earlier stays title text. Pure: the clock, zone and calendars come in through the context.
public enum EventLineParser {
    /// `takenBack` are texts the person took back: a reading covering exactly one of them (any case)
    /// is not made, wherever it stands in the line.
    public static func parse(_ line: String, context: EventLineContext, takenBack: [String] = []) -> EventLineResult {
        Scanner(line: line, context: context, takenBack: takenBack).run()
    }
}

// MARK: - Words

private enum Words {
    static let today: Set<String> = ["today", "heute"]
    static let tomorrow: Set<String> = ["tomorrow", "tmr", "tmrw", "morgen"]
    static let dayAfterTomorrow: Set<String> = ["übermorgen", "uebermorgen"]
    static let timeMarkers: Set<String> = ["at", "um"]
    static let rangeStarts: Set<String> = ["from", "von"]
    static let rangeJoins: Set<String> = ["to", "bis"]
    static let dayMarkers: Set<String> = ["on", "am"]
    static let nextMarkers: Set<String> = ["next", "nächsten", "nächster", "nächste", "naechsten"]
    static let everyMarkers: Set<String> = ["every", "jeden", "jede", "jedes"]
    static let durationMarkers: Set<String> = ["for", "für"]
    static let placeMarkers: Set<String> = ["at", "bei"]
    static let noon: Set<String> = ["noon", "mittags"]
    static let dashes: Set<Character> = ["-", "–"]

    /// Day words that count anywhere.
    static let weekdays: [String: MVWeekday] = [
        "monday": .monday, "tuesday": .tuesday, "tue": .tuesday, "tues": .tuesday, "wednesday": .wednesday,
        "thursday": .thursday, "thu": .thursday, "thur": .thursday, "thurs": .thursday, "friday": .friday,
        "fri": .friday, "saturday": .saturday, "sunday": .sunday, "montag": .monday, "dienstag": .tuesday,
        "mittwoch": .wednesday, "donnerstag": .thursday, "freitag": .friday, "samstag": .saturday,
        "sonnabend": .saturday, "sonntag": .sunday,
    ]
    /// English short day words that are also ordinary words ("Buy sun cream"): days only as the
    /// last word, before a time or a date, after "on", "next" or "every", or in a span.
    static let englishShort: [String: MVWeekday] = [
        "mon": .monday, "wed": .wednesday, "sat": .saturday, "sun": .sunday,
    ]
    static let englishShortMarkers: Set<String> = ["on", "next", "every"]
    /// German two-letter day words ("Do laundry", "So what"): days only with a dot, before a time or
    /// a date, after one of `germanMarkers`, after "am" when capitalised, or in a span.
    static let germanShort: [String: MVWeekday] = [
        "mo": .monday, "di": .tuesday, "mi": .wednesday, "do": .thursday, "fr": .friday, "sa": .saturday,
        "so": .sunday,
    ]
    static let germanMarkers: Set<String> = [
        "nächsten", "nächster", "nächste", "naechsten", "jeden", "jede", "von", "bis",
    ]
    /// German three-letter short forms count only with their dot ("Mit." yes, "mit" no).
    static let germanDotted: [String: MVWeekday] = [
        "mon": .monday, "die": .tuesday, "mit": .wednesday, "don": .thursday, "fre": .friday, "sam": .saturday,
        "son": .sunday,
    ]

    static let months: [String: Int] = [
        "jan": 1, "january": 1, "januar": 1, "jänner": 1, "feb": 2, "february": 2, "februar": 2, "mar": 3,
        "march": 3, "mär": 3, "märz": 3, "maerz": 3, "apr": 4, "april": 4, "may": 5, "mai": 5, "jun": 6,
        "june": 6, "juni": 6, "jul": 7, "july": 7, "juli": 7, "aug": 8, "august": 8, "sep": 9, "sept": 9,
        "september": 9, "oct": 10, "october": 10, "okt": 10, "oktober": 10, "nov": 11, "november": 11,
        "dec": 12, "december": 12, "dez": 12, "dezember": 12,
    ]

    static let dayUnits: Set<String> = ["day", "days", "tag", "tage", "tagen"]
    static let weekUnits: Set<String> = ["week", "weeks", "woche", "wochen"]
    static let monthUnits: Set<String> = ["month", "months", "monat", "monate"]
    static let yearUnits: Set<String> = ["year", "years", "jahr", "jahre"]
    static let minuteUnits: Set<String> = ["min", "mins", "minute", "minutes", "minuten"]
    static let hourUnits: Set<String> = ["h", "hr", "hrs", "hour", "hours", "std", "stunde", "stunden"]

    static let repeatWords: [String: RepeatRule.Frequency] = [
        "daily": .daily, "täglich": .daily, "taeglich": .daily, "weekly": .weekly, "wöchentlich": .weekly,
        "woechentlich": .weekly, "monthly": .monthly, "monatlich": .monthly, "yearly": .yearly,
        "annually": .yearly, "jährlich": .yearly, "jaehrlich": .yearly,
    ]

    static func frequency(unit: String) -> RepeatRule.Frequency? {
        if dayUnits.contains(unit) { return .daily }
        if weekUnits.contains(unit) { return .weekly }
        if monthUnits.contains(unit) { return .monthly }
        if yearUnits.contains(unit) { return .yearly }
        return nil
    }
}

// MARK: - Tokens

private struct Token {
    /// The token as typed.
    let text: String
    /// Lower-cased, without trailing ",;!?".
    let word: String
    let start: Int
    /// End of the token without its trailing punctuation.
    let coreEnd: Int
}

private func tokenize(_ units: [UInt16]) -> [Token] {
    let spaces: Set<UInt16> = [0x20, 0x09, 0x0A, 0x0D, 0xA0]
    var tokens: [Token] = []
    var index = 0
    while index < units.count {
        if spaces.contains(units[index]) {
            index += 1
            continue
        }
        let start = index
        while index < units.count, !spaces.contains(units[index]) { index += 1 }
        var coreEnd = index
        while coreEnd > start, [0x2C, 0x3B, 0x21, 0x3F].contains(units[coreEnd - 1]) { coreEnd -= 1 }
        let text = String(decoding: units[start..<index], as: UTF16.self)
        let core = String(decoding: units[start..<coreEnd], as: UTF16.self)
        tokens.append(Token(text: text, word: core.lowercased(), start: start, coreEnd: coreEnd))
    }
    return tokens
}

private func isDigits(_ s: Substring) -> Bool { !s.isEmpty && s.allSatisfy { $0.isASCII && $0.isNumber } }
private func isDigits(_ s: String) -> Bool { isDigits(Substring(s)) }

/// A dotted year: four digits, or two for this century.
private func dottedYear(_ s: Substring) -> Int?? {
    if s.isEmpty { return .some(nil) }
    guard isDigits(s), s.count == 4 || s.count == 2, let y = Int(s) else { return nil }
    return .some(s.count == 2 ? 2000 + y : y)
}

// MARK: - Times

/// A time as typed, before it is read as a time of day.
private struct TimeAtom {
    enum Style { case bare, colon, ampm(pm: Bool), uhr, hour, noon }
    let hour: Int
    let minute: Int
    let style: Style
    let leadingZero: Bool
    let count: Int

    var isBare: Bool {
        if case .bare = style { return true }
        return false
    }

    var isColon: Bool {
        if case .colon = style { return true }
        return false
    }

    var isUhr: Bool {
        if case .uhr = style { return true }
        return false
    }

    /// Minutes after midnight for a time standing alone or starting a range: an hour from 1 to 7,
    /// bare or with a colon and without a leading zero, is the afternoon; every other time is taken
    /// as written.
    var minutes: Int {
        switch style {
        case .noon: return 720
        case .ampm(let pm): return (hour % 12 + (pm ? 12 : 0)) * 60 + minute
        case .bare, .colon: return (!leadingZero && (1...7).contains(hour) ? hour + 12 : hour) * 60 + minute
        case .uhr, .hour: return hour * 60 + minute
        }
    }

    /// Minutes after midnight for a range's end. One that does not say its hour (1 to 12, bare or
    /// with a colon, no leading zero) is the first time after the start a 12-hour dial shows as that
    /// hour; a result not after the start is moved to the next day by the caller.
    func endMinutes(after start: Int) -> Int {
        let open: Bool
        switch style {
        case .bare, .colon: open = !leadingZero && (1...12).contains(hour)
        default: open = false
        }
        guard open else { return minutes }
        let written = hour * 60 + minute
        if written > start { return written }
        if written + 720 > start { return written + 720 }
        return written
    }

    func with(_ style: Style, extra: Int = 0) -> TimeAtom {
        TimeAtom(hour: hour, minute: minute, style: style, leadingZero: leadingZero, count: count + extra)
    }

    /// A time written in one word: "15", "15:30", "3pm", "3:30pm", "15h", "15uhr", "15.30uhr".
    static func parse(_ word: String) -> TimeAtom? {
        var body = Substring(word)
        var suffix: Style?
        if body.hasSuffix("am") || body.hasSuffix("pm") {
            suffix = .ampm(pm: body.hasSuffix("pm"))
            body = body.dropLast(2)
        } else if body.hasSuffix("uhr") {
            suffix = .uhr
            body = body.dropLast(3)
        } else if body.hasSuffix("h") {
            suffix = .hour
            body = body.dropLast()
        }
        let separator: Character =
            suffix.map { if case .uhr = $0 { return body.contains(".") ? "." : ":" } else { return ":" } } ?? ":"
        let pieces = body.split(separator: separator, omittingEmptySubsequences: false)
        guard pieces.count <= 2, isDigits(pieces[0]), pieces[0].count <= 2, let hour = Int(pieces[0]), hour <= 23 else {
            return nil
        }
        var minute = 0
        if pieces.count == 2 {
            guard pieces[1].count == 2, isDigits(pieces[1]), let m = Int(pieces[1]), m < 60 else { return nil }
            minute = m
        }
        let zero = pieces[0].count == 2 && pieces[0].first == "0"
        switch suffix {
        case .ampm:
            guard (1...12).contains(hour) else { return nil }
        case .hour:
            guard pieces.count == 1, (13...23).contains(hour) else { return nil }
        case .uhr:
            break
        default:
            guard pieces.count == 1 || !body.contains(".") else { return nil }
        }
        let style = suffix ?? (pieces.count == 2 ? .colon : .bare)
        return TimeAtom(hour: hour, minute: minute, style: style, leadingZero: zero, count: 1)
    }

    /// The atom with a following "am", "pm", "Uhr" or "h" word taken into it.
    func followed(by word: String?) -> TimeAtom? {
        guard let word else { return nil }
        let plain: Bool
        switch style {
        case .bare, .colon: plain = true
        default: plain = false
        }
        guard plain else { return nil }
        switch word {
        case "am", "pm":
            return (1...12).contains(hour) ? with(.ampm(pm: word == "pm"), extra: 1) : nil
        case "uhr":
            return with(.uhr, extra: 1)
        case "h":
            return isBare && (13...23).contains(hour) ? with(.hour, extra: 1) : nil
        default:
            return nil
        }
    }
}

// MARK: - Matches

private struct DayValue {
    let first: MVCalendarDay
    let last: MVCalendarDay
    /// A bare weekday naming today's weekday, read as a week later; a time typed with it that is
    /// still ahead of now brings it back to today.
    var todaysWeekday = false
}

private enum Value {
    case day(DayValue)
    case time(start: Int, end: Int?)
    case duration(Int)
    case `repeat`(RepeatRule)
    case calendar(String)
    case place(String)

    var kind: EventLineReading.Kind {
        switch self {
        case .day: return .day
        case .time: return .time
        case .duration: return .duration
        case .repeat: return .repeat
        case .calendar: return .calendar
        case .place: return .place
        }
    }
}

private struct Match {
    let first: Int
    let count: Int
    let value: Value
    var tokens: Range<Int> { first..<(first + count) }
}

// MARK: - Scanner

private struct Scanner {
    let units: [UInt16]
    let context: EventLineContext
    let tokens: [Token]
    let takenBack: Set<String>
    let today: MVCalendarDay
    let nowMinute: Int

    init(line: String, context: EventLineContext, takenBack: [String]) {
        units = Array(line.utf16)
        self.context = context
        tokens = tokenize(units)
        self.takenBack = Set(takenBack.map { $0.lowercased() })
        let now = MVWallClock(context.now, in: context.timeZone)
        today = now.day
        nowMinute = now.minuteOfDay
    }

    func word(_ index: Int) -> String? {
        index >= 0 && index < tokens.count ? tokens[index].word : nil
    }

    /// The word with one trailing dot removed, and whether it had one.
    func bareWord(_ index: Int) -> (String, Bool)? {
        guard let w = word(index) else { return nil }
        return w.hasSuffix(".") && w.count > 1 ? (String(w.dropLast()), true) : (w, false)
    }

    func text(_ first: Int, _ count: Int) -> String {
        String(decoding: units[tokens[first].start..<tokens[first + count - 1].coreEnd], as: UTF16.self)
    }

    /// A reading over these tokens may be made: its text was not taken back.
    func allowed(_ first: Int, _ count: Int) -> Bool {
        takenBack.isEmpty || !takenBack.contains(text(first, count).lowercased())
    }

    func allowed(_ match: Match?) -> Match? {
        guard let match, allowed(match.first, match.count) else { return nil }
        return match
    }

    // MARK: Time

    func atom(_ index: Int) -> TimeAtom? {
        guard let w = word(index) else { return nil }
        if Words.noon.contains(w) { return TimeAtom(hour: 12, minute: 0, style: .noon, leadingZero: false, count: 1) }
        if let atom = TimeAtom.parse(w) {
            return atom.followed(by: word(index + 1)) ?? atom
        }
        // "15.30 Uhr": a dot is a time only with Uhr.
        let pieces = w.split(separator: ".", omittingEmptySubsequences: false)
        if pieces.count == 2, word(index + 1) == "uhr", let atom = TimeAtom.parse("\(pieces[0]):\(pieces[1])") {
            return atom.with(.uhr, extra: 1)
        }
        return nil
    }

    /// The minutes of a range. "Uhr" after the end holds for both ends. Before an end with am or pm,
    /// a bare start is the latest time a 12-hour dial shows as that hour before the end ("10-2pm",
    /// "2-4am"; likewise "2:30-4pm"); when none is, it is read as any bare start ("5-4am").
    func range(_ a: TimeAtom, _ b: TimeAtom) -> (Int, Int) {
        var start = a
        if b.isUhr, start.isBare || start.isColon {
            start = start.with(.uhr)
        }
        if case .ampm = b.style, start.isBare || start.isColon, !start.leadingZero, (1...12).contains(start.hour) {
            let end = b.minutes
            let written = start.hour % 12 * 60 + start.minute
            if let latest = [written + 720, written].first(where: { $0 < end }) { return (latest, end) }
        }
        let minutes = start.minutes
        return (minutes, b.endMinutes(after: minutes))
    }

    /// "15:30", "at 9", "from 9 to 10", "9-10:30", "von 9 bis 10 Uhr".
    func time(_ i: Int) -> Match? {
        var best: Match?
        func offer(_ count: Int, _ start: Int, _ end: Int?) {
            if count > best?.count ?? 0, allowed(i, count) {
                best = Match(first: i, count: count, value: .time(start: start, end: end))
            }
        }
        guard let w = word(i) else { return nil }
        let marked = Words.timeMarkers.contains(w) || Words.rangeStarts.contains(w)
        let k = marked ? i + 1 : i

        // A range in words: [from|at] A to B
        if let a = atom(k), let join = word(k + a.count), Words.rangeJoins.contains(join),
            let b = atom(k + a.count + 1),
            marked || !(a.isBare && b.isBare)
        {
            let (start, end) = range(a, b)
            offer(k + a.count + 1 + b.count - i, start, end)
        }
        // A range in one word: [at] 9-10:30 [Uhr|pm]
        if let rangeWord = word(k) {
            let sides = rangeWord.split(omittingEmptySubsequences: false) { Words.dashes.contains($0) }
            if sides.count == 2, let a = TimeAtom.parse(String(sides[0])), let parsed = TimeAtom.parse(String(sides[1]))
            {
                let b = parsed.followed(by: word(k + 1)) ?? parsed
                if marked || !(a.isBare && b.isBare) {
                    let (start, end) = range(a, b)
                    offer(k + b.count - i, start, end)
                }
            }
        }
        // A single time: at|um A, or a time that says its hour.
        if Words.timeMarkers.contains(w), let a = atom(i + 1) {
            offer(1 + a.count, a.minutes, nil)
        } else if !marked, let a = atom(i), !a.isBare {
            offer(a.count, a.minutes, nil)
        }
        return best
    }

    // MARK: Day

    func startsWithCapital(_ index: Int) -> Bool {
        tokens[index].text.unicodeScalars.first?.properties.isUppercase == true
    }

    /// The weekday at `index`, given the word before it that announces a day (if any) and whether it
    /// stands in a span.
    func weekday(_ index: Int, after marker: String?, inSpan: Bool = false) -> MVWeekday? {
        guard let (w, dotted) = bareWord(index) else { return nil }
        if let day = Words.weekdays[w] { return day }
        if dotted, let day = Words.germanDotted[w] { return day }
        let followed = { time(index + 1) != nil || date(index + 1) != nil }
        if let day = Words.englishShort[w], !dotted {
            if inSpan || index == tokens.count - 1 || marker.map(Words.englishShortMarkers.contains) == true
                || followed()
            {
                return day
            }
        }
        if let day = Words.germanShort[w] {
            if dotted || inSpan || marker.map(Words.germanMarkers.contains) == true || followed()
                || (marker == "am" && startsWithCapital(index))
            {
                return day
            }
        }
        return nil
    }

    func dayNumber(_ index: Int) -> Int? {
        guard var w = word(index) else { return nil }
        for suffix in [".", "st", "nd", "rd", "th"] where w.hasSuffix(suffix) {
            w = String(w.dropLast(suffix.count))
            break
        }
        guard isDigits(w), w.count <= 2, let n = Int(w), (1...31).contains(n) else { return nil }
        return n
    }

    func month(_ index: Int) -> Int? { bareWord(index).flatMap { Words.months[$0.0] } }

    func year(_ index: Int) -> Int? {
        guard let w = word(index), w.count == 4, isDigits(w) else { return nil }
        return Int(w)
    }

    /// The day of (day, month, year); without a year the next such day from today on.
    func resolve(_ d: Int, _ m: Int, _ y: Int?) -> MVCalendarDay? {
        if let y {
            let day = MVCalendarDay(year: y, month: m, day: d)
            return day.exists ? day : nil
        }
        for year in today.year...(today.year + 8) {
            let day = MVCalendarDay(year: year, month: m, day: d)
            if day.exists, day >= today { return day }
        }
        return nil
    }

    /// The last day of a span written without its year: in the first day's year, or the next.
    func resolveEnd(_ d: Int, _ m: Int, _ y: Int?, after first: MVCalendarDay) -> MVCalendarDay? {
        if let y { return resolve(d, m, y).flatMap { $0 >= first ? $0 : nil } }
        for year in [first.year, first.year + 1] {
            let day = MVCalendarDay(year: year, month: m, day: d)
            if day.exists, day >= first { return day }
        }
        return nil
    }

    /// "24.12.", "24.12.2027", "24.12.27", "2027-12-24", "24 dec [2027]", "24. Dez", "dec 24 [2027]".
    func date(_ i: Int) -> (day: MVCalendarDay, count: Int)? {
        guard let w = word(i) else { return nil }
        let dotted = w.split(separator: ".", omittingEmptySubsequences: false)
        if dotted.count == 3, isDigits(dotted[0]), isDigits(dotted[1]), dotted[0].count <= 2, dotted[1].count <= 2,
            let y = dottedYear(dotted[2])
        {
            return resolve(Int(dotted[0])!, Int(dotted[1])!, y).map { ($0, 1) }
        }
        let dashed = w.split(separator: "-", omittingEmptySubsequences: false)
        if dashed.count == 3, dashed[0].count == 4, dashed[1].count == 2, dashed[2].count == 2,
            dashed.allSatisfy({ isDigits($0) })
        {
            return resolve(Int(dashed[2])!, Int(dashed[1])!, Int(dashed[0])!).map { ($0, 1) }
        }
        if let d = dayNumber(i), let m = month(i + 1) {
            let y = year(i + 2)
            return resolve(d, m, y).map { ($0, y == nil ? 2 : 3) }
        }
        if let m = month(i), let d = dayNumber(i + 1) {
            let y = year(i + 2)
            return resolve(d, m, y).map { ($0, y == nil ? 2 : 3) }
        }
        return nil
    }

    func day(_ i: Int) -> Match? {
        var best: Match?
        func offer(_ count: Int, _ first: MVCalendarDay, _ last: MVCalendarDay? = nil, todaysWeekday: Bool = false) {
            if count > best?.count ?? 0, allowed(i, count) {
                let value = DayValue(first: first, last: last ?? first, todaysWeekday: todaysWeekday)
                best = Match(first: i, count: count, value: .day(value))
            }
        }
        guard let (w, _) = bareWord(i) else { return nil }

        if Words.today.contains(w) { offer(1, today) }
        if Words.tomorrow.contains(w) { offer(1, today.adding(days: 1)) }
        if Words.dayAfterTomorrow.contains(w) { offer(1, today.adding(days: 2)) }

        // in 3 days, in 2 Wochen
        if w == "in", let n = word(i + 1).flatMap({ isDigits($0) ? Int($0) : nil }), n >= 1,
            let unit = bareWord(i + 2)?.0
        {
            if Words.dayUnits.contains(unit) { offer(3, today.adding(days: n)) }
            if Words.weekUnits.contains(unit) { offer(3, today.adding(days: 7 * n)) }
        }

        // [on|am] fri, [on|am] 24.12., fri 24.12.
        let marked = Words.dayMarkers.contains(w)
        let k = marked ? i + 1 : i
        if let weekday = weekday(k, after: marked ? w : nil) {
            if let (date, count) = date(k + 1) {
                offer(k + 1 + count - i, date)
            } else {
                offer(k + 1 - i, today.next(weekday, includingToday: false), todaysWeekday: weekday == today.weekday)
            }
        }
        if let (date, count) = date(k) { offer(k + count - i, date) }

        // next fri: that weekday in the week after the one holding today, weeks running Monday to Sunday.
        if Words.nextMarkers.contains(w), let weekday = weekday(i + 1, after: w) {
            let weekStart = today.adding(days: -(today.weekday.rawValue - 1))
            offer(2, weekStart.adding(days: 7 + weekday.rawValue - 1))
        }

        // Spans: mon to wed, von Mo bis Mi, 24-26 dec, 24.-26.12., 24 dec to 2 jan
        let s = Words.rangeStarts.contains(w) ? i + 1 : i
        if let join = word(s + 1), Words.rangeJoins.contains(join), let from = weekday(s, after: nil, inSpan: true),
            let to = weekday(s + 2, after: nil, inSpan: true)
        {
            let first = today.next(from, includingToday: false)
            offer(s + 3 - i, first, first.next(to, includingToday: true))
        }
        if let (first, count) = date(s), let join = word(s + count), Words.rangeJoins.contains(join),
            let (last, lastCount) = date(s + count + 1), last >= first
        {
            offer(s + count + 1 + lastCount - i, first, last)
        }
        let sides = word(i)!.split(omittingEmptySubsequences: false) { Words.dashes.contains($0) }
        if sides.count == 2 {
            let left = sides[0].hasSuffix(".") ? sides[0].dropLast() : sides[0]
            if isDigits(left), left.count <= 2, let d1 = Int(left) {
                let right = sides[1].split(separator: ".", omittingEmptySubsequences: false)
                if right.count == 3, isDigits(right[0]), isDigits(right[1]), right[0].count <= 2, right[1].count <= 2,
                    let y = dottedYear(right[2])
                {
                    // 24.-26.12.[2027]
                    let m = Int(right[1])!
                    if let first = resolve(d1, m, y), let last = resolveEnd(Int(right[0])!, m, y, after: first) {
                        offer(1, first, last)
                    }
                } else if isDigits(sides[1]), sides[1].count <= 2, let d2 = Int(sides[1]), let m = month(i + 1) {
                    // 24-26 dec [2027]
                    let y = year(i + 2)
                    if let first = resolve(d1, m, y), let last = resolveEnd(d2, m, y, after: first) {
                        offer(y == nil ? 2 : 3, first, last)
                    }
                }
            }
        }
        return best
    }

    // MARK: Length, repeat, calendar

    func duration(_ i: Int) -> Match? {
        guard let w = word(i) else { return nil }
        let marked = Words.durationMarkers.contains(w)
        let k = marked ? i + 1 : i
        guard let first = word(k) else { return nil }

        func amount(_ s: Substring) -> Double? {
            guard !s.isEmpty, s.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }),
                s.first!.isNumber, s.last!.isNumber, s.filter({ $0 == "." || $0 == "," }).count <= 1
            else { return nil }
            return Double(s.replacingOccurrences(of: ",", with: "."))
        }
        // A whole number from 13 to 23 with "h" is an hour, a length only directly after "for".
        func minutes(_ number: Substring, _ unit: String) -> Int? {
            guard let value = amount(number) else { return nil }
            let unit = unit.hasSuffix(".") ? String(unit.dropLast()) : unit
            let result: Double
            if Words.minuteUnits.contains(unit) {
                result = value
            } else if Words.hourUnits.contains(unit) {
                if unit == "h", !marked, isDigits(number), (13...23).contains(Int(number)!) { return nil }
                result = value * 60
            } else {
                return nil
            }
            let rounded = Int(result.rounded())
            return rounded > 0 ? rounded : nil
        }

        // "45min", "1.5h"
        if let split = first.firstIndex(where: { !($0.isASCII && ($0.isNumber || $0 == "." || $0 == ",")) }),
            let total = minutes(first[..<split], String(first[split...]))
        {
            return allowed(Match(first: i, count: k + 1 - i, value: .duration(total)))
        }
        // "45 min", "2 hours"
        if let unit = word(k + 1), let total = minutes(Substring(first), unit) {
            return allowed(Match(first: i, count: k + 2 - i, value: .duration(total)))
        }
        return nil
    }

    func repetition(_ i: Int) -> Match? {
        guard let (w, _) = bareWord(i) else { return nil }
        if let frequency = Words.repeatWords[w] {
            return allowed(Match(first: i, count: 1, value: .repeat(RepeatRule(frequency: frequency))))
        }
        if Words.everyMarkers.contains(w) {
            if let unit = bareWord(i + 1)?.0, let frequency = Words.frequency(unit: unit) {
                return allowed(Match(first: i, count: 2, value: .repeat(RepeatRule(frequency: frequency))))
            }
            if let weekday = weekday(i + 1, after: w) {
                return allowed(
                    Match(first: i, count: 2, value: .repeat(RepeatRule(frequency: .weekly, weekdays: [weekday]))))
            }
        }
        if Words.everyMarkers.contains(w) || w == "alle", let n = word(i + 1).flatMap({ isDigits($0) ? Int($0) : nil }),
            n >= 1, let unit = bareWord(i + 2)?.0, let frequency = Words.frequency(unit: unit)
        {
            return allowed(Match(first: i, count: 3, value: .repeat(RepeatRule(frequency: frequency, interval: n))))
        }
        return nil
    }

    func calendar(_ i: Int) -> Match? {
        guard let w = word(i), w.hasPrefix("/"), w.count > 1 else { return nil }
        let typed = String(w.dropFirst())
        let names = context.calendars
        guard
            let found = names.first(where: { $0.name.lowercased() == typed })
                ?? names.first(where: { $0.name.lowercased().hasPrefix(typed) })
        else { return nil }
        return allowed(Match(first: i, count: 1, value: .calendar(found.id)))
    }

    // MARK: Place

    /// Where a place begins at `i`: the first token of the place, and whether it starts with "@".
    func placeStart(_ i: Int, free: (Int) -> Bool) -> (Int, Bool)? {
        guard free(i), let w = word(i) else { return nil }
        if Words.placeMarkers.contains(w), free(i + 1), time(i) == nil,
            let first = tokens[i + 1].text.unicodeScalars.first,
            first.properties.isUppercase || ("0"..."9").contains(first)
        {
            return (i + 1, false)
        }
        if w == "@", free(i + 1) { return (i + 1, false) }
        if w.hasPrefix("@"), w.count > 1 { return (i, true) }
        return nil
    }

    // MARK: Run

    func run() -> EventLineResult {
        var found: [Match] = []
        var i = 0
        while i < tokens.count {
            // The first listed kind wins a tie.
            let candidates = [day(i), time(i), duration(i), repetition(i), calendar(i)].compactMap { $0 }
            if let longest = candidates.map(\.count).max(),
                let winner = candidates.first(where: { $0.count == longest })
            {
                found.append(winner)
                i += winner.count
            } else {
                i += 1
            }
        }

        // The later of two readings of one kind wins; a time range fixes the end, so a typed length
        // beside one stays text.
        var kept: [EventLineReading.Kind: Match] = [:]
        for match in found { kept[match.value.kind] = match }
        if case .time(_, let end)? = kept[.time]?.value, end != nil { kept[.duration] = nil }

        var used = Set<Int>()
        for match in kept.values { used.formUnion(match.tokens) }
        let free = { (index: Int) -> Bool in index >= 0 && index < tokens.count && !used.contains(index) }

        var place: Match?
        var j = 0
        while j < tokens.count {
            guard let (start, at) = placeStart(j, free: free) else {
                j += 1
                continue
            }
            var end = start + 1
            while free(end), placeStart(end, free: free) == nil { end += 1 }
            if allowed(j, end - j) {
                let from = tokens[start].start + (at ? 1 : 0)
                let text = String(decoding: units[from..<tokens[end - 1].coreEnd], as: UTF16.self)
                place = Match(first: j, count: end - j, value: .place(text))
            }
            j = end
        }
        if let place { used.formUnion(place.tokens) }

        var readings = kept.values.map { reading(for: $0) }
        if let place { readings.append(reading(for: place)) }
        readings.sort { $0.range.lowerBound < $1.range.lowerBound }

        let title = tokens.indices.filter { !used.contains($0) }.map { tokens[$0].text }.joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-–"))

        var repeatRule: RepeatRule?
        if case .repeat(let rule)? = kept[.repeat]?.value { repeatRule = rule }
        let contextDay = context.selectedDay ?? today
        var first = contextDay
        var last = contextDay
        var dayFromContext = true
        if case .day(let value)? = kept[.day]?.value {
            first = value.first
            last = value.last
            dayFromContext = false
            // "Dentist wed 15:00" typed on a Wednesday at 14:02 is this afternoon; at 16:00, or with
            // no time, the weekday's next start still ahead is a week away.
            if value.todaysWeekday, case .time(let startMinute, _)? = kept[.time]?.value, startMinute > nowMinute {
                first = today
                last = today
            }
        } else if let rule = repeatRule, rule.weekdays.count == 1 {
            first = today.next(rule.weekdays[0], includingToday: true)
            last = first
            dayFromContext = false
        }

        var durationMinutes: Int?
        if case .duration(let minutes)? = kept[.duration]?.value { durationMinutes = minutes }

        let when: EventLineResult.When
        var earlierToday = false
        if case .time(let startMinute, let endMinute)? = kept[.time]?.value {
            let start = MVWallClock(day: first, minutes: startMinute)
            let end =
                endMinute.map { MVWallClock(day: last, minutes: $0 > startMinute ? $0 : $0 + 1440) }
                ?? MVWallClock(day: last, minutes: startMinute + (durationMinutes ?? context.defaultDurationMinutes))
            when = .timed(start: start, end: end)
            earlierToday = first == today && startMinute < nowMinute
        } else {
            when = .allDay(first: first, last: last)
        }

        var placeText: String?
        if case .place(let text)? = place?.value { placeText = text }
        var calendarId: String?
        if case .calendar(let id)? = kept[.calendar]?.value { calendarId = id }

        return EventLineResult(
            title: title, when: when, durationMinutes: durationMinutes, place: placeText, calendarId: calendarId,
            repeatRule: repeatRule, dayFromContext: dayFromContext, earlierToday: earlierToday, readings: readings)
    }

    func reading(for match: Match) -> EventLineReading {
        EventLineReading(
            kind: match.value.kind, range: tokens[match.first].start..<tokens[match.first + match.count - 1].coreEnd)
    }
}
