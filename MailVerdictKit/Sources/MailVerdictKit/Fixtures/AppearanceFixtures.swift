#if DEBUG

    import Foundation

    /// Invented mails as the server adapts them for light and dark — mail-verdict's
    /// `docs/api-contract/appearance-fixtures.json`, vendored by `Tooling/sync-contract.sh` into
    /// `AppearanceFixtureCorpus.swift`. Each one reproduces a way a mail's own colours go wrong on
    /// a dark screen; the reader's fixture list draws them as written by the server, so the app is
    /// checked against real adaptive bodies without carrying the colour map itself.
    public enum AppearanceFixtures {
        public struct Fixture: Decodable, Sendable, Equatable {
            public let name: String
            public let about: String
            public let bodyHtml: String

            enum CodingKeys: String, CodingKey {
                case name, about, bodyHtml = "body_html"
            }
        }

        public static let all: [Fixture] = (try? JSONDecoder().decode([Fixture].self, from: Data(json.utf8))) ?? []
    }

#endif
