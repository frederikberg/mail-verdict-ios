import Foundation

/// How a title is set in a block too narrow for more than a few letters a line (Week's seven
/// columns): words that fit a line stay whole, so a line breaks at a space first ("Team / lunch",
/// never "Team l / unch"); only a word longer than a line may break between any two letters, so
/// it is never hyphenated into stubs. A block that holds fewer than three letters a line shows no
/// title at all: its colour and its place say what there is, and a lone "…" says nothing.
public enum MVCalendarBlockTitle {
    /// The fewest letters a line must hold for a title to be shown.
    public static let fewestLetters = 3

    /// How many letters of an average width fit `width`.
    public static func lettersPerLine(width: Double, letterWidth: Double) -> Int {
        guard letterWidth > 0, width > 0 else { return 0 }
        return Int((width / letterWidth).rounded(.down))
    }

    /// The title with a zero-width space between the letters of each word longer than a line;
    /// `nil` when the block is too narrow to show one.
    public static func narrow(_ title: String, lettersPerLine: Int) -> String? {
        guard lettersPerLine >= fewestLetters else { return nil }
        return title.split(separator: " ", omittingEmptySubsequences: false)
            .map { word in
                word.count > lettersPerLine ? word.map(String.init).joined(separator: "\u{200B}") : String(word)
            }
            .joined(separator: " ")
    }
}
