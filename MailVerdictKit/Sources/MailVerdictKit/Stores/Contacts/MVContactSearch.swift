import Foundation

/// Search over the address book kept on the phone, in every field the person page shows: name,
/// company, job title, mail addresses, phone numbers (digits only, so spaces, dashes and brackets
/// never matter), postal addresses, websites, notes and groups. Every word of the query must be
/// found somewhere in the contact, each as part of a field; case and accents never matter.
public struct MVContactSearchIndex: Sendable {

    /// Where a contact matched, for the line under its name.
    public enum Field: String, Sendable, Equatable {
        case name, organization, title, email, phone, address, url, notes, group
    }

    struct Entry: Sendable {
        let id: UUID
        /// Every searchable value with its folded form, name first.
        let values: [(field: Field, text: String, folded: String)]
        let phoneDigits: [(text: String, digits: String)]
    }

    private let entries: [UUID: Entry]

    public init(_ contacts: [ContactResponse]) {
        var entries: [UUID: Entry] = [:]
        for contact in contacts {
            var values: [(Field, String)] = [(.name, MVContactNames.shownName(contact))]
            values += contact.organization.map { [(.organization, $0)] } ?? []
            values += contact.emails.map { (.email, $0.email) }
            values += contact.phones.map { (.phone, $0.number) }
            values += contact.title.map { [(.title, $0)] } ?? []
            values += contact.urls.map { (.url, $0) }
            values += contact.categories.map { (.group, $0) }
            values += contact.addresses.map { (.address, $0.text) }
            values += contact.notes.map { [(.notes, $0)] } ?? []
            let usable = values.filter { !$0.1.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            entries[contact.id] = Entry(
                id: contact.id,
                values: usable.map { (field: $0.0, text: $0.1, folded: MVContactNames.fold($0.1)) },
                phoneDigits: contact.phones.map { (text: $0.number, digits: Self.digits($0.number)) })
        }
        self.entries = entries
    }

    public static func digits(_ text: String) -> String {
        String(text.unicodeScalars.filter { ("0"..."9").contains($0) }.map(Character.init))
    }

    /// A query is read as a phone number when it is made of digits and the punctuation numbers are
    /// written with, and holds at least three digits: "0142", "+49 171", "(0241) 555". Its leading
    /// zeros go, so a number typed the way it is dialled at home ("0171 555 0142", "0049 171 …")
    /// finds the one stored with its country code ("+49 171 555 0142").
    static func phoneDigits(ofQuery query: String) -> String? {
        let allowed = CharacterSet(charactersIn: "0123456789+-()/. ")
        guard query.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        let digits = String(digits(query).drop { $0 == "0" })
        return digits.count >= 3 ? digits : nil
    }

    static func words(of query: String) -> [String] {
        MVContactNames.fold(query).split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    /// The contacts matching `query`, in the order given (the list's own), names that start with
    /// the query first, then names that contain it, then matches in other fields.
    public func search(_ query: String, in orderedIds: [UUID]) -> [MVContactMatch] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = Self.words(of: trimmed)
        guard !words.isEmpty else { return [] }
        let phone = Self.phoneDigits(ofQuery: trimmed)
        var tiers: [[MVContactMatch]] = [[], [], []]
        for id in orderedIds {
            guard let entry = entries[id], let match = match(entry, words: words, phone: phone) else { continue }
            tiers[match.tier].append(match.result)
        }
        return tiers.flatMap { $0 }
    }

    private func match(_ entry: Entry, words: [String], phone: String?) -> (tier: Int, result: MVContactMatch)? {
        let name = entry.values.first { $0.field == .name }
        let matchesInText = words.allSatisfy { word in entry.values.contains { $0.folded.contains(word) } }
        if matchesInText {
            let nameHolds = words.allSatisfy { name?.folded.contains($0) ?? false }
            if nameHolds {
                let startsWord = name.map { Self.startsAWord($0.folded, with: words[0]) } ?? false
                return (startsWord ? 0 : 1, MVContactMatch(id: entry.id, field: .name, text: nil, words: words))
            }
            let other = entry.values.first { value in
                value.field != .name
                    && words.contains { value.folded.contains($0) && !(name?.folded.contains($0) ?? false) }
            }
            return (2, MVContactMatch(id: entry.id, field: other?.field ?? .name, text: other?.text, words: words))
        }
        if let phone, let number = entry.phoneDigits.first(where: { $0.digits.contains(phone) }) {
            return (2, MVContactMatch(id: entry.id, field: .phone, text: number.text, words: [], phoneDigits: phone))
        }
        return nil
    }

    static func startsAWord(_ folded: String, with word: String) -> Bool {
        folded.hasPrefix(word) || folded.contains(" " + word) || folded.contains("-" + word)
    }
}

/// One search hit: the contact, and the field to show under its name when that field is not the
/// name itself, with the words to mark in both.
public struct MVContactMatch: Equatable, Sendable {
    public let id: UUID
    public let field: MVContactSearchIndex.Field
    /// The matching value of `field`; `nil` when the name matched.
    public let text: String?
    let words: [String]
    var phoneDigits: String?

