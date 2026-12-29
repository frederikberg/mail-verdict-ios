import Foundation

/// An address the server sends mail to for AI features, and what the person said to it.
public struct AiProvider: ContractModel, Codable, Sendable, Equatable, Identifiable {
    public static let schemaName = "AiProviderOut"
    public enum ContractKeys: String, CodingKey, CaseIterable { case address, name, purposes, agreed }
    public typealias CodingKeys = ContractKeys

    public let address: String
    /// The company behind the address, `nil` where it is no known one.
    public let name: String?
    /// `spam`, `search`, `orders`, `assistant`, or one this app does not know.
    public let purposes: [String]
    /// `nil` until the person has answered.
    public let agreed: Bool?

    public var id: String { address }
    public var label: String { name ?? address }

    public init(address: String, name: String?, purposes: [String], agreed: Bool? = nil) {
        self.address = address
        self.name = name
        self.purposes = purposes
        self.agreed = agreed
    }
}

/// How the question about an AI provider is put, wherever it is asked; the same words on the web.
public enum MVAiProviderWords {
    private static let purposes = [
        "spam": "the spam check", "search": "search by meaning", "orders": "collecting your orders",
        "assistant": "the assistant",
    ]

    /// "a", "a and b", "a, b and c".
    static func listed(_ parts: [String]) -> String {
        guard let last = parts.last, parts.count > 1 else { return parts.first ?? "" }
        return "\(parts.dropLast().joined(separator: ", ")) and \(last)"
    }

    public static func purposesText(_ names: [String]) -> String {
        listed(names.map { purposes[$0] ?? "other AI features" })
    }

    /// "OpenAI for the spam check and search by meaning, and Anthropic for the assistant"
    public static func usesText(_ providers: [AiProvider]) -> String {
        let uses = providers.map { "\($0.label) for \(purposesText($0.purposes))" }
        // A list inside a list needs the comma to be read.
        return uses.count == 2 ? uses.joined(separator: ", and ") : listed(uses)
    }

    public static func questionText(_ providers: [AiProvider]) -> String {
        "This server uses \(usesText(providers)). May your mail be sent there for that?"
    }

    /// What the page about the operator says of AI providers, or `nil` while no mail goes to one and none
    /// waits for an answer.
    public static func operatorLine(_ providers: [AiProvider]) -> String? {
        let agreed = providers.filter { $0.agreed == true }
        if !agreed.isEmpty { return "Your mail also goes to \(usesText(agreed)), as you agreed." }
        guard providers.contains(where: { $0.agreed == nil }) else { return nil }
        return "Once you have agreed, the text of your mail also goes to the AI provider the operator chose, whenever "
            + "MailVerdict sorts, searches or answers with AI."
    }

    public static let untilThen = "Until you say yes, your mail works without it."
}
