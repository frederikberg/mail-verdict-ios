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
            "c6-2", "c7-1", "c7-1-obstacle", "c7-1-all-day", "c7-1-decline", "c7-1-failed", "c7-resend", "c7-sent",
            "c7-sending",
            "c7-not-sent", "c7-silent", "c7-send-one", "c6-6-change", "c8-1", "c8-1-refused", "c8-2", "c1-birthdays",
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
            case "c7-not-sent", "c7-resend": story = .accepted(outboxStatus: "dead")
            case "c7-silent", "c7-send-one": story = .acceptedSilently
            default: story = .unanswered
            }
            // The refusal a read-only calendar answers with, for the confirmation that keeps the note.
            let refusal = MVFixtureLaunch.targetScreenId() == "c7-1-failed" ? "This calendar is read-only" : nil
            // The refusal of a calendar the server will not change, for the sentence in the sheet.
            let calendarRefusal =
                MVFixtureLaunch.targetScreenId() == "c8-1-refused" ? "This calendar server is read-only" : nil
            let backend = MVCalendarAnswerFixtureBackend(
                base: base, story: story, now: now, calendar: .current, respondRefusal: refusal,
                calendarRefusal: calendarRefusal)
            made = backend
            return backend
        }
    }

#endif
