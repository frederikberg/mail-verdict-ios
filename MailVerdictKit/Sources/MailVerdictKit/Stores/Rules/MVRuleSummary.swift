import Foundation

/// A piece of a sentence; `strong` marks what the rule is about.
public struct MVRulePart: Equatable, Sendable {
    public let text: String
    public let strong: Bool

    public init(_ text: String, strong: Bool = false) {
        self.text = text
        self.strong = strong
    }
}

/// One rule as a sentence: what it matches, what it does, and the two facts worth a badge.
public struct MVRuleSummary: Equatable, Sendable {
    /// The condition, such as "sender is a@b.c and subject contains sale".
    public let whenParts: [MVRulePart]
    /// What happens, such as "move to Newsletter, mark read"; empty for the built-in steps.
    public let thenParts: [MVRulePart]
    /// A matching mail ends the list for it.
    public let stop: Bool
    /// The rule removes mail from the server for good.
    public let permanent: Bool

    /// The rule as plain text, for filtering and accessible names.
    public var plain: String {
        let condition = whenParts.map(\.text).joined()
        let action = thenParts.map(\.text).joined()
        return action.isEmpty ? condition : "\(condition) → \(action)"
    }
}

/// What a rule is listed under.
public enum MVRuleGroup: String, CaseIterable, Sendable {
    case spam, filing, forwarding, orders, other

    public var label: String {
        switch self {
        case .spam: return "Spam"
        case .filing: return "Filing"
        case .forwarding: return "Forwarding"
        case .orders: return "Orders & tickets"
        case .other: return "Other"
        }
    }
}

/// Looks up a folder's display name by id; nil when unknown.
public typealias MVFolderNameLookup = @Sendable (String) -> String?

/// One sentence per rule, and the group a rule is listed under.
///
/// The vocabulary is the closed set the server evaluates. A key this file does not know is shown
/// by its own name, never dropped, so a rule written by hand or by a newer server still reads as
/// something. A condition or effect object holds one key; if it holds several, the first in
/// alphabetical order is the one described.
public enum MVRuleSummaries {
    public static let classifySentence =
        "Reads every incoming mail with the administrator's model and decides whether it is spam"
    public static let ordersSentence =
        "Bundles orders and tickets found in mail into the Orders list, for accounts with that switched on"

    private static let maxWhenCharacters = 90
    private static let kib = 1024.0
    private static let mib = 1024.0 * 1024.0

    private static let specialUseLabel = [
        "inbox": "Inbox", "junk": "Junk", "trash": "Trash", "archive": "Archive", "sent": "Sent",
        "drafts": "Drafts",
    ]

    public static func describe(
        _ stage: StageOut, folderName: MVFolderNameLookup = { _ in nil }
    ) -> MVRuleSummary {
        switch stage.type {
        case "classify":
            return MVRuleSummary(
                whenParts: [t(classifySentence)], thenParts: [], stop: stage.halt, permanent: false)
        case "orders":
            return MVRuleSummary(
                whenParts: [t(ordersSentence)], thenParts: [], stop: stage.halt, permanent: false)
        case "match":
            let effects = effectsOf(stage).flatMap { describeEffect($0, folderName: folderName) }
            return MVRuleSummary(
                whenParts: describeWhen(stage.config["when"]),
                thenParts: effects.isEmpty ? [t("do nothing")] : joinParts(effects, separator: ", "),
                stop: stage.halt, permanent: hasEffect(stage, "expunge"))
        default:
            return MVRuleSummary(
                whenParts: [t("A “\(stage.type)” step")], thenParts: [], stop: stage.halt, permanent: false)
        }
    }

    public static func group(_ stage: StageOut) -> MVRuleGroup {
        if stage.type == "classify" { return .spam }
        if stage.type == "orders" { return .orders }
        if stage.type != "match" { return .other }
        if hasEffect(stage, "webhook") { return .forwarding }
        if usesCondition(stage.config["when"], key: "verdict_is") { return .spam }
        return .filing
    }

    /// A stage the rule editor does not cover: the built-in spam and orders steps.
    public static func isFixed(_ stage: StageOut) -> Bool {
        stage.type == "classify" || stage.type == "orders"
    }

