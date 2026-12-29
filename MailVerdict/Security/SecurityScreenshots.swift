import Foundation
import MailVerdictKit
import PushEnvelope
import UIKit

#if DEBUG

    @MainActor
    enum SecurityFixtures {
        static weak var activeStore: MVSecurityStore?
    }

    /// Every screen of set-up, letting a device in and Security, each in the state its name says.
    enum SecurityScreenshots {
        static let entries: [MVScreenshotEntry] = [
            setup("setup-mail-key") { $0.show(.mailKey(mailKey)) },
            setup("setup-mail-key-replaced") { $0.show(.mailKey(mailKey), replacesShownKey: true) },
            setup("setup-key-not-replaced") { $0.show(.mailKeyNotReplaced) },
            setup("setup-earlier-key") {
                $0.show(.enteringMailKey(earlier: .init(id: UUID(), parkedAt: day)))
            },
            setup("setup-mail-key-offered") { $0.show(.mailKey(mailKey), kept: .offeredToPasswords) },
            setup("setup-mail-key-proven") { $0.show(.mailKey(mailKey), kept: .proven) },
            setup("setup-mail-key-ai") {
                $0.show(
                    .mailKey(mailKey), kept: .savedAsPDF,
                    aiProviders: decode(providersJSON(openAi: "null", anthropic: "null")))
            },
            setup("setup-unfinished") { $0.show(.unfinished) },
            setup("setup-choice") { $0.show(.choosing) },
            setup("setup-digits") { $0.show(.waiting(decode(waitingJSON))) },
            setup("setup-not-let-in") { $0.show(.notLetIn(expired: false)) },
            setup("setup-enter-key") {
                $0.show(
                    .enteringMailKey(earlier: nil),
                    problem: "This Mail Key does not open this mailbox. If you made a newer one, use that.")
            },
            setup("setup-nothing-left") { $0.show(.nothingLeft(decode(startOverJSON))) },
            setup("setup-earlier-mailbox") { $0.show(.reopening(.init(id: UUID(), parkedAt: day))) },
            setup("setup-not-connected") {
                $0.show(.failed("The server does not answer right now. Check the connection and try again."))
            },
            MVScreenshotEntry(id: "security", destination: .route(.security)) { _, _ in
                await showSecurity(waysIn: provenWaysIn)
            },
            MVScreenshotEntry(id: "security-one-way-in", destination: .route(.security)) { _, _ in
                await showSecurity(waysIn: oneWayIn)
            },
            MVScreenshotEntry(id: "security-custody", destination: .route(.security)) { _, _ in
                await showSecurity(waysIn: custody)
            },
            MVScreenshotEntry(id: "security-rest", destination: .route(.security)) { _, _ in
                await showSecurity(waysIn: provenWaysIn)
                scrollToEnd()
                try? await Task.sleep(for: .milliseconds(500))
            },
            question("security-new-key-question", .newMailKey),
            question("security-new-key", .newMailKeySheet),
            question("security-check-key", .checkMailKey, waysIn: oneWayIn),
            question("security-remove-question", .removeDevice),
            question("security-locks-question", .changeLocks),
            MVScreenshotEntry(id: "security-wants-in", destination: .route(.security)) { _, connection in
                await showSecurity(waysIn: provenWaysIn)
                serve("/api/unlock/approvals", waitingDevicesJSON)
                await connection.waysIn.load()
                // Put off, the device stays in the list.
                if let asking = connection.waysIn.asking { connection.waysIn.putOff(asking) }
                try? await Task.sleep(for: .seconds(1))
            },
            MVScreenshotEntry(id: "operator-view", destination: .route(.operatorView)) { _, _ in
                // The page opens on its answer: `FixtureBootstrap` registers it at launch.
                try? await Task.sleep(for: .milliseconds(500))
            },
            MVScreenshotEntry(id: "let-device-in", destination: .root) { _, connection in
                serve("/api/unlock/approvals", waitingDevicesJSON)
                await connection.waysIn.load()
                try? await Task.sleep(for: .seconds(1))
            },
            MVScreenshotEntry(id: "mailboxes-ways-in-card", destination: .root) { _, connection in
                // Answered by the server rather than laid over the store: the app reads the state again
                // whenever it comes to the front, and that answer would replace this one.
                serve("/api/unlock/state", stateJSON(waysIn: oneWayIn))
                while !connection.waysIn.showsCard {
                    await connection.waysIn.load()
                    try? await Task.sleep(for: .milliseconds(100))
                }
                try? await Task.sleep(for: .seconds(0.5))
            },
            MVScreenshotEntry(id: "mailboxes-ai-question", destination: .root) { _, connection in
                await ask(connection, openAi: "null", anthropic: "null")
            },
            MVScreenshotEntry(id: "assistant-ai-question", destination: .route(.assistant)) { _, connection in
                await ask(connection, openAi: "true", anthropic: "null")
            },
            MVScreenshotEntry(id: "assistant-ai-off", destination: .route(.assistant)) { _, connection in
                await ask(connection, openAi: "true", anthropic: "false")
            },
            MVScreenshotEntry(id: "mailboxes-catching-up", destination: .root) { _, connection in
                await untilLoaded(connection)
                connection.catchingUp.serverIsLocked()
                connection.catchingUp.noticed(
                    since: Calendar.current.date(bySettingHour: 3, minute: 2, second: 0, of: Date()))
                while connection.catchingUp.shown == nil { try? await Task.sleep(for: .milliseconds(50)) }
                try? await Task.sleep(for: .milliseconds(300))
            },
        ]

        /// What the server answers while the person has not agreed to the providers named "null" or "false".
        @MainActor
        private static func ask(_ connection: AppEnvironment.Connection, openAi: String, anthropic: String) async {
            serve("/api/me/ai-providers", providersJSON(openAi: openAi, anthropic: anthropic))
            serve("/api/assistant", AssistantFixtureCorpus.stateWaitingForAgreement)
            await connection.aiProviders.load()
            await connection.assistant.loadState()
            try? await Task.sleep(for: .milliseconds(500))
        }

        @MainActor
        private static func scrollToEnd() {
            func lists(_ view: UIView) -> [UIScrollView] {
                (view as? UICollectionView).map { [$0] } ?? view.subviews.flatMap(lists)
            }
            guard let window = UIApplication.shared.mvKeyWindow, let list = lists(window).last else { return }
            let end = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height
            list.setContentOffset(CGPoint(x: 0, y: max(end, -list.adjustedContentInset.top)), animated: false)
        }

        /// Mailboxes' own first load reads the state too, and would lay its answer over this one.
        @MainActor
        private static func untilLoaded(_ connection: AppEnvironment.Connection) async {
            while connection.waysIn.state == nil { try? await Task.sleep(for: .milliseconds(50)) }
        }

        private static func question(
            _ id: String, _ question: FixtureStage.Question, waysIn: String = provenWaysIn
        ) -> MVScreenshotEntry {
            MVScreenshotEntry(id: id, destination: .route(.security)) { _, _ in
                await showSecurity(waysIn: waysIn)
                if question == .newMailKeySheet { SecurityFixtures.activeStore?.showNewMailKey(mailKey) }
                FixtureStage.shared.question = question
                try? await Task.sleep(for: .seconds(1))
            }
        }

        private static func setup(
            _ id: String, _ show: @escaping @MainActor @Sendable (MVDeviceSetupStore) -> Void
        ) -> MVScreenshotEntry {
            MVScreenshotEntry(id: id, destination: .deviceSetup) { environment, _ in
                if let store = environment.deviceSetup { show(store) }
                try? await Task.sleep(for: .milliseconds(400))
            }
        }

        @MainActor
        private static func showSecurity(waysIn: String) async {
            serve("/api/unlock/state", stateJSON(waysIn: waysIn))
            serve("/api/unlock/devices", devicesJSON)
            serve("/api/unlock/agent-keys", agentKeysJSON)
            serve("/api/unlock/history", historyJSON)
            while SecurityFixtures.activeStore == nil { try? await Task.sleep(for: .milliseconds(50)) }
            await SecurityFixtures.activeStore?.reload()
            try? await Task.sleep(for: .milliseconds(200))
        }

        private static func serve(_ path: String, _ json: String) {
            MVFixtureURLProtocol.register(method: "GET", path: path) { Data(json.utf8) }
        }

        private static func decode<T: Decodable>(_ json: String) -> T {
            // A fixture that does not decode is a mistake in this file, found by the first run.
            try! JSONDecoder.mvDefault.decode(T.self, from: Data(json.utf8))
        }

        private static let mailKey = try! MVMailKey(typed: "M6SC7-N75YR-3HGA9-T9DE6-TZMF3")
        private static let day = Date(timeIntervalSince1970: 1_767_000_000)

        private static let provenWaysIn =
            #"{"devices":3,"mail_key":"proven","agent_keys":1,"proven":4,"custody":false}"#
        private static let oneWayIn =
            #"{"devices":1,"mail_key":"unproven","agent_keys":0,"proven":1,"custody":false}"#
        private static let custody = #"{"devices":1,"mail_key":"unproven","agent_keys":0,"proven":1,"custody":true}"#

        private static func stateJSON(waysIn: String) -> String {
            """
            {"user_id":"00000000-0000-0000-0000-0000000a0001","person":"set_up","unfinished":false,"locked":false,
             "wanted":false,"ai_providers":null,"locked_since":null,"device":null,"ways_in":\(waysIn),
             "parked":[{"id":"00000000-0000-0000-0000-0000000a0009","parked_at":"2025-11-02T09:00:00+00:00"}]}
            """
        }

        private static let waitingJSON =
            #"{"id":"00000000-0000-0000-0000-0000000c0001","digits":"47","copy":"00000000000000c1","expires_at":"2026-01-02T15:12:00+00:00"}"#

        private static let waitingDevicesJSON = """
            [{"id":"00000000-0000-0000-0000-0000000c0001","kind":"browser","label":"Firefox on the laptop",
              "visit":false,"copy":"00000000000000c1","created_at":"2026-01-02T15:02:00+00:00"}]
            """

        private static let startOverJSON = """
            {"accounts":2,"at_provider":{"messages":18234},
             "only_here":{"archived_messages":412,"orders":37,"rules":9,"chats":14}}
            """

        private static let devicesJSON = """
            [{"id":"00000000-0000-0000-0000-0000000d0001","kind":"phone","label":"iPhone 17 Pro","set_up":true,"signed_in":true,"visit":false,
              "current":true,"created_at":"2025-11-02T09:00:00+00:00","last_used_at":"2026-01-02T15:00:00+00:00",
              "proven_at":"2026-01-01T09:00:00+00:00","expires_at":null},
             {"id":"00000000-0000-0000-0000-0000000d0002","kind":"browser","label":"Firefox on the laptop",
              "set_up":true,"signed_in":false,"visit":false,"current":false,"created_at":"2025-11-03T09:00:00+00:00",
              "last_used_at":"2026-01-01T18:20:00+00:00","proven_at":"2026-01-01T09:00:00+00:00","expires_at":null},
             {"id":"00000000-0000-0000-0000-0000000d0003","kind":"browser","label":"Library computer","set_up":true,"signed_in":true,"visit":true,
              "current":false,"created_at":"2026-01-02T12:00:00+00:00","last_used_at":"2026-01-02T12:30:00+00:00",
              "proven_at":null,"expires_at":"2026-01-03T00:00:00+00:00"},
             {"id":"00000000-0000-0000-0000-0000000d0004","kind":"phone","label":"iPhone 13","set_up":false,
              "signed_in":true,"visit":false,"current":false,"created_at":"2025-12-20T12:00:00+00:00",
              "last_used_at":"2025-12-20T12:30:00+00:00","proven_at":null,"expires_at":null}]
            """

        private static func providersJSON(openAi: String, anthropic: String) -> String {
            """
            [{"address":"api.openai.com","name":"OpenAI","purposes":["spam","search"],"agreed":\(openAi)},
             {"address":"api.anthropic.com","name":"Anthropic","purposes":["assistant"],"agreed":\(anthropic)}]
            """
        }

        static let operatorViewJSON = """
            {"summary":"Whoever runs this server can see that you have mail and when it comes, but not what it says while it is encrypted.",
             "now":null,
             "parts":[{"id":"mail","title":"Your mail","locked":"Senders, recipients, subjects, text and attachments.",
               "seen":"How many mails you have, when each one arrived and how large it is.",
               "details":[{"about":"Each mail","visible":["When the message arrived.","How large it is."]}],
               "compares":true,"can_open":[]},
              {"id":"calendar","title":"Your calendar and contacts","locked":"Titles, places, guests and notes.",
               "seen":"When each event takes place.","details":[],"compares":false,"can_open":[]}],
             "compares_means":"Equal values can be recognised as equal without being read.",
             "can_open_means":"The server can open these by itself:",
             "beyond":["They could put a changed version of MailVerdict on the server that keeps your key.",
               "They could read the server's memory while it works for you."]}
            """

        private static let agentKeysJSON = """
            [{"id":"00000000-0000-0000-0000-0000000e0001","subject":"s","label":"Home assistant","can_unlock":true,
              "created_at":"2025-12-01T09:00:00+00:00","last_used_at":"2026-01-02T14:00:00+00:00"}]
            """

        private static let historyJSON = """
            [{"at":"2026-01-02T03:04:00+00:00","cause":"cold_start","kind":"phone",
              "opener_id":"00000000-0000-0000-0000-0000000d0001","locked_since":"2026-01-02T03:02:00+00:00"},
             {"at":"2025-12-14T05:40:00+00:00","cause":"cold_start","kind":"browser",
              "opener_id":"00000000-0000-0000-0000-0000000d0099","locked_since":"2025-12-14T05:31:00+00:00"}]
            """
    }

#endif
