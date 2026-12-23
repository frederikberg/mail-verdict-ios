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
        return sectionKey(forName: filedName(contact))
    }

    /// The name the contact is filed by: the shown name without a prefix the card stores apart
    /// ("Dr." in its own field files "Dr. Petra Weber" under P). A title typed into the name
    /// itself is part of the name and stays.
    static func filedName(_ contact: ContactResponse) -> String {
        let name = shownName(contact)
        let prefix = hasOwnName(contact) ? contact.name?.prefix.trimmingCharacters(in: .whitespaces) ?? "" : ""
        guard !prefix.isEmpty, name.hasPrefix(prefix + " ") else { return name }
        return String(name.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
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
        let keyed = contacts.map { (contact: $0, section: sectionKey($0), name: fold(filedName($0))) }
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

    /// How "Mail with Lena" addresses the contact: the given name when the card has one, else the
    /// whole shown name without a title before it ("Petra Weber" for "Dr. Petra Weber"). A card
    /// stored as one name cannot tell "Studio front desk" from a person, so its first word is never
    /// taken for a first name.
    public static func shortName(_ contact: ContactResponse) -> String {
        let given = hasOwnName(contact) ? contact.name?.given.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" : ""
        return given.isEmpty ? withoutTitle(shownName(contact)) : given
    }

    /// A name with the titles before it left out; the name as it is when nothing else is left.
    public static func withoutTitle(_ name: String) -> String {
        let words = name.split(separator: " ")
        let rest = words.drop { nameTitleWords.contains($0.lowercased()) }
        return rest.isEmpty ? name : rest.joined(separator: " ")
    }

    /// The colour of a contact's avatar follows its first mail address, as a mail from that address
    /// does in the mail list, so one person keeps one colour; a contact without one uses its id.
    public static func avatarIdentity(_ contact: ContactResponse) -> String {
        contact.emails.lazy.map { $0.email.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
            ?? contact.id.uuidString
    }

    /// The alphabet on the list's edge: every letter A to Z and `#`, whether or not contacts sort
    /// under it, so the edge keeps one length and a finger finds a letter where it always is.
    public static let indexTitles: [String] =
        (UnicodeScalar("A").value...UnicodeScalar("Z").value)
        .compactMap { UnicodeScalar($0).map { String(Character($0)) } } + [otherSection]

    /// The section a letter of the edge jumps to: its own, else the next one that has contacts,
    /// else the last. `nil` for a list without sections.
    public static func section(forIndexTitle title: String, in sectionKeys: [String]) -> Int? {
        guard !sectionKeys.isEmpty else { return nil }
        let rank = sectionRank(title)
        return sectionKeys.firstIndex { sectionRank($0) >= rank } ?? sectionKeys.count - 1
    }

    /// "Product designer · Studio Kaltwasser": job title and company, whichever exist.
    public static func titleAndCompany(_ contact: ContactResponse) -> String? {
        let parts = [contact.title, contact.organization]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// A mail or web address made to wrap only where it can be read back unchanged: after "@", ".",
/// "/" and "-", never inside a word, where the system would hyphenate it into an address it is
/// not. The marks are zero-width; what is copied is the address itself, never this text.
public enum MVAddressBreaks {
    static let mark: Character = "\u{200B}"

    public static func wrappable(_ value: String) -> String {
        var result = ""
        for character in value {
            result.append(character)
            if "@./-".contains(character) { result.append(mark) }
        }
        return result
    }
}
