import Foundation

/// Web links inside an event's plain-text location or description, and the one among them that
/// joins a video meeting — the web's `lib/links.ts`.
public enum EventLinks {
    public enum Part: Equatable, Sendable {
        case text(String)
        case url(String)
    }

    public struct MeetingLink: Equatable, Sendable {
        public let url: String
        public let label: String
    }

    /// Stops at whitespace and angle brackets; trailing punctuation a sentence glues on is trimmed
    /// off afterwards.
    private static let urlPattern = try! NSRegularExpression(
        pattern: #"\bhttps?://[^\s<>"]+"#, options: [.caseInsensitive])
    private static let trailing = CharacterSet(charactersIn: ".,;:!?)]'}")

    /// The text cut into plain runs and links, in order.
    public static func split(_ text: String) -> [Part] {
        var parts: [Part] = []
        var last = text.startIndex
        let whole = NSRange(text.startIndex..., in: text)
        for match in urlPattern.matches(in: text, range: whole) {
            guard let range = Range(match.range, in: text) else { continue }
            var end = range.upperBound
            while end > range.lowerBound, text[text.index(before: end)].unicodeScalars.allSatisfy(trailing.contains) {
                end = text.index(before: end)
            }
            if range.lowerBound > last { parts.append(.text(String(text[last..<range.lowerBound]))) }
            parts.append(.url(String(text[range.lowerBound..<end])))
            last = end
        }
        if last < text.endIndex { parts.append(.text(String(text[last...]))) }
        return parts
    }

    private static let meetingHosts: [(domain: String, alternatives: [String], label: String)] = [
        ("meet.google.com", [], "Join Google Meet"),
        ("zoom.us", [], "Join Zoom meeting"),
        ("teams.microsoft.com", ["teams.live.com"], "Join Teams meeting"),
        ("webex.com", [], "Join Webex meeting"),
        ("meet.jit.si", [], "Join Jitsi meeting"),
        ("whereby.com", [], "Join Whereby meeting"),
    ]

    /// The first video-meeting link in the given texts, matched on the host (the host itself or a
    /// subdomain of it, never a lookalike), with the button label naming its service.
    public static func meetingLink(in texts: [String?]) -> MeetingLink? {
        for text in texts {
            guard let text else { continue }
            for case .url(let url) in split(text) {
                guard let host = URLComponents(string: url)?.host?.lowercased() else { continue }
                for known in meetingHosts
                where ([known.domain] + known.alternatives).contains(where: { matches(host, $0) }) {
                    return MeetingLink(url: url, label: known.label)
                }
            }
        }
        return nil
    }

    private static func matches(_ host: String, _ domain: String) -> Bool {
        host == domain || host.hasSuffix("." + domain)
    }
}