    /// Whether a condition tree anywhere uses the given leaf key.
    public static func usesCondition(_ condition: MVAnyJSON?, key: String) -> Bool {
        guard case .object(let object)? = condition else { return false }
        if case .array(let items)? = object["all"] { return items.contains { usesCondition($0, key: key) } }
        if case .array(let items)? = object["any"] { return items.contains { usesCondition($0, key: key) } }
        if let negated = object["not"] { return usesCondition(negated, key: key) }
        return object[key] != nil
    }

    // MARK: - Sentences

    private static func t(_ text: String) -> MVRulePart { MVRulePart(text) }
    private static func s(_ text: String) -> MVRulePart { MVRulePart(text, strong: true) }

    private static func joinParts(_ groups: [[MVRulePart]], separator: String) -> [MVRulePart] {
        var result: [MVRulePart] = []
        for (index, group) in groups.enumerated() {
            if index > 0 { result.append(t(separator)) }
            result += group
        }
        return result
    }

    private static func formatBytes(_ bytes: Double) -> String {
        if bytes >= mib {
            let megabytes = bytes / mib
            if megabytes == megabytes.rounded(.down) { return "\(Int(megabytes)) MB" }
            return String(format: "%.1f MB", locale: Locale(identifier: "en_US_POSIX"), megabytes)
        }
        if bytes >= kib { return "\(Int((bytes / kib).rounded())) KB" }
        return "\(Int(bytes)) B"
    }

    /// A leaf value the way a person would read it: a string as itself, anything else as its JSON.
    private static func textOf(_ value: MVAnyJSON?) -> String {
        switch value {
        case .string(let text)?: return text
        case nil, .null?: return "null"
        case .bool(let flag)?: return flag ? "true" : "false"
        case .number(let number)?: return numberText(number)
        case .object?, .array?:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        }
    }

    private static func numberText(_ number: Double) -> String {
        number == number.rounded() && abs(number) < 1e15 ? String(Int(number)) : String(number)
    }

    private static func field(_ value: MVAnyJSON?, _ name: String) -> String {
        guard case .object(let object)? = value, let inner = object[name] else { return "" }
        if case .null = inner { return "" }
        return textOf(inner)
    }

    private static func leafCondition(key: String, value: MVAnyJSON?) -> [MVRulePart] {
        let text = textOf(value)
        switch key {
        case "sender_match":
            return text.contains("@") ? [t("sender is "), s(text)] : [t("sender domain "), s(text)]
        case "sender_domain": return [t("sender domain "), s(text)]
        case "subject_contains": return [t("subject contains "), s(text)]
        case "subject_matches": return [t("subject matches "), s("/\(text)/")]
        case "body_contains": return [t("body contains "), s(text)]
        case "body_matches": return [t("body matches "), s("/\(text)/")]
        case "header_match":
            return [t("header "), s(field(value, "field")), t(" matches "), s("/\(field(value, "pattern"))/")]
        case "header_exists": return [t("header "), s(text), t(" exists")]
        case "size_gt": return [t("larger than "), s(sizeText(value, fallback: text))]
        case "size_lt": return [t("smaller than "), s(sizeText(value, fallback: text))]
        case "has_attachment":
            if case .string(let kind)? = value, !kind.isEmpty {
                return [t("has a "), s(kind), t(" attachment")]
            }
            return [t("has an attachment")]
        case "folder_is": return [t("in "), s(text)]
        case "tag_is": return [t("tagged "), s(text)]
        case "verdict_is": return [t("classified as "), s(text == "spam" ? "spam" : "not spam")]
        default: return [s(key)]
        }
    }

    private static func sizeText(_ value: MVAnyJSON?, fallback: String) -> String {
        if case .number(let bytes)? = value { return formatBytes(bytes) }
        return fallback
    }

    private static func leafCount(_ condition: MVAnyJSON?) -> Int {
        guard case .object(let object)? = condition else { return 0 }
        if case .array(let items)? = object["all"] { return items.reduce(0) { $0 + leafCount($1) } }
        if case .array(let items)? = object["any"] { return items.reduce(0) { $0 + leafCount($1) } }
        if let negated = object["not"] { return leafCount(negated) }
        return object.isEmpty ? 0 : 1
    }

