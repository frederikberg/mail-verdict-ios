import Foundation

/// How a contact is named and ordered everywhere the app shows it: the shown name, the letter it
/// sorts under and the order of the list. One answer, so the list's letter headers always match
/// the names read under them.
public enum MVContactNames {

    /// The section of every contact whose shown name does not start with a letter A to Z (a digit,
    /// a symbol, a script without one), and of a contact with no name at all.
    public static let otherSection = "#"

    /// The name as the person reads it: the stored name, else the company, else the first mail
    /// address, else the first phone number.
    public static func shownName(_ contact: ContactResponse) -> String {
        let candidates =
            [contact.summary, contact.organization ?? ""]
            + contact.emails.map(\.email) + contact.phones.map(\.number)
        return candidates.lazy.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
            ?? "No name"
    }

    /// Whether the contact carries a name of its own, as opposed to one borrowed from its company or
    /// an address: a nameless contact sorts under `#` by what it shows.
    static func hasOwnName(_ contact: ContactResponse) -> Bool {
        !contact.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The letter header the contact sorts under: the first letter of its name with accents
    /// removed ("Ö" is under O), `#` for anything else.
    public static func sectionKey(_ contact: ContactResponse) -> String {
        guard hasOwnName(contact) else { return otherSection }
        return sectionKey(forName: shownName(contact))
    }

    static func sectionKey(forName name: String) -> String {
        guard let first = fold(name).unicodeScalars.first else { return otherSection }
        let upper = String(first).uppercased()
        guard upper.count == 1, let scalar = upper.unicodeScalars.first, ("A"..."Z").contains(scalar) else {
            return otherSection
        }
        return upper
    }

    /// Lower case with accents removed: what both ordering and search compare.
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// The order of the list: by section (A to Z, then `#`), then by shown name compared without
    /// case or accents and with numbers by value, then by id so equal names keep one order.
    public static func sorted(_ contacts: [ContactResponse]) -> [ContactResponse] {
        let keyed = contacts.map { (contact: $0, section: sectionKey($0), name: fold(shownName($0))) }
        return keyed.sorted { lhs, rhs in
            if lhs.section != rhs.section { return sectionRank(lhs.section) < sectionRank(rhs.section) }
            let order = lhs.name.compare(rhs.name, options: [.numeric])
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.contact.id.uuidString < rhs.contact.id.uuidString
        }.map(\.contact)
    }

    static func sectionRank(_ key: String) -> Int {
        guard key != otherSection, let scalar = key.unicodeScalars.first else { return Int.max }
        return Int(scalar.value)
    }

    /// The first word of the shown name, for "Mail with Lena": a person is addressed by first name;
    /// a name that is a company or an address stays whole.
    public static func shortName(_ contact: ContactResponse) -> String {
        guard hasOwnName(contact) else { return shownName(contact) }
        let given = contact.name?.given.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return given.isEmpty ? shortName(forName: shownName(contact)) : given
    }

    static func shortName(forName name: String) -> String {
        let words = name.split(separator: " ")
        let titles: Set<String> = ["dr.", "dr", "prof.", "prof", "mr.", "mrs.", "ms."]
        let first = words.first { !titles.contains($0.lowercased()) }
        return first.map(String.init) ?? name
    }

    /// "Product designer · Studio Kaltwasser": job title and company, whichever exist.
    public static func titleAndCompany(_ contact: ContactResponse) -> String? {
        let parts = [contact.title, contact.organization]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
