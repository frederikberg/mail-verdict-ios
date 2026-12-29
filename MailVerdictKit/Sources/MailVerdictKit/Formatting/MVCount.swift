import Foundation

/// A number with its noun, one of them or many.
public enum MVCount {
    public static func messages(_ count: Int) -> String { of(count, "message") }
    public static func of(_ count: Int, _ noun: String) -> String { "\(count) \(noun)\(count == 1 ? "" : "s")" }
}
