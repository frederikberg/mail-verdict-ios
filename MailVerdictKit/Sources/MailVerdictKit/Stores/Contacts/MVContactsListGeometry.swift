import Foundation

/// Where the reader is in the contacts list: the row at the top of the viewport and how far the
/// viewport has scrolled past that row's top. Restored by the row's identity, never by pixels, so a
/// contact added above, a live change or a different text size moves nobody.
public struct MVContactsAnchor: Equatable, Sendable {
    public let item: MVContactsItem
    /// The section the row was in, for when the row itself is gone.
    public let sectionId: String
    public let delta: Double
}

/// The contacts list's layout as arithmetic: every section header has one height and every row
/// another, both measured once per text size, so every position is known before anything is drawn
/// and no height is ever estimated.
public struct MVContactsListGeometry: Equatable, Sendable {
    public var headerHeight: Double
    public var rowHeight: Double
    /// Space above the first section (a table header view).
    public var leadingHeight: Double
    public var topInset: Double
    public var bottomInset: Double
    public var viewportHeight: Double

    public init(
        headerHeight: Double, rowHeight: Double, leadingHeight: Double = 0, topInset: Double = 0,
        bottomInset: Double = 0, viewportHeight: Double
    ) {
        self.headerHeight = headerHeight
        self.rowHeight = rowHeight
        self.leadingHeight = leadingHeight
        self.topInset = topInset
        self.bottomInset = bottomInset
        self.viewportHeight = viewportHeight
    }

    /// The content y of a section's header.
    public func headerY(section: Int, in sections: [MVContactsSection]) -> Double {
        leadingHeight + sections.prefix(section).reduce(0) { $0 + headerHeight + Double($1.items.count) * rowHeight }
    }

    /// The content y of a row's top.
    public func rowY(section: Int, row: Int, in sections: [MVContactsSection]) -> Double {
        headerY(section: section, in: sections) + headerHeight + Double(row) * rowHeight
    }

    public func contentHeight(_ sections: [MVContactsSection]) -> Double {
        headerY(section: sections.count, in: sections)
    }

    public func minOffsetY() -> Double { -topInset }

    public func maxOffsetY(_ sections: [MVContactsSection]) -> Double {
        max(minOffsetY(), contentHeight(sections) + bottomInset - viewportHeight)
    }

    public func clamped(_ offsetY: Double, _ sections: [MVContactsSection]) -> Double {
        min(max(offsetY, minOffsetY()), maxOffsetY(sections))
    }

    /// The row under the top edge of the viewport (a header there counts as its section's first
    /// row), and the distance scrolled past it.
    public func anchor(offsetY: Double, in sections: [MVContactsSection]) -> MVContactsAnchor? {
        let top = offsetY + topInset
        var y = leadingHeight
        for section in sections {
            let sectionEnd = y + headerHeight + Double(section.items.count) * rowHeight
            if top < sectionEnd, let first = section.items.first {
                let intoRows = top - (y + headerHeight)
                let row = intoRows <= 0 ? 0 : min(Int(intoRows / rowHeight), section.items.count - 1)
                let rowTop = y + headerHeight + Double(row) * rowHeight
                return MVContactsAnchor(
                    item: row == 0 && intoRows <= 0 ? first : section.items[row], sectionId: section.id,
                    delta: top - rowTop)
            }
            y = sectionEnd
        }
        guard let last = sections.last, let item = last.items.last else { return nil }
        return MVContactsAnchor(
            item: item, sectionId: last.id,
            delta: top - rowY(section: sections.count - 1, row: last.items.count - 1, in: sections))
    }

    /// The offset that puts the anchor's row back where it was. A row no longer in the list falls
    /// back to the top of its section; `nil` when that section is gone too.
    public func offsetY(restoring anchor: MVContactsAnchor, in sections: [MVContactsSection]) -> Double? {
        for (sectionIndex, section) in sections.enumerated() {
            if let row = section.items.firstIndex(of: anchor.item) {
                return clamped(rowY(section: sectionIndex, row: row, in: sections) + anchor.delta - topInset, sections)
            }
        }
        if let sectionIndex = sections.firstIndex(where: { $0.id == anchor.sectionId }) {
            return clamped(headerY(section: sectionIndex, in: sections) - topInset, sections)
        }
        return nil
    }
}
