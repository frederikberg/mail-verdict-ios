#if DEBUG

    import Foundation
    import MailVerdictKit
    import UIKit

    /// `/assistant/state`: the room the open chat makes for the keyboard, in points, as
    /// `KeyboardOverlapReader` reported it (zero with the keyboard away, its height above the
    /// home indicator with it up). `POST /assistant/keyboard/hide` hides the keyboard the way the
    /// composer's hide button does, so a run can check the composer comes back down.
    enum AssistantDebugRoutes {
        struct Snapshot: Encodable {
            let keyboardOverlap: Double?
        }

        static func register(_ router: inout DebugRouter) {
            router.register("GET", "/assistant/state") { _ in
                // The listener runs on its own queue; the state is main-actor state.
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        .encoding(Snapshot(keyboardOverlap: AssistantDebugState.shared.keyboardOverlap))
                    }
                }
            }
            router.register("POST", "/assistant/keyboard/hide") { _ in
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        _ = UIApplication.shared.sendAction(
                            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
                return .message("hidden")
            }
        }
    }

    @MainActor
    final class AssistantDebugState {
        static let shared = AssistantDebugState()
        var keyboardOverlap: Double?
    }

#endif
