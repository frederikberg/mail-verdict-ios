import XCTest

@testable import MailVerdictKit

@MainActor
final class AiProvidersTests: XCTestCase {
    override func tearDown() async throws { MVStubURLProtocol.reset() }

    private static let path = "/api/me/ai-providers"
    private static func list(openAi: String, anthropic: String) -> String {
        """
        [{"address":"api.openai.com","name":"OpenAI","purposes":["spam","search"],"agreed":\(openAi)},
         {"address":"api.anthropic.com","name":"Anthropic","purposes":["assistant"],"agreed":\(anthropic)}]
        """
    }

    func testOneYesAnswersEveryOpenAddressAndNoOther() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.answer(Self.path, Self.list(openAi: "null", anthropic: "false"))
        let answered = MVCallLog()
        let store = MVAiProvidersStore(api: rig.api) { answered.record("answered") }
        await store.load()
        XCTAssertEqual(store.open.map(\.address), ["api.openai.com"])
        XCTAssertTrue(store.isOff("search"))
        XCTAssertEqual(store.refused(for: "assistant").map(\.label), ["Anthropic"])
        rig.answer(Self.path, Self.list(openAi: "true", anthropic: "false"))
        await store.answer(store.open, agreed: true)
        let put = try XCTUnwrap(UnlockRig.sent(Self.path).first { $0.httpMethod == "PUT" })
        XCTAssertEqual(UnlockRig.body(put)["answers"] as? [String: Bool], ["api.openai.com": true])
        XCTAssertTrue(store.open.isEmpty)
        XCTAssertFalse(store.isOff("search"))
        XCTAssertEqual(answered.all, ["answered"])
    }

    /// The provider changed while the question stood there: the yes was for another address.
    func testAnAnswerToAnAddressNoLongerInUseAsksAboutTheNewOne() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.answer(Self.path, Self.list(openAi: "null", anthropic: "true"))
        let store = MVAiProvidersStore(api: rig.api)
        await store.load()
        MVStubURLProtocol.answerNext(
            Self.path, with: [MVOidcFixtures.jsonError(status: 409, detail: "provider_changed")])
        rig.answer(Self.path, #"[{"address":"ai.example","name":null,"purposes":["spam"],"agreed":null}]"#)
        await store.answer(store.open, agreed: true)
        XCTAssertEqual(store.open.map(\.address), ["ai.example"])
        XCTAssertNotNil(store.problem)
    }

    func testNothingIsKnownBeforeTheServerSaid() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        let store = MVAiProvidersStore(api: rig.api)
        XCTAssertTrue(store.open.isEmpty)
        XCTAssertFalse(store.isOff("assistant"))
    }

    /// The page about the operator claims a flow of mail only where there is one.
    func testTheOperatorPageNamesOnlyWhatWasAgreedTo() {
        func provider(_ agreed: Bool?) -> AiProvider {
            AiProvider(address: "api.openai.com", name: "OpenAI", purposes: ["spam"], agreed: agreed)
        }
        XCTAssertNil(MVAiProviderWords.operatorLine([]))
        XCTAssertNil(MVAiProviderWords.operatorLine([provider(false)]))
        XCTAssertEqual(MVAiProviderWords.operatorLine([provider(nil)])?.hasPrefix("Once you have agreed"), true)
        XCTAssertEqual(MVAiProviderWords.operatorLine([provider(true)])?.contains("OpenAI"), true)
    }

    /// The same sentence as on the web, a purpose this app does not know included.
    func testTheQuestionReadsAsASentence() {
        let openAi = AiProvider(address: "api.openai.com", name: "OpenAI", purposes: ["spam", "search"])
        let own = AiProvider(address: "ai.example:8443", name: nil, purposes: ["poetry"])
        XCTAssertEqual(
            MVAiProviderWords.questionText([openAi, own]),
            "This server uses OpenAI for the spam check and search by meaning, and ai.example:8443 for other AI "
                + "features. May your mail be sent there for that?")
    }
}
