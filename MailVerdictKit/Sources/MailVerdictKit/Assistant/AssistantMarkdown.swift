import Foundation

/// The assistant's words as blocks of styled runs, from the restricted Markdown the server
/// documents for `assistant_text`: paragraphs, emphasis, lists, inline code and links, plus
/// `[[chip:N]]` markers standing for the item's chips.
///
/// The text is a model's, and a model can be steered by a mail it read, so what it may produce is
/// decided here rather than by a general Markdown renderer: an image becomes its alt text and loads
/// nothing, a link is kept only for `http`, `https` and `mailto` (anything else stays plain text),
/// HTML is text, and a chip marker whose index has no chip is dropped. Nothing in the result loads
/// anything; a view opens a link only after showing its address.
public enum AssistantMarkdown {

    public struct Run: Sendable, Hashable {
        public var text: String
        public var bold = false
        public var italic = false
        public var code = false
        /// A web address, already restricted to the schemes a link may use.
        public var link: URL?
        /// The index into the item's chips this run stands for; `text` is then the chip's label.
        public var chip: Int?

        public init(
            text: String, bold: Bool = false, italic: Bool = false, code: Bool = false, link: URL? = nil,
            chip: Int? = nil
        ) {
            self.text = text
            self.bold = bold
            self.italic = italic
            self.code = code
            self.link = link
            self.chip = chip
        }
    }

    public enum Block: Sendable, Hashable {
        case paragraph([Run])
        /// One entry per list item; `start` is the first number of an ordered list.
        case list(ordered: Bool, start: Int, items: [[Run]])
        /// A fenced block, shown as written in a monospaced face.
        case code(String)
    }

    /// The schemes a link in the assistant's text may keep.
    public static let linkSchemes: Set<String> = ["http", "https", "mailto"]

