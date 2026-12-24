import XCTest

@testable import MailVerdictKit

/// What the calendar draws above its content on a phone on its side, and what stays as it is
/// upright.
final class CalendarShortWindowTests: XCTestCase {
    private let today = MVCalendarDay(year: 2026, month: 12, day: 24)

    func testAPhoneOnItsSideAndAnyLowWindowAreShortAndAnUprightPhoneIsNot() {
        XCTAssertTrue(MVShortWindow.isShort(height: 402, verticalSizeClassIsCompact: true), "17 Pro on its side")
        XCTAssertTrue(MVShortWindow.isShort(height: 375, verticalSizeClassIsCompact: true), "the smallest phone")
        XCTAssertTrue(MVShortWindow.isShort(height: 440, verticalSizeClassIsCompact: false), "a low window")
        XCTAssertFalse(MVShortWindow.isShort(height: 874, verticalSizeClassIsCompact: false), "upright")
        XCTAssertFalse(MVShortWindow.isShort(height: 667, verticalSizeClassIsCompact: false), "upright, smallest")
        XCTAssertFalse(
            MVShortWindow.isShort(height: 0, verticalSizeClassIsCompact: false), "a size not known yet decides nothing")
    }

    func testOnItsSideNothingStandsAboveTheContentButTheBarsRow() {
        for view in MVCalendarView.allCases {
            let chrome = MVCalendarChrome(view: view, isShort: true)
            XCTAssertFalse(chrome.showsStrip(monthOpen: false), "\(view): no week strip")
            XCTAssertFalse(chrome.showsStrip(monthOpen: true), "\(view): no month strip")
            XCTAssertFalse(chrome.titleOpensStrip, "\(view)")
            XCTAssertFalse(chrome.showsInvitationsLine, "\(view): the count is on the tab and in the menu")
            XCTAssertTrue(chrome.titleInBar, "\(view)")
            XCTAssertTrue(chrome.compactDayHeaders, "\(view)")
        }
    }

    func testUprightEveryViewKeepsWhatItHad() {
        func strip(_ view: MVCalendarView, open: Bool) -> Bool {
            MVCalendarChrome(view: view, isShort: false).showsStrip(monthOpen: open)
        }
        XCTAssertTrue(strip(.list, open: false))
        XCTAssertTrue(strip(.day, open: false))
        XCTAssertFalse(strip(.week, open: false))
        XCTAssertTrue(strip(.week, open: true))
        XCTAssertTrue(strip(.threeDays, open: true))
        XCTAssertFalse(strip(.month, open: true))
        for view in MVCalendarView.allCases {
            let chrome = MVCalendarChrome(view: view, isShort: false)
            XCTAssertTrue(chrome.showsInvitationsLine)
            XCTAssertFalse(chrome.titleInBar)
            XCTAssertFalse(chrome.compactDayHeaders)
            XCTAssertEqual(chrome.titleOpensStrip, view != .month)
        }
    }

    func testDayOnItsSideNamesItsDayAndTheOtherViewsTheirMonth() {
        let december = MVCalendarMonth(year: 2026, month: 12)
        func title(_ view: MVCalendarView, _ day: MVCalendarDay, _ month: MVCalendarMonth = december) -> String {
            MVCalendarChrome(view: view, isShort: true).barTitle(month: month, selectedDay: day, today: today)
        }
        XCTAssertEqual(title(.day, today), "Thu 24 Dec")
        XCTAssertEqual(title(.day, MVCalendarDay(year: 2027, month: 1, day: 1)), "Fri 1 Jan 2027")
        XCTAssertEqual(title(.week, today), "December")
        XCTAssertEqual(title(.threeDays, today), "December")
        XCTAssertEqual(title(.list, today, MVCalendarMonth(year: 2027, month: 1)), "January 2027")
    }

    func testOnItsSideMonthShowsAsManyLanesAsLetThreeWeeksStandInSight() {
        // A row as the month view draws it: 54 points of day number and room, 19 a lane.
        let short = MVCalendarChrome(view: .month, isShort: true)
        XCTAssertEqual(short.monthLanes(visible: 300, fixed: 54, lane: 19), 2, "smallest phone on its side")
        XCTAssertEqual(short.monthLanes(visible: 340, fixed: 54, lane: 19), 3)
        XCTAssertEqual(short.monthLanes(visible: 120, fixed: 54, lane: 19), 1, "never no lane at all")
        XCTAssertEqual(short.monthLanes(visible: 900, fixed: 54, lane: 19), 4, "never more than a row holds")
        let upright = MVCalendarChrome(view: .month, isShort: false)
        XCTAssertEqual(upright.monthLanes(visible: 300, fixed: 54, lane: 19), 4, "upright rows are as they were")
    }

    func testTheMenuCarriesTheInvitationsCount() {
        XCTAssertEqual(MVCalendarChrome.invitationsMenuTitle(count: 4), "Invitations · 4")
        XCTAssertEqual(MVCalendarChrome.invitationsMenuTitle(count: 0), "Invitations")
        XCTAssertEqual(MVCalendarChrome.invitationsMenuTitle(count: nil), "Invitations")
    }
}
