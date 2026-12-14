import XCTest

@testable import MailVerdictKit

/// What `ContractTests` cannot see of the assistant's shapes: the item union (an answer, not a
/// named schema), the event payloads (in `sse-payloads.json`, not the OpenAPI document), the three
/// requests that carry a secret (encode-only, never `ContractModel`), and the rules that keep an
/// older app working as the contract grows.
final class AssistantContractTests: XCTestCase {

    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/api-contract")

    nonisolated(unsafe) private static let openapi: [String: Any] = load("openapi.json")
    nonisolated(unsafe) private static let payloads: [String: Any] = load("sse-payloads.json")

    private static func load(_ name: String) -> [String: Any] {
        let url = fixtures.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { fatalError("could not read \(url.path) — run Tooling/sync-contract.sh") }
        return object
    }

    private static var schemas: [String: [String: Any]] {
        (openapi["components"] as? [String: Any])?["schemas"] as? [String: [String: Any]] ?? [:]
    }

    private static func properties(_ schema: [String: Any]?) -> Set<String> {
        Set(((schema?["properties"] as? [String: Any]) ?? [:]).keys)
    }

    // MARK: - Items

    /// The kinds the server's answer route can return, read off its discriminator.
    private static var snapshotKinds: [String: String] {
        let paths = openapi["paths"] as? [String: Any]
        let answer = (paths?["/assistant/chats/{chat_id}/items/{item_id}/answer"] as? [String: Any])?["post"]
        let schema =
            ((((answer as? [String: Any])?["responses"] as? [String: Any])?["200"] as? [String: Any])?["content"]
            as? [String: Any])?["application/json"] as? [String: Any]
        let mapping = ((schema?["schema"] as? [String: Any])?["discriminator"] as? [String: Any])?["mapping"]
        return (mapping as? [String: String] ?? [:]).mapValues { String($0.split(separator: "/").last ?? "") }
    }

    func testTheAppKnowsExactlyTheItemKindsOfTheSnapshot() {
        XCTAssertFalse(Self.snapshotKinds.isEmpty)
        XCTAssertEqual(Set(Self.snapshotKinds.keys), AssistantItem.knownKinds)
    }

    /// Each kind's schema, filled with its required fields only, decodes as that kind and not as
    /// the fallback: a field the app requires that the server may omit would show here.
    func testEveryKindDecodesItsMinimalInstanceAsItself() throws {
        for (kind, schemaName) in Self.snapshotKinds {
            var instance = minimalInstance(schemaName)
            instance["kind"] = kind
            let data = try JSONSerialization.data(withJSONObject: instance)
            let item = try JSONDecoder.mvDefault.decode(AssistantItem.self, from: data)
            if case .unknown = item.content {
                XCTFail("\(kind) decoded as the fallback: \(instance)")
            }
        }
    }

