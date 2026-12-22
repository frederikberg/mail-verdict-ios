import XCTest

@testable import MailVerdictKit

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// How the reader draws a mail's own colours: it asks for adaptive bodies, draws each in the
/// scheme the theme or the reader's own choice for that message names, and switches a message by
/// its host's `--mv-flow` alone.
@MainActor
final class MailAppearanceTests: XCTestCase {
    private let adaptiveId = UUID()
    private let plainId = UUID()

    override func setUp() async throws {
        ReaderRouteStub.reset()
    }

    // MARK: Model

    func testBodyAppearanceDecodesEveryFormAndReadsAnUnknownOneAsPlain() async throws {
        func decode(_ value: String) throws -> MVBodyAppearance {
            try JSONDecoder().decode([MVBodyAppearance].self, from: Data("[\"\(value)\"]".utf8))[0]
        }
        XCTAssertEqual(try decode("adaptive"), .adaptive)
        XCTAssertEqual(try decode("plain"), .plain)
        XCTAssertEqual(try decode("inverted"), .plain)
    }

    // MARK: Document

    func testAnAdaptiveBodysHostCarriesItsSchemeAndAPlainOneNone() async {
        let adaptive = message(adaptiveId, appearance: .adaptive)
        let plain = message(plainId, appearance: .plain)
        let options = ReaderDocumentOptions(theme: .dark, themeScheme: .dark, schemeChoices: [plainId: .dark])
        XCTAssertTrue(
            ConversationDocumentBuilder.content(adaptive, options: options).contains(#"style="--mv-flow: dark""#))
        XCTAssertFalse(ConversationDocumentBuilder.content(plain, options: options).contains("--mv-flow"))

        let chosen = ReaderDocumentOptions(theme: .dark, themeScheme: .dark, schemeChoices: [adaptiveId: .light])
        XCTAssertTrue(
            ConversationDocumentBuilder.content(adaptive, options: chosen).contains(#"style="--mv-flow: light""#))
    }

    /// The everyday reader fixtures borrow the server's stylesheet from the vendored adapted
    /// bodies; a re-synced corpus that no longer shares it would leave them unstyled, silently.
    func testTheServerStylesheetTheReaderFixturesBorrowIsWhole() async {
        let head = ReaderFixtures.serverStylesheetHead
        XCTAssertFalse(AppearanceFixtures.all.isEmpty)
        XCTAssertTrue(head.hasPrefix(#"<div class="mv-root mv-html"><style>:where(.mv-root){"#), head)
        XCTAssertFalse(head.contains("</style>"), head)
        XCTAssertTrue(head.contains(":where(.mv-root) a{"), head)
    }

    // MARK: Session

    func testTheReaderAsksForAdaptiveBodies() async throws {
        let session = try makeSession(rows: [adaptiveId])
        _ = session.document(for: adaptiveId)
        let loaded = await waitUntil { session.conversation(for: self.adaptiveId) != nil }
        XCTAssertTrue(loaded)
        XCTAssertEqual(
            ReaderRouteStub.recordedQuery("GET", "/api/messages/\(adaptiveId)/thread"),
            "load_images=true&appearance=adaptive")
    }

    /// A body is darkened only where the theme is dark and the setting says so.
    func testTheThemesSchemeIsDarkOnlyWithTheDarkThemeAndTheSetting() async throws {
        XCTAssertEqual(try makeSession(rows: [], theme: .dark, darkensMail: true).themeScheme, .dark)
        XCTAssertEqual(try makeSession(rows: [], theme: .dark, darkensMail: false).themeScheme, .light)
        XCTAssertEqual(try makeSession(rows: [], theme: .light, darkensMail: true).themeScheme, .light)
    }

    /// The switch changes one host's variable in place, is offered as the other scheme, and is
    /// remembered only while it differs from what the theme shows.
    func testTheSwitchSetsTheHostsFlowAndRemembersOnlyADifference() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "appearance-\(UUID())"))
        let session = try makeSession(rows: [adaptiveId], theme: .dark, defaults: defaults)
        var updates: [ReaderPageUpdate] = []
        session.onPageUpdate = { _, update in updates.append(update) }
        session.didSettle(on: adaptiveId)
        let loaded = await waitUntil { session.optionsContext() != nil }
        XCTAssertTrue(loaded)
        XCTAssertEqual(session.optionsContext()?.scheme, .adaptive(.dark))

        session.toggleScheme(messageId: adaptiveId)
        let host = ConversationDocumentBuilder.bodyElementId(adaptiveId)
        XCTAssertEqual(updates.last, .setFlow(elementId: host, scheme: .light))
        XCTAssertEqual(session.optionsContext()?.scheme, .adaptive(.light))
        XCTAssertEqual(MVMessageSchemeStore(defaults: defaults).load().choice(for: adaptiveId), .light)

        session.toggleScheme(messageId: adaptiveId)
        XCTAssertEqual(updates.last, .setFlow(elementId: host, scheme: .dark))
        XCTAssertNil(MVMessageSchemeStore(defaults: defaults).load().choice(for: adaptiveId))
    }

    /// Turning the setting off redraws open pages with every body in its original colours, and the
    /// switch then offers the dark drawing.
    func testTurningTheSettingOffRedrawsInTheOriginalColours() async throws {
        let session = try makeSession(rows: [adaptiveId], theme: .dark)
        var updates: [ReaderPageUpdate] = []
        session.onPageUpdate = { _, update in updates.append(update) }
        session.didSettle(on: adaptiveId)
        let loaded = await waitUntil { session.optionsContext() != nil }
        XCTAssertTrue(loaded)

        session.setDarkensMail(false)
        XCTAssertEqual(updates.last, .rebuild)
        XCTAssertEqual(session.optionsContext()?.scheme, .adaptive(.light))
        XCTAssertTrue(
            session.rebuiltDocument(for: adaptiveId, expandedElementIds: []).contains(#"style="--mv-flow: light""#))
    }

    /// An HTML body the server sent as written, in a theme that would darken it, says why it is
    /// white where the switch would be; a saved copy from before the server said anything does not.
    func testABodyTheServerCouldNotAdaptSaysSoOnlyWhenItSaidSo() async throws {
        for (appearance, expected) in [(MVBodyAppearance.plain, MVMessageSchemeContext.originalOnly), (nil, .none)] {
            ReaderRouteStub.reset()
            let session = try makeSession(rows: [plainId], theme: .dark, appearance: appearance)
            session.didSettle(on: plainId)
            let loaded = await waitUntil { session.optionsContext() != nil }
            XCTAssertTrue(loaded)
            XCTAssertEqual(session.optionsContext()?.scheme, expected, "\(String(describing: appearance))")
            session.toggleScheme(messageId: plainId)
            XCTAssertEqual(session.optionsContext()?.scheme, expected, "a body as written was switched")
        }
    }

    func testChoicesMadeAgainstTheOldRenderingAreDropped() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "appearance-\(UUID())"))
        defaults.set(Data("{}".utf8), forKey: MVMessageSchemeStore.retiredKey)
        _ = MVMessageSchemeStore(defaults: defaults).load()
        XCTAssertNil(defaults.object(forKey: MVMessageSchemeStore.retiredKey))
    }

    func testChoicesDropTheOldestPastCapacity() async {
        var choices = MVMessageSchemeChoices()
        let first = UUID()
        choices.set(.dark, for: first)
        for _ in 0..<2000 { choices.set(.light, for: UUID()) }
        XCTAssertNil(choices.choice(for: first))
        XCTAssertEqual(choices.entries.count, 2000)
    }

    // MARK: Support

    private func message(_ id: UUID, appearance: MVBodyAppearance?) -> MessageDetail {
        ReaderFixtures.message(
            id: id, from: "Alice <alice@example.org>", to: [], subject: "s",
            html: #"<div class="mv-root"><p>x</p></div>"#, appearance: appearance, text: nil, minutesAgo: 1)
    }

    private func makeSession(
        rows: [UUID], theme: MVCanvas = .light, darkensMail: Bool = true, appearance: MVBodyAppearance? = .adaptive,
        defaults: UserDefaults? = nil
    ) throws -> ReaderSession {
        for id in rows {
            ReaderRouteStub.route(
                "GET", "/api/messages/\(id)/thread",
                json: ThreadResponse(messages: [message(id, appearance: appearance)]))
        }
        ReaderRouteStub.route("GET", "/api/accounts/\(ReaderFixtures.accountId)/folders", json: [FolderResponse]())
        ReaderRouteStub.route("GET", "/api/contacts/photo-index", json: ContactPhotoIndexResponse(byEmail: [:]))
        ReaderRouteStub.route("GET", "/api/alerts", json: [AlertResponse]())
        let source = ReaderTestSource(rowIds: rows)
        let registry = ReaderSourceRegistry()
        let context = ReaderContext(source: .spamReview, messageId: rows.first ?? UUID())
        registry.register(source, for: context.source)
        let client = MVApiClient(
            requestFactory: try MVRequestFactory(
                baseURL: "https://mail.example", deviceName: "Test iPhone", authProvider: { .none }),
            urlSession: ReaderRouteStub.makeSession())
        let store = try defaults ?? XCTUnwrap(UserDefaults(suiteName: "appearance-\(UUID())"))
        return ReaderSession(
            context: context, api: client, ledger: makeTestLedger(transport: client),
            placeResolver: MVMessagePlaceResolver(apiClient: client), theme: theme, darkensMail: darkensMail,
            registry: registry, tracker: MVExplicitUnreadTracker(), schemeStore: MVMessageSchemeStore(defaults: store),
            cacheDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    private func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<250 {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return condition()
    }
}
