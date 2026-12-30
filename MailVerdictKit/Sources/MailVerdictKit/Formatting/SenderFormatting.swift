import Foundation

/// Ports of `ui/src/lib/format.ts`'s sender/address helpers.

private let senderNameRegex = try! NSRegularExpression(pattern: #"^"?([^"<]+)"?\s*<.*>$"#)

/// Extracts a sender display name from a `"Name <email@example.com>"` or bare-address string.
public func extractSenderName(_ from: String?) -> String {
    guard let from, !from.isEmpty else { return "Unknown" }
    let range = NSRange(from.startIndex..., in: from)
    if let match = senderNameRegex.firstMatch(in: from, range: range), match.numberOfRanges > 1,
        let groupRange = Range(match.range(at: 1), in: from)
    {
        return String(from[groupRange]).trimmingCharacters(in: .whitespaces)
    }
    return String(from.split(separator: "@").first ?? Substring(from))
}

/// Extracts the bare email address from a `"Name <email@example.com>"` string, or returns the
/// input unchanged if it carries no angle brackets.
public func extractEmail(_ from: String?) -> String {
    guard let from else { return "" }
    if let open = from.firstIndex(of: "<"), let close = from.firstIndex(of: ">"), open < close {
        return String(from[from.index(after: open)..<close])
    }
    return from
}

/// How a mail participant is named in a sentence: the display name of `"Name" <address>`, else the
/// bare address, never the header's raw form with quotes and angle brackets.
public func participantShown(_ address: String?) -> String {
    guard let address = address?.trimmingCharacters(in: .whitespaces), !address.isEmpty else { return "" }
    let email = extractEmail(address).trimmingCharacters(in: .whitespaces)
    guard email != address, let open = address.firstIndex(of: "<") else { return address }
    let name = address[..<open].trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
    return name.isEmpty || name.contains("@") ? email : name
}

/// Whether two mail participants are the same address, whatever names and case they carry.
public func sameAddress(_ first: String?, _ second: String?) -> Bool {
    guard let first, let second else { return false }
    return extractEmail(first).trimmingCharacters(in: .whitespaces).lowercased()
        == extractEmail(second).trimmingCharacters(in: .whitespaces).lowercased()
}

/// The envelope sender worth showing beside a From header: `nil` when it is missing or is the From
/// address itself, since then it says nothing the From address does not.
public func distinctEnvelopeSender(_ envelopeSender: String?, from: String?) -> String? {
    guard let envelopeSender, !envelopeSender.isEmpty else { return nil }
    return envelopeSender.lowercased() == extractEmail(from).lowercased() ? nil : envelopeSender
}

/// Words that stand before a name without being part of it: "Dr. Petra Weber" is Petra Weber.
public let nameTitleWords: Set<String> = ["dr.", "dr", "prof.", "prof", "mr.", "mr", "mrs.", "mrs", "ms.", "ms"]

/// 1-2 letter initials from a name — the first and last word's first letter for a multi-word
/// name, or the first two characters otherwise. A title before the name is skipped, and only
/// words that start with a letter count: a name that is a phone number has no initials (`""`).
public func getInitials(_ name: String) -> String {
    let words = name.trimmingCharacters(in: .whitespaces).split(separator: " ").filter { $0.first?.isLetter == true }
    let named = words.filter { !nameTitleWords.contains($0.lowercased()) }
    let parts = named.isEmpty ? words : named
    if parts.count >= 2, let first = parts.first?.first, let last = parts.last?.first {
        return String([first, last]).uppercased()
    }
    return parts.first.map { String($0.prefix(2)).uppercased() } ?? ""
}

/// The name the server knows for the recipient at `index` of a row's `to_addrs`; `nil` where it has none.
public func recipientShownName(_ address: String, names: [String?]?, at index: Int) -> String? {
    guard let names, index < names.count, let name = names[index], !name.isEmpty else { return nil }
    return name
}

/// A recipient line for a search result row: full addresses (never just display names, which
/// are ambiguous the moment two of the reader's own addresses share one), joined and truncated
/// to a small fixed count with a "+N more" tail. `nil` for a genuinely to-less message.
public func formatRecipientList(_ addrs: [String]?, maxShown: Int = 3, names: [String?]? = nil) -> String? {
    guard let addrs, !addrs.isEmpty else { return nil }
    let emails = addrs.enumerated().map { index, address in
        recipientShownName(address, names: names, at: index) ?? extractEmail(address)
    }
    if emails.count <= maxShown { return emails.joined(separator: ", ") }
    return emails.prefix(maxShown).joined(separator: ", ") + " +\(emails.count - maxShown) more"
}

/// Parses a comma/semicolon-separated address field into a list. Does not validate each address
/// — a caller turning free text into recipients checks each with `isValidEmail` before sending,
/// since a send that never leaves reports its failure much later than the field it was typed into.
public func parseAddressList(_ value: String) -> [String] {
    value.split(whereSeparator: { $0 == "," || $0 == ";" })
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
}

/// A permissive shape check — one `@` with something on each side, no whitespace — not full RFC
/// 5322 validation. Good enough to catch a plain word typed and committed by mistake.
public func isValidEmail(_ address: String) -> Bool {
    address.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil
}

/// A stable colour for an initials avatar, derived from the identity it represents (an email
/// address where one is available, a display name otherwise) — the same sender always lands on
/// the same colour. Returns a hex string rather than a platform colour type, since this package
/// also builds on Linux; `Theme/MVPalette.swift` (guarded by `canImport(SwiftUI)`) turns it into
/// a `Color`.
public func avatarColorHex(for identity: String) -> String {
    MVAvatarPalette.colors[djb2(identity) % MVAvatarPalette.colors.count]
}

/// The ink of an initials avatar's letters: a dark tone of the avatar's own hue on its pale fill
/// in light mode, a light tone in dark mode, darkened (or lightened) only as far as it takes to
/// read at 4.5:1 against the fill. The fill is the hue at `fillOpacity` over the page, measured
/// over the page an avatar sits on that is closest to the ink (the grouped grey in light mode,
/// the raised grey in dark), so it holds on every page.
public func avatarInkHex(for identity: String, dark: Bool) -> String {
    let hue = MVAvatarPalette.rgb(avatarColorHex(for: identity))
    let page = MVAvatarPalette.rgb(dark ? "#2c2c2e" : "#f2f2f7")
    let fill = zip(hue, page).map { $0 * MVAvatarPalette.fillOpacity + $1 * (1 - MVAvatarPalette.fillOpacity) }
    let toward: [Double] = dark ? [1, 1, 1] : [0, 0, 0]
    var ink = hue
    var step = 0.0
    // Measured as the hex it is written as, so rounding never takes it under the ratio.
    while MVAvatarPalette.contrast(MVAvatarPalette.rgb(MVAvatarPalette.hex(ink)), fill) < 4.5, step < 1 {
        step += 0.05
        ink = zip(hue, toward).map { $0 * (1 - step) + $1 * step }
    }
    return MVAvatarPalette.hex(ink)
}

public enum MVAvatarPalette {
    /// How much of the hue the pale fill under the initials carries.
    public static let fillOpacity = 0.2

    static func rgb(_ hex: String) -> [Double] {
        let value = Int(hex.dropFirst(), radix: 16) ?? 0
        return [(value >> 16) & 0xff, (value >> 8) & 0xff, value & 0xff].map { Double($0) / 255 }
    }

    static func hex(_ rgb: [Double]) -> String {
        "#" + rgb.map { String(format: "%02x", Int(($0 * 255).rounded())) }.joined()
    }

    /// WCAG relative luminance.
    static func luminance(_ rgb: [Double]) -> Double {
        let linear = rgb.map { $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }

    static func contrast(_ a: [Double], _ b: [Double]) -> Double {
        let (l1, l2) = (luminance(a), luminance(b))
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    static let colors = [
        "#3b82f6", "#22c55e", "#f97316", "#a855f7", "#ec4899", "#14b8a6",
        "#eab308", "#ef4444", "#6366f1", "#84cc16", "#06b6d4", "#f43f5e",
    ]
}

private func djb2(_ value: String) -> Int {
    var hash: Int32 = 5381
    for scalar in value.unicodeScalars {
        hash = 33 &* hash &+ Int32(scalar.value)
    }
    return abs(Int(hash))
}
