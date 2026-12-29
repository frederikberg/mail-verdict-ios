import Foundation
import MailVerdictKit

#if DEBUG

    /// Search's own screenshot entries.
    ///
    /// The fixture routes are registered on arrival (`prepare`), not when this array is built —
    /// see `MailboxesScreenshots`'s own note on why.
    enum SearchScreenshots {
        static let entries: [MVScreenshotEntry] = [
            MVScreenshotEntry(
                id: "search-with-results", destination: .route(.search(initialQuery: "invoice")),
                prepare: { _, _ in await loadFixtures() }
            ),
            MVScreenshotEntry(id: "search-new-results", destination: .route(.search(initialQuery: "invoice"))) { _, _ in
                await loadFixtures()
                guard let store = SearchFixtures.activeStore else { return }
                // The field's own first search ends a moment later, and takes the mark away with its answer.
                for _ in 0..<30 {
                    if !store.isLoading { store.pretendNewerResults() }
                    try? await Task.sleep(for: .milliseconds(50))
                }
            },
            MVScreenshotEntry(id: "search-down", destination: .route(.search(initialQuery: "invoice"))) { _, _ in
                await loadFixtures()
                MVFixtureURLProtocol.register(method: "POST", path: "/api/search", status: 503) {
                    Data(#"{"detail":"search_unavailable"}"#.utf8)
                }
                await SearchFixtures.activeStore?.runSearch()
            },
            byMeaning("search-catching-up", agreed: true, catchingUp: true),
            byMeaning("search-ai-off", agreed: false, catchingUp: false),
        ]

        /// A search by meaning the server does not answer: an outage, or the person's own no.
        private static func byMeaning(_ id: String, agreed: Bool, catchingUp: Bool) -> MVScreenshotEntry {
            MVScreenshotEntry(
                id: id, destination: .route(.search(initialQuery: "invoice")),
                prepare: { _, _ in
                    MVFixtureURLProtocol.register(method: "POST", path: "/api/embeddings/search", status: 503) {
                        Data(#"{"detail":"semantic_unavailable"}"#.utf8)
                    }
                    MVFixtureURLProtocol.register(method: "GET", path: "/api/me/ai-providers") {
                        Data(
                            #"[{"address":"api.openai.com","name":"OpenAI","purposes":["search"],"agreed":\#(agreed)}]"#
                                .utf8)
                    }
                    SearchFixtures.isCatchingUp = catchingUp
                    await loadFixtures()
                    guard let store = SearchFixtures.activeStore else { return }
                    await store.updateContext(SearchContext(mode: .semantic, query: "invoice"))
                }
            )
        }

        @MainActor
        private static func loadFixtures() async {
            MailboxesFixtures.registerIfNeeded()
            SearchFixtures.registerIfNeeded()
            guard let store = await poll({ SearchFixtures.activeStore }) else { return }
            await store.runSearch()
            if store.errorMessage != nil { await store.runSearch() }
        }

        /// Up to five seconds, checked every 50 ms — the screen's own `.task` sets
        /// `SearchFixtures.activeStore` only once its `init` has run, a moment after navigation.
        @MainActor
        private static func poll<Value>(_ probe: @MainActor () -> Value?) async -> Value? {
            for _ in 0..<100 {
                if let value = probe() { return value }
                try? await Task.sleep(for: .milliseconds(50))
            }
            return nil
        }
    }

#endif
