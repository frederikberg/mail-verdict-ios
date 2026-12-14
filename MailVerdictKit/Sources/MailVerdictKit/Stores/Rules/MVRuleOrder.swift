import Foundation

/// Reordering a rule list that is shown in groups. The server keeps one order for the whole
/// document; a group is a view of some of its slots, so a move inside a group permutes only that
/// group's slots and leaves every other rule exactly where it was.
public enum MVRuleOrder {
    /// `order` with the slots held by `groupIds` refilled, in order, by `newGroupOrder`.
    public static func reorderWithinGroup(
        order: [String], groupIds: [String], newGroupOrder: [String]
    ) -> [String] {
        let members = Set(groupIds)
        var next = order
        var placed = 0
        for (slot, id) in order.enumerated() where members.contains(id) {
            next[slot] = newGroupOrder[placed]
            placed += 1
        }
        return next
    }

    /// `order` after moving `id` one place up (`direction` -1) or down (1) among the group's members.
    public static func moveWithinGroup(
        order: [String], groupIds: [String], id: String, direction: Int
    ) -> [String] {
        let members = Set(groupIds)
        let inOrder = order.filter { members.contains($0) }
        guard let from = inOrder.firstIndex(of: id) else { return order }
        let to = from + direction
        guard to >= 0, to < inOrder.count else { return order }
        var moved = inOrder
        moved.swapAt(from, to)
        return reorderWithinGroup(order: order, groupIds: inOrder, newGroupOrder: moved)
    }
}
