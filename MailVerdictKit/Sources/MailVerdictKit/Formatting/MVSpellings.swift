import Foundation

/// How a list the phone searches itself compares text, as the server's search does: without case and
/// accents, and with ä, ö, ü and ß also found as ae, oe, ue and ss, and the other way round.
public struct MVTypedWord: Sendable, Equatable {
    private struct Way: Sendable, Equatable {
        let text: [Character]
        /// Ends in the one letter that stands for the two typed last: as a beginning it would find more
        /// than what was typed, "fa" for "fae".
        let isWhole: Bool
    }

    private let ways: [Way]

    public init(_ typed: String) {
        let characters = Array(typed.precomposedStringWithCanonicalMapping.lowercased())
        var spellings: [[Character]] = [[]]
        var index = 0
        var lastPair: String?
        while index < characters.count {
            let one = String(characters[index])
            let two = index + 1 < characters.count ? one + String(characters[index + 1]) : ""
            // After a, e and q the two letters ue are no ü, as in blaue, neue and Quelle.
            let afterVowel = index > 0 && ["a", "e", "q"].contains(characters[index - 1])
            let other: String
            var length = 1
            switch (one, two) {
            case (_, "ae"): (other, length) = ("a", 2)
            case (_, "oe"): (other, length) = ("o", 2)
            case (_, "ue") where !afterVowel: (other, length) = ("u", 2)
            case (_, "ss"): (other, length) = ("ß", 2)
            case ("ä", _): other = "ae"
            case ("ö", _): other = "oe"
            case ("ü", _): other = "ue"
            case ("ß", _): other = "ss"
            default: other = ""
            }
            let same = MVSpellings.fold(String(characters[index..<(index + length)]))
            // A word with more places than three is asked for with the first three both ways.
            let choices = other.isEmpty || spellings.count >= 8 ? [same] : [same, Array(other)]
            spellings = spellings.flatMap { spelling in choices.map { spelling + $0 } }
            index += length
            lastPair = length == 2 && index == characters.count && ["ae", "oe", "ue"].contains(two) ? two : nil
        }
        var seen: Set<[Character]> = []
        ways = spellings.filter { seen.insert($0).inserted }.map { spelling in
            Way(text: spelling, isWhole: lastPair.map { !spelling.suffix(2).elementsEqual($0) } ?? false)
        }
    }

    /// Every place any spelling stands in `folded`, at or after `start`, the earliest first.
    func range(in folded: [Character], from start: Int = 0) -> Range<Int>? {
        var best: Range<Int>?
        for way in ways where !way.text.isEmpty && way.text.count <= folded.count {
            var at = start
            while at + way.text.count <= folded.count {
                let end = at + way.text.count
                let isThere = folded[at..<end].elementsEqual(way.text)
                if isThere, !way.isWhole || end == folded.count || !(folded[end].isLetter || folded[end].isNumber) {
                    if best.map({ at < $0.lowerBound }) ?? true { best = at..<end }
                    break
                }
                at += 1
            }
        }
        return best
    }
}

public enum MVSpellings {
    /// Lower case without accents, one character for one, so that places stay where they were.
    public static func fold(_ text: String) -> [Character] {
        text.map { character in
            if character == "ß" || character == "ẞ" { return "ß" }
            return String(character).folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil
            ).first ?? character
        }
    }

    public static func contains(_ typed: String, in text: String) -> Bool {
        MVTypedWord(typed).range(in: fold(text)) != nil
    }

    /// Where `typed` stands in `text`, one range after the other.
    public static func ranges(of typed: String, in text: String) -> [Range<String.Index>] {
        let word = MVTypedWord(typed)
        let folded = fold(text)
        var found: [Range<String.Index>] = []
        var at = 0
        while let range = word.range(in: folded, from: at) {
            let lower = text.index(text.startIndex, offsetBy: range.lowerBound)
            found.append(lower..<text.index(lower, offsetBy: range.count))
            at = range.upperBound
        }
        return found
    }
}
