import Foundation

/// How a title is set in a block too narrow for more than a few letters a line (Week's seven
/// columns), line by line from its words. A line holds as many whole words as fit, separated by
/// spaces ("Team / lunch", never "Team l / unch"). A word longer than a whole line starts its own
/// line, is cut at that line's end with no mark, and the title ends there: nothing of that word
/// and nothing after it goes on the next line, so no line ever starts with a word's remainder
/// ("Parent", never "Parent / s' visit"). A block whose line holds fewer than three letters shows
/// no title at all: its colour and its place say what there is, and a lone "…" says nothing.
/// Lines below the block's bottom are not drawn.
public enum MVCalendarBlockTitle {
    /// The fewest letters a line must hold for a title to be shown.
    public static let fewestLetters = 3

    /// How many letters of an average width fit `width`.
    public static func lettersPerLine(width: Double, letterWidth: Double) -> Int {
        guard letterWidth > 0, width > 0 else { return 0 }
        return Int((width / letterWidth).rounded(.down))
    }

    /// The title's lines, each drawn on one line and cut at the block's edge; none when the block
    /// is too narrow to show a title.
    public static func lines(_ title: String, lettersPerLine: Int) -> [String] {
        guard lettersPerLine >= fewestLetters else { return [] }
        var lines: [String] = []
        var line = ""
        for word in title.split(separator: " ") {
            if word.count > lettersPerLine {
                if !line.isEmpty { lines.append(line) }
                lines.append(String(word.prefix(lettersPerLine)))
                return lines
            }
            if line.isEmpty {
                line = String(word)
            } else if line.count + 1 + word.count <= lettersPerLine {
                line += " " + word
            } else {
                lines.append(line)
                line = String(word)
            }
        }
        if !line.isEmpty { lines.append(line) }
        return lines
    }
}
