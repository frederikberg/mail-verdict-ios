import Foundation

/// How a title is set in a timed block of Day, 3 Days and Week, line by line, in the lines the
/// block holds whole (`linesThatFit`): a line partly below the block's bottom is not drawn.
///
/// - The title is split at spaces into words, and the lines are filled by ordinary word wrapping:
///   a word joins the line when it fits whole with its space, else it starts the next line
///   ("Team / lunch").
/// - A word wider than a line is cut at the last whole letter that fits, and its rest is not
///   shown; the next word starts the next line ("Desig / revie / navig").
/// - A title of one word runs on over the lines the block has, each line filled as far as it
///   goes, and a last piece of one letter takes one more letter from the line above ("Hairc /
///   ut", "Bould / ering").
/// - The block's last line takes the words that fit whole, then the next word cut at the last
///   whole letter that fits; a cut shorter than two letters is left out ("Quart / plann").
/// - No hyphen anywhere. A block whose text is `ellipsisWidth` wide or more ends a cut on its last
///   line in "…"; a narrower one cuts without a mark, since a mark would take one of its few
///   letters.
/// - A block one letter wide shows the title's first letter alone: a cut of one letter is left out,
///   and the box would otherwise say nothing.
public enum MVCalendarBlockTitle {
    /// From this width of text on, a cut on the block's last line ends in "…".
    public static let ellipsisWidth = 96.0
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

    /// The lines a title is set in, and whether every one of its words is drawn whole.
    public struct Setting: Equatable, Sendable {
        public let lines: [String]
        public let isWhole: Bool
    }

    /// The title's lines, at most `maxLines`, each `lettersPerLine` letters at most.
    public static func lines(_ title: String, lettersPerLine: Int, maxLines: Int) -> [String] {
        setting(title, lettersPerLine: lettersPerLine, maxLines: maxLines, ellipsis: false).lines
    }

    /// The title set by the rule above; `ellipsis` where the block's text is `ellipsisWidth` wide
    /// or more.
    public static func setting(_ title: String, lettersPerLine: Int, maxLines: Int, ellipsis: Bool) -> Setting {
        let words = title.split(whereSeparator: \.isWhitespace).map(String.init)
        guard lettersPerLine > 0, maxLines > 0, let first = words.first else {
            return Setting(lines: [], isWhole: words.isEmpty)
        }
        guard lettersPerLine > 1 else {
            return Setting(lines: [String(first.prefix(1))], isWhole: words == [String(first.prefix(1))])
        }
        if words.count == 1 {
            return runOn(first, lettersPerLine: lettersPerLine, maxLines: maxLines, ellipsis: ellipsis)
        }
        var lines: [String] = []
        var line = ""
        var isWhole = true
        var lastLineCut = false
        var index = 0
        while index < words.count, lines.count < maxLines {
            let word = words[index]
            let isLastLine = lines.count == maxLines - 1
            if line.isEmpty {
                if word.count <= lettersPerLine {
                    line = word
                } else {
                    // Cut at the last whole letter; the rest is not shown and the next word starts
                    // the next line.
                    lines.append(String(word.prefix(lettersPerLine)))
                    isWhole = false
                    lastLineCut = isLastLine
                }
                index += 1
                continue
            }
            if line.count + 1 + word.count <= lettersPerLine {
                line += " " + word
                index += 1
                continue
            }
            if isLastLine {
                // The last line ends with as much of the next word as fits, two letters at least.
                let room = lettersPerLine - line.count - 1
                if room >= 2 { line += " " + word.prefix(room) }
                isWhole = false
                lastLineCut = true
                index = words.count
                break
            }
            lines.append(line)
            line = ""
        }
        if !line.isEmpty, lines.count < maxLines { lines.append(line) }
        if index < words.count { isWhole = false }
        if !isWhole, lines.count == maxLines, ellipsis, lastLineCut || index < words.count {
            lines[lines.count - 1] = withEllipsis(lines[lines.count - 1], lettersPerLine: lettersPerLine)
        }
        return Setting(lines: lines, isWhole: isWhole)
    }

    /// One word over the lines the block has, each filled as far as it goes; a last piece of one
    /// letter takes one more from the line above.
    private static func runOn(_ word: String, lettersPerLine: Int, maxLines: Int, ellipsis: Bool) -> Setting {
        var letters = Array(word)
        var pieces: [String] = []
        while !letters.isEmpty, pieces.count < maxLines {
            pieces.append(String(letters.prefix(lettersPerLine)))
            letters.removeFirst(min(lettersPerLine, letters.count))
        }
        let isWhole = letters.isEmpty
        if isWhole, pieces.count > 1, pieces[pieces.count - 1].count == 1 {
            let above = pieces[pieces.count - 2]
            pieces[pieces.count - 2] = String(above.dropLast())
            pieces[pieces.count - 1] = String(above.last!) + pieces[pieces.count - 1]
        }
        if !isWhole, ellipsis {
            pieces[pieces.count - 1] = withEllipsis(pieces[pieces.count - 1], lettersPerLine: lettersPerLine)
        }
        return Setting(lines: pieces, isWhole: isWhole)
    }

    /// The line with "…" at its end, in place of its last letter when the line is full.
    private static func withEllipsis(_ line: String, lettersPerLine: Int) -> String {
        (line.count >= lettersPerLine ? String(line.dropLast()) : line) + "…"
    }
}
