#if DEBUG

    import MailVerdictKit
    import Observation

    /// What a screenshot entry asks of a screen that no route or store can give it: a question that
    /// opens only with a touch, or a server that cannot be reached.
    @Observable
    @MainActor
    final class FixtureStage {
        static let shared = FixtureStage()

        enum Question {
            case newMailKey, newMailKeySheet, checkMailKey, removeDevice, changeLocks, signOut, closeComposer,
                removeUnsent, sendComposer, bellSystemTab
        }

        var question: Question?
        /// Stands in for the connection's own answer.
        var reachability: MVReachability?
        /// The composer's question before sending again is on screen.
        var asksToSendAgain = false

        private init() {}
    }

#endif
