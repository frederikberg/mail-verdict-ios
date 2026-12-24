#if DEBUG

    import Foundation

    /// Reads `-MVWalk`, the launch argument of a walk: the simulator build driven against a real
    /// server, signed in without a person (`Tooling/walk/`).
    ///
    /// Only the bridge's session routes and the credential's file fallback look at it. A fixture
    /// launch is never a walk, whatever else it was given: fixture mode answers every request from
    /// its own table, and a walk must reach the real server.
    public enum MVWalkLaunch {

        static let flag = "-MVWalk"

        public static func isEnabled(arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
            arguments.contains(flag) && !MVFixtureLaunch.isEnabled(arguments: arguments)
        }
    }

#endif
