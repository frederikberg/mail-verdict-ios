import XCTest

@testable import MailVerdictKit

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// The questions that carry a person's words, addresses or names: none of them may stand in an address,
/// and each body has to be one the server reads.
final class QuestionsInBodiesTests: XCTestCase {

    override func tearDown() {
        MVStubURLProtocol.reset()
        super.tearDown()
    }

    private func client() throws -> MVApiClient {
        MVApiClient(
            requestFactory: try MVRequestFactory(
                baseURL: "https://mail.example.com", deviceName: "Test iPhone", authProvider: { .none }),
            urlSession: MVStubURLProtocol.makeSession(), readRetry: MVReadRetryPolicy(delays: [0.01]))
    }

    private static let secret = "secret-word"

    /// Every such call, each given `secret` wherever it takes words.
    private func askEverything(_ api: MVApiClient) async {
        let word = Self.secret
        let id = UUID()
        let now = Date()
        let zone = TimeZone(identifier: "Europe/Berlin")!
        _ = try? await api.search(
            query: word, accountId: id, folderIds: [id], fields: [.subject], receivedAfter: now, receivedBefore: now,
            isSeen: true, before: id)
        _ = try? await api.semanticSearch(
            query: word, accountId: id, folderIds: [id], receivedAfter: now, receivedBefore: now)
        _ = try? await api.listContacts(addressbookId: id, query: word, group: word, limit: 5, cursor: word)
        _ = try? await api.searchContacts(query: word, includeRecent: true)
        _ = try? await api.resolveContact(email: word)
        _ = try? await api.searchEvents(query: word, cursor: word, limit: 5, timeZone: zone)
        _ = try? await api.searchEvents(attendees: [word], limit: 5, timeZone: zone)
        _ = try? await api.listOrders(query: word, before: id)
        _ = try? await api.listChats(query: word, cursor: word)
        _ = try? await api.listUnifiedMessages(
            viewName: word, isSeen: false, since: now, before: id, after: id, around: id)
        _ = try? await api.setChatSecret(chatId: id, name: word, value: "v")
        _ = try? await api.removeChatSecret(chatId: id, name: word)
    }

    func testNoAddressCarriesThePersonsWordsAndEveryBodyIsOneTheServerReads() async throws {
        MVStubURLProtocol.stub = MVOidcFixtures.jsonError(status: 400, detail: "not answered here")
        await askEverything(try client())
        let requests = MVStubURLProtocol.capturedRequests
        XCTAssertEqual(requests.count, 12)

        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/api-contract/openapi.json")
        let document = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let paths = try XCTUnwrap(document["paths"] as? [String: [String: Any]])
        let schemas = try XCTUnwrap((document["components"] as? [String: Any])?["schemas"] as? [String: [String: Any]])
        for request in requests {
            let address = try XCTUnwrap(request.url)
            XCTAssertFalse(address.absoluteString.contains(Self.secret), address.absoluteString)
            let path = address.path.replacingOccurrences(of: "/api/", with: "/")
                .replacingOccurrences(of: "[0-9a-fA-F-]{36}", with: "{chat_id}", options: .regularExpression)
            let method = try XCTUnwrap(request.httpMethod).lowercased()
            let operation = try XCTUnwrap(paths[path]?[method] as? [String: Any], "\(method) \(path)")
            let content = (operation["requestBody"] as? [String: Any])?["content"] as? [String: [String: Any]]
            let body = try XCTUnwrap(content?["application/json"]?["schema"] as? [String: Any], path)
            let references =
                [body["$ref"] as? String] + ((body["anyOf"] as? [[String: Any]]) ?? []).map { $0["$ref"] as? String }
                + ((body["allOf"] as? [[String: Any]]) ?? []).map { $0["$ref"] as? String }
            let name = try XCTUnwrap(references.compactMap { $0 }.first?.split(separator: "/").last, path)
            let schema = try XCTUnwrap(schemas[String(name)])
            let sent = Set(UnlockRig.body(request).keys)
            XCTAssertFalse(sent.isEmpty, path)
            XCTAssertTrue(
                sent.isSubset(of: Set((schema["properties"] as? [String: Any] ?? [:]).keys)), "\(path): \(sent)")
            XCTAssertTrue(Set(schema["required"] as? [String] ?? []).isSubset(of: sent), path)
        }
    }

    /// Sent as a POST, a search would have stopped being asked again over a bad connection.
    func testAQuestionInABodyIsAskedAgainLikeAnyRead() async throws {
        let empty = MVOidcFixtures.ok(#"{"results":[],"has_more":false,"next_cursor":null,"query":"x","total":0}"#)
        MVStubURLProtocol.queue = [
            .init(statusCode: 502, headers: [:], body: Data()), empty,
            .init(statusCode: 502, headers: [:], body: Data()), empty,
        ]
        _ = try await client().search(query: "xx", accountId: nil, folderIds: nil, fields: nil)
        XCTAssertEqual(MVStubURLProtocol.capturedRequests.count, 2)
        do {
            try await client().removeChatSecret(chatId: UUID(), name: "a")
            XCTFail("a write was sent again")
        } catch {}
        XCTAssertEqual(MVStubURLProtocol.capturedRequests.count, 3)
    }

    /// While the server is locked a screen shows its saved copy after a moment, not after the unlocking.
    func testAQuestionInABodyDoesNotWaitForASlowUnlocking() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.unlocks()
        MVStubURLProtocol.stubsByPath["/api/unlock"]?.delay = 4
        MVStubURLProtocol.stubsByPath["/api/orders/list"] = UnlockRig.locked
        let began = Date()
        do {
            _ = try await rig.api.listOrders()
            XCTFail("answered")
        } catch { XCTAssertTrue(error.mvIsServerUnreachable) }
        XCTAssertLessThan(Date().timeIntervalSince(began), 3)
        await waitUntil({ rig.events.all == ["locked", "unlocked"] }, timeout: 10)
    }
}
