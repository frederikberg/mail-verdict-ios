import SwiftUI

/// Lays its children out left to right and starts a new line when the next one does not fit.
///
/// Each child is placed with the whole size it was measured at. Placed with a width alone, a bordered
/// button draws its shape and leaves its words out.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    private struct Placed {
        let index: Int
        let origin: CGPoint
        let size: CGSize
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let placed = arrange(width: width, subviews: subviews)
        let height = placed.map { $0.origin.y + $0.size.height }.max() ?? 0
        let used = placed.map { $0.origin.x + $0.size.width }.max() ?? 0
        return CGSize(width: used, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for item in arrange(width: bounds.width, subviews: subviews) {
            subviews[item.index].place(
                at: CGPoint(x: bounds.minX + item.origin.x, y: bounds.minY + item.origin.y),
                proposal: ProposedViewSize(item.size))
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Placed] {
        var placed: [Placed] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        for index in subviews.indices {
            var size = subviews[index].sizeThatFits(.unspecified)
            if size.width > width {
                size = CGSize(
                    width: width,
                    height: subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)).height)
            }
            if x > 0, x + size.width > width {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            placed.append(Placed(index: index, origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return placed
    }
}
