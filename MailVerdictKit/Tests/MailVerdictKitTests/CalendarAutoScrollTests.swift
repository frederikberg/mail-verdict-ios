import XCTest

@testable import MailVerdictKit

/// A lifted event near the bottom or top of the hours: they scroll only under a finger that rests
/// in the edge zone, never under one passing through it or aiming a drop there. Points of a 600
/// point grid, frames 16 ms apart; the same cases the Android kit binds its rule with.
final class CalendarAutoScrollTests: XCTestCase {
    private func scroll() -> MVCalendarAutoScroll {
        MVCalendarAutoScroll(zone: 32, most: 6, slop: 8, dwell: 0.3)
    }

    private let height = 600.0

    private func frames(_ auto: inout MVCalendarAutoScroll, _ count: Int, _ path: (Int) -> Double) -> [Double] {
        (0..<count).map { auto.step(y: path($0), height: height, now: Double($0) * 0.016) }
    }

    func testAFingerAimingThroughTheZoneMovesNothing() {
        var auto = scroll()
        // Across the whole zone in half a second, a point a frame: never still for long enough.
        let steps = frames(&auto, 31) { 568 + Double($0) }
        XCTAssertTrue(steps.allSatisfy { $0 == 0 }, "\(steps)")
    }

    func testAShortRestBeforeTheDropMovesNothing() {
        var auto = scroll()
        // An aimed drop: moved into the zone, then held still for 0.15 s.
        let steps = frames(&auto, 10) { $0 < 3 ? 560 + Double($0) * 12 : 590 }
        XCTAssertTrue(steps.allSatisfy { $0 == 0 })
    }

    func testAFingerRestingInTheZoneScrollsAfterTheDwellAndDeeperIsFaster() {
        var auto = scroll()
        // Resting at 590 with a tremble within the slop.
        let steps = frames(&auto, 30) { 590 + ($0 % 2 == 0 ? 3 : -3) }
        let first = steps.firstIndex { $0 != 0 }
        XCTAssertEqual(first, 19, "the first frame 300 ms after the rest began")
        XCTAssertTrue(steps.dropFirst(first ?? 0).allSatisfy { $0 > 0 })
        var edge = scroll()
        var inner = scroll()
        var top = scroll()
        let atEdge = frames(&edge, 20) { _ in 599 }.last ?? 0
        let atInner = frames(&inner, 20) { _ in 569 }.last ?? 0
        XCTAssertGreaterThan(atEdge, atInner, "deeper is faster")
        XCTAssertLessThanOrEqual(atEdge, 6, "never faster than the most")
        XCTAssertLessThan(frames(&top, 20) { _ in 2 }.last ?? 0, 0, "the top scrolls up")
    }

    func testMovingBeyondTheSlopStartsTheRestAgain() {
        var auto = scroll()
        // The move at frame 15 (240 ms in) begins a new rest, which ends 300 ms later, at frame 34.
        let steps = frames(&auto, 30) { $0 < 15 ? 575 : 595 }
        XCTAssertTrue(steps.allSatisfy { $0 == 0 })
    }

    func testOnceScrollingTheHoursGoOnWhileTheFingerStaysInTheZoneAndStopOutsideIt() {
        var auto = scroll()
        _ = frames(&auto, 20) { _ in 590 }
        XCTAssertGreaterThan(auto.step(y: 575, height: height, now: 20 * 0.016), 0, "moving within the zone goes on")
        XCTAssertEqual(auto.step(y: 300, height: height, now: 21 * 0.016), 0, "outside the zone nothing")
        XCTAssertEqual(auto.step(y: 590, height: height, now: 22 * 0.016), 0, "back in the zone, a new rest first")
    }
}
