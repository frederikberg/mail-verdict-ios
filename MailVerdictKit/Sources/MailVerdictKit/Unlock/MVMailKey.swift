import Foundation

#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif

/// The 25 characters a person keeps: 24 of Crockford's base32 and a check character. Read here before
/// anything is sent, so a typing mistake is told apart from a key that is not the right one.
public struct MVMailKey: Sendable, Equatable {
    /// In five groups, the way it is shown and saved.
    public let text: String
    /// Without the dashes: what the QR code holds.
    public var compact: String { text.replacingOccurrences(of: "-", with: "") }

    public enum Problem: Error, Equatable, Sendable {
        case empty
        case wrongLength(Int)
        case mistyped

        public var message: String {
            switch self {
            case .empty: return ""
            case .wrongLength(let count):
                return count < MVMailKey.length
                    ? "A Mail Key has 25 characters. \(MVMailKey.length - count) are missing."
                    : "A Mail Key has 25 characters. This has \(count)."
            case .mistyped: return "This is not quite a Mail Key. Compare it with the one you saved."
            }
        }
    }

    static let length = 25
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    /// Letters the alphabet leaves out, read as the digit they are mistaken for.
    private static let lookalikes: [Character: Character] = ["O": "0", "I": "1", "L": "1"]

    /// Any case, with or without dashes and spaces.
    public init(typed: String) throws(Problem) {
        let plain = typed.uppercased().filter { !$0.isWhitespace && $0 != "-" }.map { Self.lookalikes[$0] ?? $0 }
        guard !plain.isEmpty else { throw .empty }
        guard plain.count == Self.length else { throw .wrongLength(plain.count) }
        let values = plain.compactMap { Self.alphabet.firstIndex(of: $0) }
        guard values.count == plain.count else { throw .mistyped }
        var bytes: [UInt8] = []
        var buffer = 0
        var bits = 0
        for value in values.dropLast() {
            buffer = (buffer << 5 | value) & 0xFFF
            bits += 5
            if bits >= 8 {
                bits -= 8
                bytes.append(UInt8(buffer >> bits & 0xFF))
            }
        }
        let check = SHA256.hash(data: Data(bytes)).first { _ in true }! & 31
        guard Int(check) == values.last else { throw .mistyped }
        text = stride(from: 0, to: Self.length, by: 5).map { String(plain[$0..<$0 + 5]) }.joined(separator: "-")
    }
}
