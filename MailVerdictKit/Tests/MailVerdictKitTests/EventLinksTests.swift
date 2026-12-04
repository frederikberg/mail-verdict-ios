import XCTest

@testable import MailVerdictKit

final class EventLinksTests: XCTestCase {
    func testALinkKeepsNoneOfTheSentenceAroundIt() {
        XCTAssertEqual(
            EventLinks.split("Google Meet (see https://meet.google.com/wrn-gyxs-jai)."),
            [
                .text("Google Meet (see "), .url("https://meet.google.com/wrn-gyxs-jai"), .text(")."),
            ])
    }

    func testTextWithoutLinksIsOneRunAndEmptyTextIsNone() {
        XCTAssertEqual(EventLinks.split("Room 3"), [.text("Room 3")])
        XCTAssertEqual(EventLinks.split(""), [])
    }

    func testTwoLinksKeepTheirOrderAndTheTextBetween() {
        XCTAssertEqual(
            EventLinks.split("a http://x.example/1, b https://y.example/2"),
            [.text("a "), .url("http://x.example/1"), .text(", b "), .url("https://y.example/2")])
    }

    func testMeetingLinkIsFoundByItsHostNotByALookalike() {
        let found = EventLinks.meetingLink(in: ["https://meet.google.com.evil.example/x", "Join: https://zoom.us/j/1"])
        XCTAssertEqual(found, EventLinks.MeetingLink(url: "https://zoom.us/j/1", label: "Join Zoom meeting"))
        XCTAssertNil(EventLinks.meetingLink(in: ["Room 3, https://example.com/map", nil]))
    }

    func testSubdomainsAndEveryKnownServiceCount() {
        let cases: [(String, String)] = [
            ("https://acme.zoom.us/j/9", "Join Zoom meeting"),
            ("https://meet.google.com/abc", "Join Google Meet"),
            ("https://teams.microsoft.com/l/meetup-join/x", "Join Teams meeting"),
            ("https://teams.live.com/meet/1", "Join Teams meeting"),
            ("https://acme.webex.com/meet/a", "Join Webex meeting"),
            ("https://meet.jit.si/Room", "Join Jitsi meeting"),
            ("https://acme.whereby.com/room", "Join Whereby meeting"),
        ]
        for (url, label) in cases {
            XCTAssertEqual(EventLinks.meetingLink(in: [url])?.label, label, url)
        }
    }

    func testTheFirstTextWithAMeetingWinsAndLaterTextsAreFallbacks() {
        let found = EventLinks.meetingLink(in: [nil, "no link", "https://meet.jit.si/A and https://zoom.us/j/1"])
        XCTAssertEqual(found?.url, "https://meet.jit.si/A")
    }
}

final class RecurrenceSentenceTests: XCTestCase {
    private let berlin = TimeZone(identifier: "Europe/Berlin")!

    /// Thursday 2026-10-29 10:00 in Berlin.
    private var thursday: Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = berlin
        return calendar.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 10))!
    }

    private func say(_ rule: String?) -> String? {
        RecurrenceSentence.describe(rrule: rule, start: thursday, timeZone: berlin)
    }

    func testNoRuleMeansNoSentence() {
        XCTAssertNil(say(nil))
        XCTAssertNil(say(""))
    }

    func testTheRulesTheWebFormOffersReadAsSentences() {
        XCTAssertEqual(say("FREQ=DAILY;INTERVAL=3;COUNT=10"), "Every 3 days, 10 times")
        XCTAssertEqual(say("FREQ=WEEKLY;INTERVAL=2;BYDAY=TH,MO"), "Every 2 weeks on Monday and Thursday")
        XCTAssertEqual(say("FREQ=MONTHLY;BYDAY=-1FR"), "Every month on the last Friday")
        XCTAssertEqual(say("FREQ=MONTHLY;BYMONTHDAY=31"), "Every month on the 31st")
        XCTAssertEqual(say("FREQ=YEARLY;UNTIL=20300101"), "Every year on 29 Oct, until 1 Jan 2030")
    }

    func testMissingPartsReadAgainstTheStartDay() {
        XCTAssertEqual(say("FREQ=WEEKLY"), "Every week on Thursday")
        XCTAssertEqual(say("FREQ=MONTHLY"), "Every month on the 29th")
        XCTAssertEqual(say("RRULE:FREQ=WEEKLY;COUNT=1"), "Every week on Thursday, 1 time")
    }

    func testWeekdaysAndOrdinals() {
        XCTAssertEqual(say("FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"), "Every weekday")
        XCTAssertEqual(
            say("FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,TU,WE,TH,FR"),
            "Every 2 weeks on Monday, Tuesday, Wednesday, Thursday and Friday")
        XCTAssertEqual(say("FREQ=MONTHLY;BYMONTHDAY=11"), "Every month on the 11th")
        XCTAssertEqual(say("FREQ=MONTHLY;BYMONTHDAY=22"), "Every month on the 22nd")
        XCTAssertEqual(say("FREQ=MONTHLY;BYMONTHDAY=-1"), "Every month on the last day")
        XCTAssertEqual(say("FREQ=MONTHLY;BYDAY=2TU"), "Every month on the second Tuesday")
    }

    func testARuleTheSentenceCannotStateSaysSo() {
        XCTAssertEqual(
            say("FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1"), "Every month on the 29th (with further conditions)")
        XCTAssertEqual(say("FREQ=WEEKLY;BYDAY=TH;BYMONTH=3"), "Every week on Thursday (with further conditions)")
    }

    func testAnIgnoredWeekStartDoesNotCountAsAFurtherCondition() {
        XCTAssertEqual(say("FREQ=WEEKLY;BYDAY=TH;WKST=MO"), "Every week on Thursday")
    }

    func testAUtcUntilNamesTheDayItFallsOnWhereTheReaderIs() {
        // 23:59:59 in Berlin on 30 Mar (summer time) is 21:59:59 UTC the same day; a Tokyo reader
        // is already on the 31st.
        XCTAssertEqual(say("FREQ=WEEKLY;BYDAY=TU;UNTIL=20270330T215959Z"), "Every week on Tuesday, until 30 Mar 2027")
        XCTAssertEqual(
            RecurrenceSentence.describe(
                rrule: "FREQ=WEEKLY;BYDAY=TU;UNTIL=20270330T215959Z", start: thursday,
                timeZone: TimeZone(identifier: "Asia/Tokyo")!),
            "Every week on Tuesday, until 31 Mar 2027")
    }

    func testARuleOfAnUnofferedFrequencyIsQuotedNotHidden() {
        XCTAssertEqual(say("FREQ=HOURLY"), "Repeats (FREQ=HOURLY)")
    }
}