    /// `chipLabels[N]` is the label of `chips[N]`; a marker naming no chip disappears.
    public static func parse(_ text: String, chipLabels: [String] = []) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        var listItems: [[String]] = []
        var listOrdered = false
        var listStart = 1
        var fence: [String]?

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            blocks.append(.paragraph(inline(paragraph.joined(separator: "\n"), chipLabels: chipLabels)))
            paragraph = []
        }
        func flushList() {
            guard !listItems.isEmpty else { return }
            let items = listItems.map { inline($0.joined(separator: "\n"), chipLabels: chipLabels) }
            blocks.append(.list(ordered: listOrdered, start: listStart, items: items))
            listItems = []
        }

        for rawLine in text.replacingOccurrences(of: "\r\n", with: "\n").split(
            separator: "\n", omittingEmptySubsequences: false)
        {
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if var lines = fence {
                if trimmed.hasPrefix("```") {
                    blocks.append(.code(lines.joined(separator: "\n")))
                    fence = nil
                } else {
                    lines.append(line)
                    fence = lines
                }
                continue
            }
            if trimmed.hasPrefix("```") {
                flushParagraph()
                flushList()
                fence = []
                continue
            }
            if trimmed.isEmpty {
                flushParagraph()
                flushList()
                continue
            }
            if let item = listItem(trimmed) {
                flushParagraph()
                if !listItems.isEmpty && item.ordered != listOrdered { flushList() }
                if listItems.isEmpty {
                    listOrdered = item.ordered
                    listStart = item.number ?? 1
                }
                listItems.append([item.text])
                continue
            }
            if !listItems.isEmpty && line.first == " " {
                listItems[listItems.count - 1].append(trimmed)
                continue
            }
            flushList()
            paragraph.append(headingText(trimmed) ?? trimmed)
        }
        if let lines = fence { blocks.append(.code(lines.joined(separator: "\n"))) }
        flushParagraph()
        flushList()
        return blocks
    }

    /// The text as one plain string, for an accessibility label or a copy.
    public static func plainText(_ blocks: [Block]) -> String {
        blocks.map { block in
            switch block {
            case .paragraph(let runs): return runs.map(\.text).joined()
            case .list(_, _, let items): return items.map { $0.map(\.text).joined() }.joined(separator: "\n")
            case .code(let text): return text
            }
        }.joined(separator: "\n\n")
    }

    /// Every chip index the text draws in place.
    public static func chipIndices(_ blocks: [Block]) -> Set<Int> {
        var result = Set<Int>()
        for block in blocks {
            switch block {
            case .paragraph(let runs): result.formUnion(runs.compactMap(\.chip))
            case .list(_, _, let items): result.formUnion(items.flatMap { $0.compactMap(\.chip) })
            case .code: break
            }
        }
        return result
    }

    // MARK: - Blocks

    private static func listItem(_ line: String) -> (ordered: Bool, number: Int?, text: String)? {
        for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) {
            return (false, nil, String(line.dropFirst(marker.count)))
        }
        let digits = line.prefix(while: \.isNumber)
        guard !digits.isEmpty, digits.count <= 9 else { return nil }
        let rest = line.dropFirst(digits.count)
        guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
        return (true, Int(digits), String(rest.dropFirst(2)))
    }

    /// A heading is not part of the vocabulary; its words stay, its hashes go.
    private static func headingText(_ line: String) -> String? {
        let hashes = line.prefix(while: { $0 == "#" })
        guard (1...6).contains(hashes.count), line.dropFirst(hashes.count).first == " " else { return nil }
        return "**" + line.dropFirst(hashes.count + 1).trimmingCharacters(in: .whitespaces) + "**"
    }

    // MARK: - Inline

    static func inline(_ text: String, chipLabels: [String]) -> [Run] {
        var runs: [Run] = []
        appendInline(Array(text), style: Run(text: ""), chipLabels: chipLabels, into: &runs)
        return merged(runs)
    }

    private static func appendInline(_ chars: [Character], style: Run, chipLabels: [String], into runs: inout [Run]) {
        var buffer = ""
        var index = 0

        func flush() {
            guard !buffer.isEmpty else { return }
            var run = style
            run.text = buffer
            runs.append(run)
            buffer = ""
        }

        while index < chars.count {
            let char = chars[index]

            if char == "\\", index + 1 < chars.count, "\\`*_[]()!#+-.>".contains(chars[index + 1]) {
                buffer.append(chars[index + 1])
                index += 2
                continue
            }

            if char == "[", let marker = chipMarker(chars, at: index) {
                flush()
                if marker.index < chipLabels.count {
                    var run = style
                    run.text = chipLabels[marker.index]
                    run.chip = marker.index
                    run.link = nil
                    runs.append(run)
                }
                index = marker.end
                continue
            }

            if char == "`", let close = firstIndex(of: "`", in: chars, from: index + 1) {
                flush()
                var run = style
                run.text = String(chars[(index + 1)..<close])
                run.code = true
                runs.append(run)
                index = close + 1
                continue
            }

            if char == "!", index + 1 < chars.count, chars[index + 1] == "[",
                let link = bracketLink(chars, at: index + 1)
            {
                // An image: its alt text only. Nothing is loaded, nothing is linked.
                flush()
                appendInline(Array(link.label), style: style, chipLabels: chipLabels, into: &runs)
                index = link.end
                continue
            }

            if char == "[", let link = bracketLink(chars, at: index) {
                flush()
                var linked = style
                linked.link = style.link ?? allowedURL(link.target)
                appendInline(Array(link.label), style: linked, chipLabels: chipLabels, into: &runs)
                index = link.end
                continue
            }

            if char == "*" || char == "_" {
                let double = index + 1 < chars.count && chars[index + 1] == char
                let delimiter = double ? [char, char] : [char]
                if opensEmphasis(chars, at: index, delimiter: delimiter),
                    let close = closingDelimiter(chars, delimiter: delimiter, from: index + delimiter.count)
                {
                    flush()
                    var inner = style
                    if double { inner.bold = true } else { inner.italic = true }
                    appendInline(
                        Array(chars[(index + delimiter.count)..<close]), style: inner, chipLabels: chipLabels,
                        into: &runs)
                    index = close + delimiter.count
                    continue
                }
            }

            buffer.append(char)
            index += 1
        }
        flush()
    }

    /// `[[chip:N]]` at `index`: the chip's index and where the marker ends.
    private static func chipMarker(_ chars: [Character], at index: Int) -> (index: Int, end: Int)? {
        let prefix = Array("[[chip:")
        guard index + prefix.count < chars.count, Array(chars[index..<(index + prefix.count)]) == prefix else {
            return nil
        }
        var cursor = index + prefix.count
        var digits = ""
        while cursor < chars.count, chars[cursor].isNumber, digits.count < 6 {
            digits.append(chars[cursor])
            cursor += 1
        }
        guard !digits.isEmpty, cursor + 1 < chars.count, chars[cursor] == "]", chars[cursor + 1] == "]",
            let number = Int(digits)
        else { return nil }
        return (number, cursor + 2)
    }

    /// `[label](target)` at `index`, without nesting in the label.
    private static func bracketLink(_ chars: [Character], at index: Int) -> (label: String, target: String, end: Int)? {
        guard chars[index] == "[", let closeLabel = firstIndex(of: "]", in: chars, from: index + 1),
            closeLabel + 1 < chars.count, chars[closeLabel + 1] == "(",
            let closeTarget = firstIndex(of: ")", in: chars, from: closeLabel + 2)
        else { return nil }
        let label = String(chars[(index + 1)..<closeLabel])
        let target = String(chars[(closeLabel + 2)..<closeTarget]).trimmingCharacters(in: .whitespaces)
        guard !label.isEmpty else { return nil }
        return (label, target, closeTarget + 1)
    }

    /// A web address the text may link to: an absolute `http`, `https` or `mailto` URL.
    public static func allowedURL(_ target: String) -> URL? {
        let address = target.split(separator: " ").first.map(String.init) ?? target
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(), linkSchemes.contains(scheme)
        else { return nil }
        if scheme != "mailto" && (url.host ?? "").isEmpty { return nil }
        return url
    }

    /// An opening delimiter is followed by a non-space; an underscore also needs no letter before
    /// it, so `snake_case_names` stay as written.
    private static func opensEmphasis(_ chars: [Character], at index: Int, delimiter: [Character]) -> Bool {
        let after = index + delimiter.count
        guard after < chars.count, !chars[after].isWhitespace else { return false }
        if delimiter[0] == "_", index > 0, chars[index - 1].isLetter || chars[index - 1].isNumber { return false }
        return true
    }

    private static func closingDelimiter(_ chars: [Character], delimiter: [Character], from start: Int) -> Int? {
        var cursor = start
        while cursor + delimiter.count <= chars.count {
            if chars[cursor] == "\\" {
                cursor += 2
                continue
            }
            if Array(chars[cursor..<(cursor + delimiter.count)]) == delimiter, cursor > start,
                !chars[cursor - 1].isWhitespace
            {
                let after = cursor + delimiter.count
                // A single delimiter is not the first half of a double one.
                if delimiter.count == 1, after < chars.count, chars[after] == delimiter[0] {
                    cursor += 2
                    continue
                }
                if delimiter[0] == "_", after < chars.count, chars[after].isLetter || chars[after].isNumber {
                    cursor += 1
                    continue
                }
                return cursor
            }
            cursor += 1
        }
        return nil
    }

    private static func firstIndex(of character: Character, in chars: [Character], from start: Int) -> Int? {
        guard start < chars.count else { return nil }
        return chars[start...].firstIndex(of: character)
    }

    /// Neighbouring runs of the same style become one.
    private static func merged(_ runs: [Run]) -> [Run] {
        var result: [Run] = []
        for run in runs where !run.text.isEmpty {
            if var last = result.last, last.chip == nil, run.chip == nil, last.bold == run.bold,
                last.italic == run.italic, last.code == run.code, last.link == run.link
            {
                last.text += run.text
                result[result.count - 1] = last
            } else {
                result.append(run)
            }
        }
        return result
    }
}
