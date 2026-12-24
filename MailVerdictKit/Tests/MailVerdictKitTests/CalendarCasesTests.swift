import Foundation
import XCTest

#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif

@testable import MailVerdictKit

/// Runs the calendar logic against `Fixtures/calendar-cases/`, the case files the Android app's
/// `:kit` tests load too, byte for byte: agreement with them is what keeps the two apps computing
/// the same thing from the same input. A change to a case is made in both repositories.
final class CalendarCasesTests: XCTestCase {

    // MARK: Loading

    /// The SHA-256 of each case file. The Android app's `CalendarCasesTest` holds the same values,
    /// so a case changed in one repository and not the other fails a test in both.
    static let caseFileDigests = [
        "block-titles": "9529217f202db6753f2ab79c5d721857b02f89db47ff96d1c47667bc61a26f4c",
        "day-list": "5af912f89f97bc8c4e4b3ee56628e4be886347ca87505df936fd6cbea44d4054",
        "grid-layout": "409961bb790f204e5184ef213cecf28061f4461c630f0ffad24c711e3224b0e6",
        "line-parser": "50ce3c6ba3721637dc56e44c31bf326e485cf94d9ed53d6ff5b0742c9a4b97bb",
        "repeat-rules": "b1c124c52235aee7462b68e31d7451e172d33abc066d697cd2abbd0812ab332e",
        "time-rules": "92cdc1f1bb6ad0a19d181825019932074bb0a9b397545e16e9771d72c9f60e28",
    ]