    init(
        id: UUID, field: MVContactSearchIndex.Field, text: String?, words: [String], phoneDigits: String? = nil
    ) {
        self.id = id
        self.field = field
        self.text = text
        self.words = words
        self.phoneDigits = phoneDigits
    }

    /// `text` cut to one line around the first marked word, for a long note.
    public var lineText: String? {
        guard let text else { return nil }
        let oneLine = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        guard field == .notes || field == .address, oneLine.count > 60 else { return oneLine }
        let segments = MVHighlight.segments(oneLine, words: words)
        guard let first = segments.firstIndex(where: \.isBold) else { return oneLine }
        let before = segments[..<first].map(\.text).joined()
        guard before.count > 24 else { return oneLine }
        return "…" + String(oneLine.dropFirst(before.count - 20))
    }

    /// The line under the name, its matching words marked.
    public var lineSegments: [MVTextSegment]? {
        guard let line = lineText else { return nil }
        if let phoneDigits { return MVHighlight.phoneSegments(line, digits: phoneDigits) }
        return MVHighlight.segments(line, words: words)
    }
}

/// Marks found words inside a displayed text. Matching ignores case and accents, and a marked run
/// always covers whole characters of the text as written.
public enum MVHighlight {

    /// `text` split into runs, the runs holding one of `words` marked (`isBold`).
    public static func segments(_ text: String, words: [String]) -> [MVTextSegment] {
        guard !text.isEmpty else { return [] }
        let folded = MVContactNames.fold(text)
        guard words.contains(where: { !$0.isEmpty && folded.contains($0) }) else {
            return [MVTextSegment(text: text, isBold: false)]
        }
        return markedSegments(text, words: words)
    }

    private static func markedSegments(_ text: String, words: [String]) -> [MVTextSegment] {
        let characters = Array(text)
        // The folded form of each character, so a found range maps back onto the characters it
        // came from even where folding changes a character's length.
        var folded: [Character] = []
        var origin: [Int] = []
        for (index, character) in characters.enumerated() {
            for piece in MVContactNames.fold(String(character)) {
                folded.append(piece)
                origin.append(index)
            }
        }
        var marked = [Bool](repeating: false, count: characters.count)
        for word in words where !word.isEmpty {
            let needle = Array(word)
            guard needle.count <= folded.count else { continue }
            var start = 0
            while start + needle.count <= folded.count {
                if Array(folded[start..<(start + needle.count)]) == needle {
                    for position in start..<(start + needle.count) { marked[origin[position]] = true }
                    start += needle.count
                } else {
                    start += 1
                }
            }
        }
        return runs(characters, marked)
    }

    /// A phone number with the digits of the query marked, the punctuation between them included.
    static func phoneSegments(_ text: String, digits: String) -> [MVTextSegment] {
        let characters = Array(text)
        let digitPositions = characters.indices.filter { characters[$0].isASCII && characters[$0].isNumber }
        let numberDigits = String(digitPositions.map { characters[$0] })
        var marked = [Bool](repeating: false, count: characters.count)
        if let range = numberDigits.range(of: digits) {
            let from = numberDigits.distance(from: numberDigits.startIndex, to: range.lowerBound)
            let to = from + digits.count - 1
            for position in digitPositions[from]...digitPositions[to] { marked[position] = true }
        }
        return runs(characters, marked)
    }

    private static func runs(_ characters: [Character], _ marked: [Bool]) -> [MVTextSegment] {
        var segments: [MVTextSegment] = []
        for (character, isMarked) in zip(characters, marked) {
            if let last = segments.last, last.isBold == isMarked {
                segments[segments.count - 1] = MVTextSegment(text: last.text + String(character), isBold: isMarked)
            } else {
                segments.append(MVTextSegment(text: String(character), isBold: isMarked))
            }
        }
        return segments
    }
}