    func testAnUnknownKindDecodesToItsFallbackText() throws {
        let item = try AssistantFixtures.decodeItem(
            AssistantFixtures.item(
                "calendar_poll", id: 1, seq: 1, version: 1, fallback: "A poll with 3 options",
                body: #""options":[1,2,3]"#))
        XCTAssertEqual(item.content, .unknown)
        XCTAssertEqual(item.base.fallbackText, "A poll with 3 options")
    }

    func testAKnownKindWhoseBodyDoesNotDecodeFallsBackInsteadOfFailing() throws {
        let item = try AssistantFixtures.decodeItem(
            AssistantFixtures.item("receipt", id: 1, seq: 1, version: 1, fallback: "Moved 2 mails", body: ""))
        XCTAssertEqual(item.content, .unknown)
        XCTAssertEqual(item.base.fallbackText, "Moved 2 mails")

        let page = try JSONDecoder.mvDefault.decode(
            ItemsPage.self,
            from: Data(
                AssistantFixtures.page(
                    [
                        AssistantFixtures.item("receipt", id: 1, seq: 1, version: 1, body: ""),
                        AssistantFixtures.text(id: 2, seq: 2, version: 2),
                    ], version: 2
                ).utf8))
        XCTAssertEqual(page.items.count, 2, "one malformed item never takes the page down")
    }

    func testValuesTheAppDoesNotKnowDecodeAndDrawAsNeutral() throws {
        let item = try AssistantFixtures.decodeItem(
            AssistantFixtures.item(
                "confirmation", id: 1, seq: 1, version: 1,
                body: #"""
                    "state":"snoozed","title":"T","rows":[{"id":"\#(AssistantFixtures.uuid(5))","sentence":"S",
                    "outcome":"postponed","chips":[{"kind":"hologram","id":"x","label":"Thing"}]}],
                    "warnings":[{"code":"brand_new","level":"severe","text":"Careful"}],
                    "actions":[{"id":"approve","label":"Do it","style":"glowing"}]
                    """#))
        guard case .confirmation(let confirmation) = item.content else { return XCTFail("\(item.content)") }
        XCTAssertEqual(confirmation.state.rawValue, "snoozed")
        XCTAssertEqual(confirmation.warnings.first?.level.rawValue, "severe")
        XCTAssertFalse(AssistantPresentation.hasDanger(confirmation.warnings))
        let chip = try XCTUnwrap(confirmation.rows.first?.chips.first)
        XCTAssertEqual(chip.label, "Thing")
        XCTAssertEqual(AssistantChipTarget(chip), .inert)
        XCTAssertEqual(AssistantSymbols.chip(chip.kind), AssistantSymbols.chip(.neutral))
    }

    // MARK: - Events

    func testTheEventPayloadsMatchTheSnapshot() throws {
        let events = try XCTUnwrap(Self.payloads["events"] as? [String: [String: String]])
        let defs = try XCTUnwrap(Self.payloads["$defs"] as? [String: [String: Any]])
        let mirrored: [String: [String]] = [
            "assistant.chat": AssistantEventPayload.Chat.CodingKeys.allCases.map(\.rawValue),
            "assistant.chat_deleted": AssistantEventPayload.ChatDeleted.CodingKeys.allCases.map(\.rawValue),
            "assistant.item": AssistantEventPayload.Item.CodingKeys.allCases.map(\.rawValue),
            "assistant.secrets": AssistantEventPayload.Secrets.CodingKeys.allCases.map(\.rawValue),
            "assistant.notes": AssistantEventPayload.Notes.CodingKeys.allCases.map(\.rawValue),
        ]
        XCTAssertEqual(Set(events.keys), Set(mirrored.keys))
        for (name, ref) in events {
            let schema = defs[String(ref["$ref"]?.split(separator: "/").last ?? "")]
            let keys = Set(mirrored[name] ?? [])
            XCTAssertEqual(Self.properties(schema), keys, name)
            XCTAssertTrue(Set(schema?["required"] as? [String] ?? []).isSubset(of: keys), name)
        }
        for name in events.keys {
            XCTAssertNotNil(SSEEventName(rawValue: name), "\(name) is not an event name the app knows")
        }
    }

    // MARK: - The requests that carry a secret

    func testTheSecretCarryingRequestsSendExactlyTheirSchemasFields() throws {
        XCTAssertEqual(
            Set(ChatCreateRequest.CodingKeys.allCases.map(\.stringValue)),
            Self.properties(Self.schemas["ChatCreateRequest"]))
        let input =
            try JSONSerialization.jsonObject(
                with: JSONEncoder.mvDefault.encode(SecretInput(name: "password", value: "s3cret"))) as? [String: Any]
        XCTAssertEqual(Set(input?.keys ?? [:].keys), Self.properties(Self.schemas["SecretInput"]))
        let set =
            try JSONSerialization.jsonObject(
                with: JSONEncoder.mvDefault.encode(SecretSetRequest(value: "s3cret"))) as? [String: Any]
        XCTAssertEqual(Set(set?.keys ?? [:].keys), Self.properties(Self.schemas["SecretSetRequest"]))
        XCTAssertEqual(set?["value"] as? String, "s3cret")
    }

    func testTheOwnKeyRequestSendsExactlyItsSchemasFieldAndPrintsNoValue() throws {
        let sentinel = "zq-7f3a-SENTINEL"
        let update = AssistantKeyUpdate(key: sentinel)
        XCTAssertEqual(
            Set(AssistantKeyUpdate.CodingKeys.allCases.map(\.stringValue)),
            Self.properties(Self.schemas["AssistantKeyUpdate"]))
        XCTAssertEqual(
            AssistantKeyUpdate.maxLength,
            Self.schemas["AssistantKeyUpdate"]?["properties"].flatMap {
                (($0 as? [String: Any])?["key"] as? [String: Any])?["maxLength"] as? Int
            })
        for described in [String(describing: update), String(reflecting: update), "\(update)"] {
            XCTAssertFalse(described.contains(sentinel), described)
        }
        let body = String(decoding: try JSONEncoder.mvDefault.encode(update), as: UTF8.self)
        XCTAssertTrue(body.contains(sentinel))
    }

    func testASecretsValueAppearsInItsRequestBodyAndInNoDescription() throws {
        let sentinel = "zq-7f3a-SENTINEL"
        let input = SecretInput(name: "password", value: sentinel)
        let set = SecretSetRequest(value: sentinel)
        let request = ChatCreateRequest(
            starter: .blank, text: "Set up a@example.com", secrets: [input], timezone: nil, clientId: nil)
        for described in [
            String(describing: input), String(reflecting: input), "\(input)", String(describing: set),
            String(reflecting: set), String(describing: request), String(reflecting: request),
            String(describing: Mirror(reflecting: request).children.map(\.value)),
        ] {
            XCTAssertFalse(described.contains(sentinel), described)
        }
        let body = String(decoding: try JSONEncoder.mvDefault.encode(request), as: UTF8.self)
        XCTAssertTrue(body.contains(sentinel))
    }

    // MARK: - Minimal instances

    private func minimalInstance(_ name: String) -> [String: Any] {
        guard let schema = Self.schemas[name] else { return [:] }
        let required = (schema["required"] as? [String]) ?? []
        let properties = (schema["properties"] as? [String: Any]) ?? [:]
        var instance: [String: Any] = [:]
        for key in required {
            guard let property = properties[key] as? [String: Any] else { continue }
            instance[key] = value(property)
        }
        return instance
    }

    private func value(_ schema: [String: Any]) -> Any {
        if let ref = schema["$ref"] as? String, let name = ref.split(separator: "/").last {
            return minimalInstance(String(name))
        }
        if let anyOf = schema["anyOf"] as? [[String: Any]] {
            if anyOf.contains(where: { ($0["type"] as? String) == "null" }) { return NSNull() }
            return value(anyOf.first ?? [:])
        }
        if let values = schema["enum"] as? [Any], let first = values.first { return first }
        switch schema["type"] as? String {
        case "string":
            switch schema["format"] as? String {
            case "uuid": return "00000000-0000-0000-0000-000000000000"
            case "date-time": return "2024-01-01T00:00:00+00:00"
            default: return "x"
            }
        case "integer", "number": return 0
        case "boolean": return false
        case "array": return []
        case "object": return [String: Any]()
        default: return NSNull()
        }
    }
}

/// The fixture chat a fixture-mode run draws: if it stops decoding, the screenshot shows an error
/// or fallbacks instead of the cards it is meant to show.
final class AssistantFixtureCorpusTests: XCTestCase {
    func testTheFixtureChatHoldsEveryKindAndOneUnknown() throws {
        let page = try JSONDecoder.mvDefault.decode(ItemsPage.self, from: Data(AssistantFixtureCorpus.itemsPage.utf8))
        let known = page.items.filter { $0.content != .unknown }.compactMap(\.base.kind)
        XCTAssertEqual(Set(known), AssistantItem.knownKinds)
        XCTAssertEqual(page.items.filter { $0.content == .unknown }.map(\.base.kind), ["calendar_poll"])
        _ = try JSONDecoder.mvDefault.decode(ChatList.self, from: Data(AssistantFixtureCorpus.chatList.utf8))
        _ = try JSONDecoder.mvDefault.decode(ChatDetail.self, from: Data(AssistantFixtureCorpus.chatDetail.utf8))
        _ = try JSONDecoder.mvDefault.decode(AssistantState.self, from: Data(AssistantFixtureCorpus.state.utf8))
        _ = try JSONDecoder.mvDefault.decode(ContactResponse.self, from: Data(AssistantFixtureCorpus.contact.utf8))
        let settings = try JSONDecoder.mvDefault.decode(
            AssistantUserSettings.self, from: Data(AssistantFixtureCorpus.settings.utf8))
        XCTAssertTrue(settings.providerNoticeAcknowledged)
    }
}
