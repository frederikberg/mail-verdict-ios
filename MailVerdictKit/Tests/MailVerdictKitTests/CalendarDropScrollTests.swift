import XCTest

@testable import MailVerdictKit

/// Where the hours stand after a move, in the cases a phone meets: room enough, a drop low in a
/// tall window, and a short window (a phone on its side) where the event and the room at the
/// bottom do not fit together. The same cases the Android kit runs.
final class CalendarDropScrollTests: XCTestCase {
    /// Hours of 48 points; the window shows 600, the bottom 150 are kept clear, the hours scroll up
    /// to 600.
    private func after(
        offset: Double, top: Double, bottom: Double, height: Double = 600, keepClear: Double = 150
    ) -> Double {
        MVCalendarDropScroll.offsetAfter(
            offset: offset, top: top, bottom: bottom, height: height, keepClear: keepClear, most: 600)
    }

    func testAnEventAlreadyClearMovesNothing() {
        XCTAssertEqual(after(offset: 100, top: 300, bottom: 348), 100)
    }

    func testAnEventLowInTheHoursComesUpJustSoFarThatItsEndIsClear() {
        XCTAssertEqual(after(offset: 0, top: 500, bottom: 548), 98)
    }

    func testInAShortWindowTheEventsStartStaysInSight() {
        // 200 show and 150 are kept clear: its end clear would put its start 50 above the top.
        XCTAssertEqual(after(offset: 400, top: 500, bottom: 600, height: 200), 500)
    }

    func testTheHoursNeverGoBackNorPastTheirEnd() {
        XCTAssertEqual(after(offset: 400, top: 380, bottom: 900), 400, "start above the top already")
        XCTAssertEqual(after(offset: 500, top: 1100, bottom: 1148), 600)
    }
}
