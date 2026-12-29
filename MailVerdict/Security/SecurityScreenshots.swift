import Foundation
import MailVerdictKit
import PushEnvelope

#if DEBUG

    @MainActor
    enum SecurityFixtures {
        static weak var activeStore: MVSecurityStore?
    }

    /// Every screen of set-up, letting a device in and Security, each in the state its name says.
    enum SecurityScreenshots {
        static let entries: [MVScreenshotEntry] = [
            setup("setup-mail-key") { $0.show(.mailKey(mailKey)) },
            setup("setup-mail-key-offered") { $0.show(.mailKey(mailKey), kept: .offeredToPasswords) },
            setup("setup-mail-key-proven") { $0.show(.mailKey(mailKey), kept: .proven) },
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
            MVScreenshotEntry(id: "let-device-in", destination: .root) { _, connection in
                connection.waysIn.show(state: nil, waiting: decode(waitingDevicesJSON))
                try? await Task.sleep(for: .seconds(1))
            },
            MVScreenshotEntry(id: "mailboxes-ways-in-card", destination: .root) { _, connection in
                await untilLoaded(connection)
                connection.waysIn.show(state: decode(stateJSON(waysIn: oneWayIn)))
                try? await Task.sleep(for: .seconds(0.5))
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

        /// Mailboxes' own first load reads the state too, and would lay its answer over this one.
        @MainActor
        private static func untilLoaded(_ connection: AppEnvironment.Connection) async {
            while connection.waysIn.state == nil { try? await Task.sleep(for: .milliseconds(50)) }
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
            {"user_id":"00000000-0000-0000-0000-0000000a0001","person":"set_up","locked":false,"wanted":false,
             "locked_since":null,"device":null,"ways_in":\(waysIn),
             "parked":[{"id":"00000000-0000-0000-0000-0000000a0009","parked_at":"2025-11-02T09:00:00+00:00"}]}
            """
        }

        private static let waitingJSON =
            #"{"id":"00000000-0000-0000-0000-0000000c0001","digits":"47","copy":"c","expires_at":"2026-01-02T15:12:00+00:00"}"#

        private static let waitingDevicesJSON = """
            [{"id":"00000000-0000-0000-0000-0000000c0001","kind":"browser","label":"Firefox on the laptop",
              "visit":false,"copy":"c","created_at":"2026-01-02T15:02:00+00:00"}]
            """

        private static let startOverJSON = """
            {"accounts":2,"at_provider":{"messages":18234},
             "only_here":{"archived_messages":412,"orders":37,"rules":9,"chats":14}}
            """

        private static let devicesJSON = """
            [{"id":"00000000-0000-0000-0000-0000000d0001","kind":"phone","label":"Mum's iPhone","visit":false,
              "current":true,"created_at":"2025-11-02T09:00:00+00:00","last_used_at":"2026-01-02T15:00:00+00:00",
              "proven_at":"2026-01-01T09:00:00+00:00","expires_at":null},
             {"id":"00000000-0000-0000-0000-0000000d0002","kind":"browser","label":"Firefox on the laptop",
              "visit":false,"current":false,"created_at":"2025-11-03T09:00:00+00:00",
              "last_used_at":"2026-01-01T18:20:00+00:00","proven_at":"2026-01-01T09:00:00+00:00","expires_at":null},
             {"id":"00000000-0000-0000-0000-0000000d0003","kind":"browser","label":"Library computer","visit":true,
              "current":false,"created_at":"2026-01-02T12:00:00+00:00","last_used_at":"2026-01-02T12:30:00+00:00",
              "proven_at":null,"expires_at":"2026-01-03T00:00:00+00:00"}]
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
