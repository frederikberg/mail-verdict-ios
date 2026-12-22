import Foundation
import MailVerdictKit

/// Where the person's own-side writes go: the server, or in a fixture run the fixture server that
/// keeps them in memory; and how the invitation's mail is read and marked read.
@MainActor
enum CalendarWrites {
    static func backend(_ connection: AppEnvironment.Connection) -> any MVCalendarWriteBackend {
        #if DEBUG
            if MVFixtureLaunch.isEnabled() { return CalendarAnswerFixtures.backend(apiClient: connection.apiClient) }
        #endif
        return connection.apiClient
    }

    static func mail(_ connection: AppEnvironment.Connection) -> MVInvitationMail {
        #if DEBUG
            if MVFixtureLaunch.isEnabled() { return .fixture }
        #endif
        return .live(api: connection.apiClient, ledger: connection.intentLedger)
    }
}

#if DEBUG

    /// The fixture server of answering and of the calendars sheet: one per run, so a change made
    /// on one screen reads back on the next.
    @MainActor
    enum CalendarAnswerFixtures {
        /// The screens drawn from this server.
        static let screenIds: Set<String> = [
            "c6-2", "c7-1", "c7-1-all-day", "c7-sent", "c7-sending", "c7-not-sent", "c6-6-change", "c8-1", "c8-2",
            "c1-birthdays",
        ]

        /// Set when a sheet a screenshot waits for has appeared.
        static var sheetShown = false

        private static var made: MVCalendarAnswerFixtureBackend?

        static func backend(apiClient: MVApiClient) -> MVCalendarAnswerFixtureBackend {
            if let made { return made }
            let now = CalendarFixtures.now
            CalendarContactsFixtureCorpus.register(now: now, calendar: .current)
            let base = MVCalendarFixtureBackend(
                base: apiClient, behaviour: .answering, now: now, calendar: .current, pageEvents: true)
            let story: MVCalendarAnswerFixtureBackend.Story
            switch MVFixtureLaunch.targetScreenId() {
            case "c7-sent": story = .accepted(outboxStatus: "sent")
            case "c7-sending": story = .accepted(outboxStatus: "pending")
            case "c7-not-sent": story = .accepted(outboxStatus: "dead")
            default: story = .unanswered
            }
            let backend = MVCalendarAnswerFixtureBackend(base: base, story: story, now: now, calendar: .current)
            made = backend
            return backend
        }
    }

#endif
