import Foundation
import LocalAuthentication
import MailVerdictKit

/// Asks for Face ID, Touch ID or the phone's code before this phone's secret is read for a step that
/// could let somebody in.
enum PresenceCheck {
    @MainActor @Sendable
    static func confirm(_ reason: String) async -> Bool {
        #if DEBUG
            if MVFixtureLaunch.isEnabled() || MVWalkLaunch.isEnabled() { return true }
        #endif
        let context = LAContext()
        var problem: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &problem) else {
            // A phone without a code has nothing to ask with, and whoever holds it holds everything.
            return problem?.code == LAError.Code.passcodeNotSet.rawValue
        }
        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { confirmed, _ in
                continuation.resume(returning: confirmed)
            }
        }
    }
}