    func testCaseFilesAreTheSharedOnes() throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/calendar-cases")
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".json") }
        XCTAssertEqual(Set(names.map { String($0.dropLast(5)) }), Set(Self.caseFileDigests.keys))
        for (name, digest) in Self.caseFileDigests {
            let data = try Data(contentsOf: directory.appendingPathComponent("\(name).json"))
            let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(actual, digest, "\(name).json differs from the shared case file")
        }
    }

    private static func load(_ name: String) throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/calendar-cases/\(name).json")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private static func cases(_ file: [String: Any], _ key: String) throws -> [[String: Any]] {
        let list = try XCTUnwrap(file[key] as? [[String: Any]], "no '\(key)' list")
        XCTAssertFalse(list.isEmpty, "'\(key)' has no cases")
        return list
    }

    private static func instant(_ text: Any?) -> Date {
        ISO8601DateFormatter().date(from: text as! String)!
    }

    private static func day(_ text: Any?) -> MVCalendarDay {
        let parts = (text as! String).split(separator: "-").map { Int($0)! }
        return MVCalendarDay(year: parts[0], month: parts[1], day: parts[2])
    }

    private static func month(_ text: Any?) -> MVCalendarMonth {
        let parts = (text as! String).split(separator: "-").map { Int($0)! }
        return MVCalendarMonth(year: parts[0], month: parts[1])
    }

    private static func wall(_ text: Any?) -> MVWallClock {
        let pieces = (text as! String).split(separator: "T")
        let time = pieces[1].split(separator: ":").map { Int($0)! }
        return MVWallClock(day: day(String(pieces[0])), hour: time[0], minute: time[1])
    }

    private static func minutes(_ text: Any?) -> Int {
        let time = (text as! String).split(separator: ":").map { Int($0)! }
        return time[0] * 60 + time[1]
    }

    private static func zone(_ text: Any?) -> TimeZone { TimeZone(identifier: text as! String)! }

    private static func occurrences(_ events: Any?) -> [MVCalendarOccurrence] {
        (events as! [[String: Any]]).map {
            MVCalendarOccurrence(
                key: MVEventKey(objectId: $0["objectId"] as! String, recurrenceId: $0["recurrenceId"] as? String),
                start: instant($0["start"]), end: instant($0["end"]), allDay: $0["allDay"] as! Bool)
        }
    }

    private static func describe(_ entry: MVCalendarDayEntry) -> String {
        let segment: String
        switch entry.segment {
        case .timed: segment = "timed"
        case .starts: segment = "starts"
        case .ends: segment = "ends"
        case .continues(let index, let count): segment = "continues \(index)/\(count)"
        case .allDay(let index, let count): segment = "allDay \(index)/\(count)"
        }
        return "\(entry.occurrence.key) \(segment)"
    }

    // MARK: Line parser

    func testLineParserCases() throws {
        let file = try Self.load("line-parser")
        let base = try XCTUnwrap(file["context"] as? [String: Any])
        for testCase in try Self.cases(file, "cases") {
            let name = testCase["name"] as! String
            let line = testCase["line"] as! String
            let values = base.merging(testCase["context"] as? [String: Any] ?? [:]) { $1 }
            let context = EventLineContext(
                now: Self.instant(values["now"]), timeZone: Self.zone(values["zone"]),
                selectedDay: (values["selectedDay"] as? String).map { Self.day($0) },
                defaultDurationMinutes: values["defaultDurationMinutes"] as! Int,
                calendars: (values["calendars"] as! [[String: String]]).map {
                    EventLineContext.CalendarName(id: $0["id"]!, name: $0["name"]!)
                })
            let utf16 = Array(line.utf16)
            let result = EventLineParser.parse(line, context: context, takenBack: testCase["keep"] as? [String] ?? [])
            let expect = testCase["expect"] as! [String: Any]

            XCTAssertEqual(result.title, expect["title"] as? String, name)
            switch result.when {
            case .allDay(let first, let last):
                XCTAssertEqual(expect["allDay"] as? Bool, true, name)
                XCTAssertEqual("\(first)", expect["start"] as? String, name)
                XCTAssertEqual("\(last)", expect["end"] as? String, name)
            case .timed(let start, let end):
                XCTAssertEqual(expect["allDay"] as? Bool, false, name)
                XCTAssertEqual("\(start)", expect["start"] as? String, name)
                XCTAssertEqual("\(end)", expect["end"] as? String, name)
            }
            XCTAssertEqual(result.place, expect["place"] as? String, name)
            XCTAssertEqual(result.calendarId, expect["calendar"] as? String, name)
            XCTAssertEqual(result.durationMinutes, expect["duration"] as? Int, name)
            XCTAssertEqual(
                result.repeatRule?.rrule(
                    allDay: { if case .allDay = result.when { true } else { false } }(), timeZone: context.timeZone),
                expect["rrule"] as? String, name)
            XCTAssertEqual(result.dayFromContext, expect["dayFromContext"] as? Bool ?? false, name)
            XCTAssertEqual(result.earlierToday, expect["earlierToday"] as? Bool ?? false, name)
            let readings = result.readings.map {
                "\($0.kind.rawValue): " + String(decoding: utf16[$0.range], as: UTF16.self)
            }
            let expected = (expect["readings"] as! [[String: String]]).map { "\($0["kind"]!): \($0["text"]!)" }
            XCTAssertEqual(readings, expected, name)
        }
    }

    // MARK: Repeat rules

    private static func rule(_ json: [String: Any]) -> RepeatRule {
        let monthly: RepeatRule.Monthly? = (json["monthly"] as? [String: Any]).map {
            if let day = $0["day"] as? Int { return .day(day) }
            return .weekday(nth: $0["nth"] as! Int, MVWeekday(code: $0["weekday"] as! String)!)
        }
        var end = RepeatRule.End.never
        if let endJSON = json["end"] as? [String: Any] {
            if let until = endJSON["until"] { end = .until(day(until)) }
            if let count = endJSON["count"] as? Int { end = .count(count) }
        }
        return RepeatRule(
            frequency: RepeatRule.Frequency(rawValue: json["freq"] as! String)!, interval: json["interval"] as! Int,
            weekdays: (json["weekdays"] as! [String]).map { MVWeekday(code: $0)! }, monthly: monthly, end: end)
    }

    func testRepeatRuleCases() throws {
        let file = try Self.load("repeat-rules")
        for testCase in try Self.cases(file, "rules") {
            let name = testCase["name"] as! String
            let zone = Self.zone(testCase["zone"])
            let rrule = testCase["rrule"] as! String
            let parsed = RepeatRule.parse(rrule, timeZone: zone)
            if let json = testCase["rule"] as? [String: Any] {
                let rule = Self.rule(json)
                XCTAssertEqual(parsed, rule, name)
                XCTAssertEqual(
                    rule.rrule(allDay: testCase["allDay"] as! Bool, timeZone: zone),
                    testCase["rebuilt"] as? String ?? rrule, name)
            } else {
                XCTAssertNil(parsed, name)
            }
            XCTAssertEqual(
                RecurrenceSentence.describe(rrule: rrule, start: Self.instant(testCase["start"]), timeZone: zone),
                testCase["sentence"] as? String, name)
        }
        for testCase in try Self.cases(file, "presets") {
            let presets = RepeatRule.presets(for: Self.day(testCase["day"]))
            let expected = (testCase["expect"] as! [[String: String]]).map {
                RepeatRule.Preset(label: $0["label"]!, rrule: $0["rrule"]!)
            }
            XCTAssertEqual(presets, expected, testCase["name"] as! String)
        }
    }

    // MARK: Days

    func testBucketCases() throws {
        for testCase in try Self.cases(try Self.load("day-list"), "bucket") {
            let days = MVCalendarDays.bucket(
                Self.occurrences(testCase["events"]), timeZone: Self.zone(testCase["zone"]))
            let actual = Dictionary(uniqueKeysWithValues: days.map { ("\($0.key)", $0.value.map(Self.describe)) })
            XCTAssertEqual(actual, testCase["expect"] as? [String: [String]], testCase["name"] as! String)
        }
    }

    func testListCases() throws {
        for testCase in try Self.cases(try Self.load("day-list"), "list") {
            let zone = Self.zone(testCase["zone"])
            let today = MVWallClock(Self.instant(testCase["now"]), in: zone).day
            let items = MVCalendarDays.listItems(
                days: MVCalendarDays.bucket(Self.occurrences(testCase["events"]), timeZone: zone),
                loadedMonths: Set((testCase["loadedMonths"] as! [String]).map { Self.month($0) }),
                from: Self.month(testCase["firstMonth"]), through: Self.month(testCase["lastMonth"]), today: today,
                selectedDay: (testCase["selectedDay"] as? String).map { Self.day($0) })
            let actual = items.map { item -> String in
                switch item {
                case .month(let month): return "month \(month)"
                case .notLoaded(let month): return "notLoaded \(month)"
                case .entry(let entry): return "entry " + Self.describe(entry)
                case .day(let day, let offset, let isEmpty):
                    return "day \(day) \(offset >= 0 ? "+" : "")\(offset)" + (isEmpty ? " empty" : "")
                }
            }
            XCTAssertEqual(actual, testCase["expect"] as? [String], testCase["name"] as! String)
        }
    }

    func testTodayCases() throws {
        let file = try Self.load("day-list")
        for testCase in try Self.cases(file, "today") {
            let name = testCase["name"] as! String
            let zone = Self.zone(testCase["zone"])
            let now = Self.instant(testCase["now"])
            let entries =
                MVCalendarDays.bucket(Self.occurrences(testCase["events"]), timeZone: zone)[
                    MVWallClock(now, in: zone).day] ?? []
            let marks = MVCalendarDays.todayMarks(entries, now: now)
            let expect = testCase["expect"] as! [String: Any]
            XCTAssertEqual(entries.map { "\($0.occurrence.key)" }, expect["order"] as? [String], name)
            var marked: [String: String] = [:]
            var pills: [String: String] = [:]
            for (key, mark) in marks.marks {
                switch mark {
                case .finished: marked["\(key)"] = "finished"
                case .running(let left): marked["\(key)"] = "running \(left)"
                case .next(let until): marked["\(key)"] = "next \(until)"
                }
                pills["\(key)"] = MVCalendarRelativeText.pill(mark)
            }
            XCTAssertEqual(marked, expect["marks"] as? [String: String], name)
            XCTAssertEqual(marks.nowLineIndex, expect["nowLine"] as? Int, name)
            XCTAssertEqual(pills, expect["pills"] as? [String: String], name)
        }
        for testCase in try Self.cases(file, "dayHeaders") {
            XCTAssertEqual(
                MVCalendarRelativeText.dayHeader(fromToday: testCase["offset"] as! Int), testCase["text"] as? String)
        }
        for testCase in try Self.cases(file, "durations") {
            XCTAssertEqual(
                MVCalendarRelativeText.duration(minutes: testCase["minutes"] as! Int), testCase["text"] as? String)
        }
    }

    // MARK: Grid

    func testBlockTitleCases() throws {
        for testCase in try Self.cases(try Self.load("block-titles"), "cases") {
            let title = testCase["title"] as! String
            let lines = testCase["lines"] as! Int
            let letters = testCase["letters"] as! Int
            let set = MVCalendarBlockTitle.setting(
                title, lettersPerLine: letters, maxLines: lines, ellipsis: testCase["ellipsis"] as! Bool)
            let name = "\(title) / \(letters) letters / \(lines) lines"
            XCTAssertEqual(set.lines, testCase["expect"] as! [String], name)
            XCTAssertEqual(set.isWhole, testCase["whole"] as! Bool, name)
        }
    }

    func testColumnCases() throws {
        for testCase in try Self.cases(try Self.load("grid-layout"), "columns") {
            let items = (testCase["items"] as! [[String: String]]).map {
                MVCalendarGridLayout.TimedItem(
                    key: MVEventKey(objectId: $0["key"]!, recurrenceId: nil), startMinute: Self.minutes($0["start"]),
                    endMinute: Self.minutes($0["end"]))
            }
            let placements = MVCalendarGridLayout.columns(items, minimumMinutes: testCase["minimumMinutes"] as! Int)
            let actual = items.map { item -> String in
                let p = placements[item.key]!
                return "\(item.key) \(p.column)/\(p.columns)" + (p.expandable ? " expand" : "")
            }
            XCTAssertEqual(Set(actual), Set(testCase["expect"] as! [String]), testCase["name"] as! String)
            XCTAssertEqual(actual.count, (testCase["expect"] as! [String]).count, testCase["name"] as! String)
        }
    }

    func testLaneCases() throws {
        for testCase in try Self.cases(try Self.load("grid-layout"), "lanes") {
            let name = testCase["name"] as! String
            let items = (testCase["items"] as! [[String: Any]]).map {
                MVCalendarGridLayout.SpanItem(
                    key: MVEventKey(objectId: $0["key"] as! String, recurrenceId: nil), firstDay: Self.day($0["first"]),
                    lastDay: Self.day($0["last"]), allDay: $0["allDay"] as! Bool,
                    startMinute: ($0["start"] as? String).map { Self.minutes($0) } ?? 0)
            }
            let lanes = MVCalendarGridLayout.lanes(
                items, from: Self.day(testCase["firstDay"]), through: Self.day(testCase["lastDay"]),
                maxRows: testCase["maxRows"] as! Int)
            let expect = testCase["expect"] as! [String: Any]
            var actual: [String: String] = [:]
            for item in items {
                actual[item.key.objectId] =
                    lanes.hidden.contains(item.key) ? "hidden" : lanes.lanes[item.key].map { "\($0)" }
            }
            let expectedLanes = (expect["lanes"] as! [String: Any]).mapValues { "\($0)" }
            XCTAssertEqual(actual, expectedLanes, name)
            XCTAssertEqual(
                Dictionary(uniqueKeysWithValues: lanes.hiddenPerDay.map { ("\($0.key)", $0.value) }),
                expect["hidden"] as? [String: Int], name)
        }
    }

    // MARK: Time rules

    func testTimeRuleCases() throws {
        let file = try Self.load("time-rules")
        for testCase in try Self.cases(file, "wallToInstant") {
            XCTAssertEqual(
                CalendarTimeRules.utcText(Self.wall(testCase["wall"]).instant(in: Self.zone(testCase["zone"]))),
                testCase["instant"] as? String, testCase["name"] as! String)
        }
        for testCase in try Self.cases(file, "instantToWall") {
            XCTAssertEqual(
                "\(MVWallClock(Self.instant(testCase["instant"]), in: Self.zone(testCase["zone"])))",
                testCase["wall"] as? String, testCase["name"] as! String)
        }
        for (key, isCreate) in [("create", true), ("edit", false)] {
            for testCase in try Self.cases(file, key) {
                let name = testCase["name"] as! String
                let times: CalendarTimeRules.WireTimes
                if let first = testCase["first"] {
                    times = CalendarTimeRules.allDay(first: Self.day(first), last: Self.day(testCase["last"]))
                } else {
                    let (start, end, zone) = (
                        Self.wall(testCase["start"]), Self.wall(testCase["end"]), Self.zone(testCase["zone"])
                    )
                    times =
                        isCreate
                        ? CalendarTimeRules.createTimed(start: start, end: end, timeZone: zone)
                        : CalendarTimeRules.editTimed(start: start, end: end, timeZone: zone)
                }
                let expect = testCase["expect"] as! [String: Any]
                XCTAssertEqual(times.dtstart, expect["dtstart"] as? String, name)
                XCTAssertEqual(times.dtend, expect["dtend"] as? String, name)
                XCTAssertEqual(times.tz, expect["tz"] as? String, name)
            }
        }
        for testCase in try Self.cases(file, "allDayDays") {
            let days = CalendarTimeRules.allDayDays(
                dtstart: Self.instant(testCase["dtstart"]), dtend: Self.instant(testCase["dtend"]))
            XCTAssertEqual("\(days.first)", testCase["first"] as? String, testCase["name"] as! String)
            XCTAssertEqual("\(days.last)", testCase["last"] as? String, testCase["name"] as! String)
        }
    }
}
