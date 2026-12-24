import Foundation

/// How a title is set in a block too narrow for more than a few letters a line (Week's seven
/// columns), line by line from its words, in at most the lines the block holds whole. A line
/// holds as many whole words as fit, separated by spaces ("Team / lunch", never "Team l / unch").
/// A word longer than a whole line starts its own line. When the block has lines enough for all
/// of it, the word runs on over them in pieces as even as they can be ("Bould / ering",
/// "Hair / cut", never "Haircu / t"), and the title goes on after it. When it has not, the word
/// is cut at its first line's end with no mark and the title ends there, so no line ever starts
/// with a word's remainder ("Parent", never "Parent / s' visit"). A block whose line holds fewer
/// than three letters shows the title's first letter alone: a nameless box says nothing, a
/// letter tells two events apart. A line is drawn only when its whole height is inside the block
/// (`linesThatFit`), so no line is ever cut through its letters by the block's bottom.
public enum MVCalendarBlockTitle {
    /// The fewest letters a line must hold for a title to be shown.
    public static let fewestLetters = 3
    /// Room above a block's words when the block has it.
    public static let topPadding = 2.0

    /// Room above a block's words: `topPadding`, less in a block too short for a line and its
    /// room above and below, where the one line is centred so its letters stay whole.
    public static func topPadding(blockHeight: Double, lineHeight: Double) -> Double {
        blockHeight >= lineHeight + 2 * topPadding ? topPadding : max((blockHeight - lineHeight) / 2, 0)
    }

    /// How many whole lines `lineHeight` high fit a block `blockHeight` high under its top padding:
    /// a line partly below the bottom does not count.
    public static func linesThatFit(blockHeight: Double, lineHeight: Double) -> Int {
        guard lineHeight > 0 else { return 0 }
        let room = blockHeight - topPadding(blockHeight: blockHeight, lineHeight: lineHeight)
        return max(Int(((room + 0.001) / lineHeight).rounded(.down)), 0)
    }

    /// How many letters of an average width fit `width`.
    public static func lettersPerLine(width: Double, letterWidth: Double) -> Int {
        guard letterWidth > 0, width > 0 else { return 0 }
        return Int((width / letterWidth).rounded(.down))
    }

    /// The title's lines, at most `maxLines`, each drawn on one line and cut at the block's edge;
    /// the first letter alone in a block narrower than `fewestLetters`.
    public static func lines(_ title: String, lettersPerLine: Int, maxLines: Int) -> [String] {
        guard lettersPerLine > 0, maxLines > 0 else { return [] }
        guard lettersPerLine >= fewestLetters else {
            return title.first { !$0.isWhitespace }.map { [String($0)] } ?? []
        }
        var lines: [String] = []
        var line = ""
        for word in title.split(separator: " ") {
            if word.count > lettersPerLine {
                if !line.isEmpty { lines.append(line) }
                line = ""
                let pieces = (word.count + lettersPerLine - 1) / lettersPerLine
                guard lines.count + pieces <= maxLines else {
                    lines.append(String(word.prefix(lettersPerLine)))
                    break
                }
                lines.append(contentsOf: evenPieces(word, count: pieces))
                continue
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
        return Array(lines.prefix(maxLines))
    }

    /// `word` in `count` pieces whose lengths differ by one at most, the longer ones first.
    static func evenPieces(_ word: Substring, count: Int) -> [String] {
        let letters = Array(word)
        let base = letters.count / count
        let longer = letters.count % count
        var pieces: [String] = []
        var start = 0
        for index in 0..<count {
            let length = base + (index < longer ? 1 : 0)
            pieces.append(String(letters[start..<start + length]))
            start += length
        }
        return pieces
    }
}
