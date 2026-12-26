import Foundation
import SwiftSoup

/// Parses a mail body for the reader and the composer.
///
/// SwiftSoup refuses a whole document once 512 elements are open at the same time, which a long
/// reply chain or a sender's unclosed tags can reach. Such a body is parsed again with its deepest
/// containers taken out, so it loses some layout and formatting and none of its content.
enum BodyHTMLParser {

    static func parse(_ html: String) -> Document? {
        if let document = try? SwiftSoup.parseBodyFragment(html) { return document }
        return try? SwiftSoup.parseBodyFragment(limitingNesting(of: html))
    }

    /// Far below the parser's own limit, because one counted table opens up to five elements: the
    /// table, its body, row and cell, and a paragraph around the next one.
    private static let maximumDepth = 80

    /// Tags that always stay: those that open nothing or that the parser closes by itself, links,
    /// and every element whose content the sanitizer removes along with it, which would turn into
    /// visible text without its tags.
    private static let keptTags: Set<String> = MessageHTMLSanitizer.contentForbiddenTags.union([
        "a", "area", "base", "body", "br", "col", "dd", "dt", "embed", "hr", "html", "img", "input", "li",
        "link", "meta", "option", "p", "param", "rp", "rt", "source", "tbody", "td", "textarea", "tfoot",
        "th", "tr", "track", "wbr",
    ])

    /// The markup without the start and end tags of every container nested deeper than
    /// `maximumDepth`. Text, images and comments pass through as they are.
    private static func limitingNesting(of html: String) -> String {
        let bytes = Array(html.utf8)
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count)
        /// Whether each container open at this point was kept, outermost first.
        var open: [Bool] = []
        var depth = 0
        var index = 0

        while index < bytes.count {
            guard bytes[index] == UInt8(ascii: "<") else {
                output.append(bytes[index])
                index += 1
                continue
            }
            let end = tagEnd(in: bytes, from: index)
            let markup = bytes[index..<end]
            index = end

            let isEndTag = markup.dropFirst().first == UInt8(ascii: "/")
            let name = String(
                decoding: markup.dropFirst(isEndTag ? 2 : 1).prefix { isNameByte($0) }, as: UTF8.self
            ).lowercased()
            if !name.isEmpty, !keptTags.contains(name) {
                if isEndTag {
                    if let kept = open.popLast() {
                        guard kept else { continue }
                        depth -= 1
                    }
                } else {
                    let kept = depth < maximumDepth
                    open.append(kept)
                    guard kept else { continue }
                    depth += 1
                }
            }
            output.append(contentsOf: markup)
        }
        return String(decoding: output, as: UTF8.self)
    }

    /// The index after the tag or comment starting at `start`; a `>` inside a quoted attribute
    /// value does not end a tag.
    private static func tagEnd(in bytes: [UInt8], from start: Int) -> Int {
        let isComment = bytes[start...].starts(with: Array("<!--".utf8))
        guard
            isComment
                || start + 1 < bytes.count && (isNameByte(bytes[start + 1]) || bytes[start + 1] == UInt8(ascii: "/"))
        else { return start + 1 }

        var quote: UInt8?
        var previous: UInt8 = 0
        for index in (start + 1)..<bytes.count {
            let byte = bytes[index]
            if isComment {
                if byte == UInt8(ascii: ">"), index >= start + 6, bytes[index - 1] == UInt8(ascii: "-"),
                    bytes[index - 2] == UInt8(ascii: "-")
                {
                    return index + 1
                }
            } else if let open = quote {
                if byte == open { quote = nil }
            } else if byte == UInt8(ascii: ">") {
                return index + 1
            } else if byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'"), previous == UInt8(ascii: "=") {
                quote = byte
            }
            if byte != UInt8(ascii: " ") { previous = byte }
        }
        // Never closed: the parser drops the rest too, and reading on would scan it once per "<".
        return bytes.count
    }

    private static func isNameByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
            UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: ":"), UInt8(ascii: "-"):
            return true
        default: return false
        }
    }
}
