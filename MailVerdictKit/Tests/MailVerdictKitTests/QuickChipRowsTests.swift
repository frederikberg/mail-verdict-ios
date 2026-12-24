import XCTest

@testable import MailVerdictKit

final class QuickChipRowsTests: XCTestCase {
    /// The chips of a sheet on a 370 pt row at the default size: day, time, length, calendar,
    /// reminder, repeat, guests, then More and Hide kept together at the end.
    private let defaultWidths = [128.0, 116, 64, 104, 140, 92, 92, 88, 44]

    func testEveryChipStandsWholeOnAsManyRowsAsItNeeds() {
        let rows = MVQuickChipRows.rows(widths: defaultWidths, keptTogether: 2, available: 370, spacing: 8)
        XCTAssertEqual(rows, [[0, 1, 2], [3, 4, 5], [6, 7, 8]])
        for row in rows {
            let used = row.map { defaultWidths[$0] }.reduce(0, +) + 8 * Double(row.count - 1)
            XCTAssertLessThanOrEqual(used, 370, "no chip runs past the row's end: \(row)")
        }
        XCTAssertEqual(rows.flatMap { $0 }, Array(defaultWidths.indices), "every chip once, in order")
    }

    func testMoreAndHideStayTogetherAtTheEndOfTheLastRow() {
        // Guests would fit beside Repeat; More with Hide would not, so they start the next row
        // together rather than splitting.
        let rows = MVQuickChipRows.rows(
            widths: [150, 150, 120, 120], keptTogether: 2, available: 370, spacing: 8)
        XCTAssertEqual(rows, [[0, 1], [2, 3]])
        let tight = MVQuickChipRows.rows(widths: [150, 150, 40, 120, 44], keptTogether: 2, available: 370, spacing: 8)
        XCTAssertEqual(tight, [[0, 1, 2], [3, 4]], "More is never parted from Hide")
        XCTAssertEqual(tight.last?.suffix(2), [3, 4])
    }

    func testAtLargeTextAChipWiderThanTheRowStandsAlone() {
        let rows = MVQuickChipRows.rows(widths: [420, 200, 120, 44], keptTogether: 2, available: 370, spacing: 8)
        XCTAssertEqual(rows, [[0], [1], [2, 3]])
        XCTAssertEqual(MVQuickChipRows.rows(widths: [], keptTogether: 2, available: 370, spacing: 8), [])
        XCTAssertEqual(
            MVQuickChipRows.rows(widths: [100, 88], keptTogether: 1, available: 370, spacing: 8), [[0, 1]],
            "without Hide, More alone is kept at the end")
    }
}