    private static func describeCondition(_ condition: MVAnyJSON?) -> [MVRulePart] {
        guard case .object(let object)? = condition, !object.isEmpty else { return [t("every mail")] }
        if case .array(let all)? = object["all"] {
            return all.isEmpty ? [t("every mail")] : joinParts(all.map { describeCondition($0) }, separator: " and ")
        }
        if case .array(let any)? = object["any"] {
            let items = any.map { describeCondition($0) }
            let shown = Array(items.prefix(2))
            let rest = items.count - shown.count
            return [t("any of: ")] + joinParts(shown, separator: ", ") + (rest > 0 ? [t(" (+\(rest))")] : [])
        }
        if let negated = object["not"] { return [t("not ")] + describeCondition(negated) }
        guard let key = object.keys.sorted().first else { return [t("every mail")] }
        return leafCondition(key: key, value: object[key])
    }

    /// The condition sentence, collapsed to a count when it would not fit a line.
    private static func describeWhen(_ condition: MVAnyJSON?) -> [MVRulePart] {
        let parts = describeCondition(condition)
        if parts.map(\.text).joined().count <= maxWhenCharacters { return parts }
        let count = leafCount(condition)
        var anyTop = false
        if case .object(let object)? = condition, case .array? = object["any"] { anyTop = true }
        return [t(anyTop ? "any of \(count) conditions" : "\(count) conditions")]
    }

    private static func describeMove(_ value: [String: MVAnyJSON], folderName: MVFolderNameLookup) -> [MVRulePart] {
        func string(_ key: String) -> String? {
            if case .string(let text)? = value[key] { return text }
            return nil
        }
        let name =
            string("folder_id").flatMap(folderName)
            ?? string("folder_name").flatMap { $0.isEmpty ? nil : $0 }
            ?? string("special_use").map { specialUseLabel[$0] ?? $0 }
        if let name { return [t("move to "), s(name)] }
        return [t("move to a folder")]
    }

    private static func describeEffect(_ effect: MVAnyJSON, folderName: MVFolderNameLookup) -> [[MVRulePart]] {
        guard case .object(let object) = effect, let kind = object.keys.sorted().first else { return [] }
        var value: [String: MVAnyJSON] = [:]
        if case .object(let inner)? = object[kind] { value = inner }
        switch kind {
        case "move": return [describeMove(value, folderName: folderName)]
        case "trash": return [[t("move to trash")]]
        case "expunge": return [[s("delete permanently")]]
        case "set_flags":
            var result: [[MVRulePart]] = []
            switch bool(value, "seen") {
            case true?: result.append([t("mark read")])
            case false?: result.append([t("mark unread")])
            case nil: break
            }
            switch bool(value, "flagged") {
            case true?: result.append([t("star")])
            case false?: result.append([t("remove star")])
            case nil: break
            }
            if bool(value, "answered") == true { result.append([t("mark answered")]) }
            if bool(value, "deleted") == true { result.append([t("flag as deleted")]) }
            return result
        case "keywords", "tag":
            let noun = kind == "tag" ? "tag" : "keyword"
            return strings(value, "add").map { [t("add \(noun) "), s($0)] }
                + strings(value, "remove").map { [t("remove \(noun) "), s($0)] }
        case "notify": return [[t("notify")]]
        case "webhook":
            var name = "a webhook"
            if let named = value["name"] {
                if case .null = named {} else { name = textOf(named) }
            }
            return [[t("send to "), s(name)]]
        case "record_verdict": return [[t("record verdict")]]
        case "enqueue_order": return [[t("queue for orders")]]
        default: return [[s(kind)]]
        }
    }

    private static func bool(_ object: [String: MVAnyJSON], _ key: String) -> Bool? {
        if case .bool(let flag)? = object[key] { return flag }
        return nil
    }

    private static func strings(_ object: [String: MVAnyJSON], _ key: String) -> [String] {
        guard case .array(let items)? = object[key] else { return [] }
        return items.map { textOfListItem($0) }
    }

    private static func textOfListItem(_ item: MVAnyJSON) -> String {
        if case .string(let text) = item { return text }
        return textOf(item)
    }

    private static func effectsOf(_ stage: StageOut) -> [MVAnyJSON] {
        if case .array(let effects)? = stage.config["effects"] { return effects }
        return []
    }

    private static func hasEffect(_ stage: StageOut, _ kind: String) -> Bool {
        effectsOf(stage).contains { effect in
            if case .object(let object) = effect { return object[kind] != nil }
            return false
        }
    }
}
