import Foundation

/// A line the red minus took out of the contact form, kept where it was, struck through with
/// Undo, until the form is saved or closed. Undo puts it back with everything it held, in its
/// place; nothing else of the form changes.
public struct MVContactFormRemoval: Identifiable, Equatable, Sendable {
    public enum List: Equatable, Sendable {
        case phones, emails, websites, addresses
    }

    public enum Removed: Equatable, Sendable {
        case entry(MVContactForm.Entry)
        case address(MVContactForm.Address)
        case birthday(MVContactForm.Birthday?, unread: String?)
        case photo(MVContactForm.Photo)
    }

    public let id: UUID
    public let removed: Removed
    /// The list it was in (none for the birthday and the photo) and its place among the rows the
    /// list draws, removed ones included, so it stays where the thumb left it.
    public let list: List?
    public let position: Int

    /// What the struck-through line says: "mobile +49 171 555 0142".
    public var text: String {
        switch removed {
        case .entry(let entry):
            let label: String
            switch list {
            case .phones: label = MVContactLabels.phoneTitle(entry.type)
            case .emails: label = MVContactLabels.emailTitle(entry.type)
            default: label = "website"
            }
            return "\(label) \(entry.value)"
        case .address(let address):
            let parts = [address.street, address.postalCode, address.city, address.region, address.country]
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return "\(MVContactLabels.addressTitle(address.label)) \(parts.joined(separator: ", "))"
        case .birthday(let birthday, let unread):
            return
                "birthday \(birthday.flatMap { MVContactBirthday($0.wire)?.dateText(calendar: Self.gregorian) } ?? unread ?? "")"
        case .photo:
            return "Photo removed"
        }
    }

    private static let gregorian = Calendar(identifier: .gregorian)
}

/// One row of a list in the form: a line being edited, or one just removed.
public enum MVContactFormRow<Item: Identifiable & Equatable & Sendable>: Identifiable, Equatable, Sendable
where Item.ID == UUID {
    case item(Item)
    case removed(MVContactFormRemoval)

    public var id: UUID {
        switch self {
        case .item(let item): item.id
        case .removed(let removal): removal.id
        }
    }
}

enum MVContactFormRows {
    /// The live lines with the removed ones put back at their places.
    static func rows<Item>(_ items: [Item], removals: [MVContactFormRemoval], list: MVContactFormRemoval.List)
        -> [MVContactFormRow<Item>]
    {
        var rows = items.map { MVContactFormRow.item($0) }
        for removal in removals.filter({ $0.list == list }).sorted(by: { $0.position < $1.position }) {
            rows.insert(.removed(removal), at: min(removal.position, rows.count))
        }
        return rows
    }

    /// Where a removed row goes back among the live lines: after every live line drawn above it.
    static func liveIndex<Item>(of removal: MVContactFormRemoval, in rows: [MVContactFormRow<Item>]) -> Int {
        guard let at = rows.firstIndex(where: { $0.id == removal.id }) else { return Int.max }
        return rows[..<at].filter { if case .item = $0 { true } else { false } }.count
    }
}
