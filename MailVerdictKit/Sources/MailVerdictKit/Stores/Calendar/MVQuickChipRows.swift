import Foundation

/// How the quick sheet's chips stand under its line: every chip whole, in their order, on as many
/// rows as the width and the text size need, never cut by the row's end or by the chip after it.
/// The last `keptTogether` (More and the keyboard's Hide) stay side by side at the end of the last
/// row, so the way to the full form is always where the chips end.
///
/// The rows give way to the preview: what the line was read as is what a person checks before
/// saving, so it stands whole above the chips. Where rows would not leave it that room (an
/// accessibility text size, a phone on its side, or a sheet measured too short for the preview
/// above the rows), the value chips scroll in one row instead.
public enum MVQuickChipRows {
    /// Whether the chips stand in rows (`rows(...)`) rather than in one scrolling row.
    public static func wraps(shortWindow: Bool, accessibilityText: Bool, crowdsPreview: Bool) -> Bool {
        !shortWindow && !accessibilityText && !crowdsPreview
    }

    /// The rows leave the preview less than its height: its bottom edge lies below the chips' top,
    /// both measured on the screen. Nothing measured yet is no crowding.
    public static func crowdsPreview(previewBottom: Double, chipsTop: Double) -> Bool {
        chipsTop > 0 && previewBottom > chipsTop + 1
    }

    /// The rows, as indices into `widths`. A chip wider than the whole row stands alone on its own.
    public static func rows(widths: [Double], keptTogether: Int, available: Double, spacing: Double) -> [[Int]] {
        let tailStart = max(widths.count - max(keptTogether, 0), 0)
        var units: [[Int]] = (0..<tailStart).map { [$0] }
        if tailStart < widths.count { units.append(Array(tailStart..<widths.count)) }
        func width(_ unit: [Int]) -> Double {
            unit.map { widths[$0] }.reduce(0, +) + spacing * Double(max(unit.count - 1, 0))
        }
        var rows: [[Int]] = []
        var row: [Int] = []
        var used = 0.0
        for unit in units {
            let wanted = width(unit)
            if !row.isEmpty, used + spacing + wanted > available {
                rows.append(row)
                row = []
                used = 0
            }
            used += (row.isEmpty ? 0 : spacing) + wanted
            row += unit
        }
        if !row.isEmpty { rows.append(row) }
        return rows
    }
}
