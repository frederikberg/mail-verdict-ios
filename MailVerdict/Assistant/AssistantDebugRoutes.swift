#if DEBUG

    import Foundation
    import MailVerdictKit
    import UIKit

    /// `/assistant/state`: the room the open chat makes for the keyboard, in points, as
    /// `KeyboardOverlapReader` reported it (zero with the keyboard away, its height above the
    /// home indicator with it up), and where the "Ask before changes" line and the navigation bar
    /// sit in the window, so a run can tell a line drawn over the title from a screenshot that
    /// composites the bar oddly. `POST /assistant/keyboard/hide` hides the keyboard the way the
    /// composer's hide button does, so a run can check the composer comes back down.
    enum AssistantDebugRoutes {
        struct Frame: Encodable {
            let minY: Double
            let maxY: Double
            let minX: Double
            let width: Double

            init(_ rect: CGRect) {
                minY = Double(rect.minY)
                maxY = Double(rect.maxY)
                minX = Double(rect.minX)
                width = Double(rect.width)
            }
        }

        struct Snapshot: Encodable {
            let keyboardOverlap: Double?
            /// SwiftUI's global frame of the line under the title.
            let askLine: Frame?
            /// The visible navigation bar, in its window's coordinates.
            let navigationBar: Frame?
            let window: Frame?
            let windowSafeAreaTop: Double?
            let windowSafeAreaBottom: Double?
            let windowCount: Int
        }

        static func register(_ router: inout DebugRouter) {
            router.register("GET", "/assistant/state") { _ in
                // The listener runs on its own queue; the state is main-actor state.
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated { .encoding(snapshot()) }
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

        @MainActor
        private static func snapshot() -> Snapshot {
            let windows = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
            let window = windows.first(where: \.isKeyWindow) ?? windows.first
            let bar = window.flatMap { visibleNavigationBar(in: $0) }
            return Snapshot(
                keyboardOverlap: AssistantDebugState.shared.keyboardOverlap,
                askLine: AssistantDebugState.shared.askLineFrame.map(Frame.init),
                navigationBar: bar.flatMap { bar in window.map { Frame(bar.convert(bar.bounds, to: $0)) } },
                window: window.map { Frame($0.frame) },
                windowSafeAreaTop: window.map { Double($0.safeAreaInsets.top) },
                windowSafeAreaBottom: window.map { Double($0.safeAreaInsets.bottom) },
                windowCount: windows.count)
        }

        /// The lowest-reaching navigation bar on screen: the pushed chat's, not one left behind
        /// by a screen underneath.
        @MainActor
        private static func visibleNavigationBar(in window: UIWindow) -> UINavigationBar? {
            var found: [UINavigationBar] = []
            var stack: [UIView] = [window]
            while let view = stack.popLast() {
                if let bar = view as? UINavigationBar, !bar.isHidden, bar.window != nil, bar.alpha > 0 {
                    found.append(bar)
                }
                stack.append(contentsOf: view.subviews)
            }
            return found.max { $0.convert($0.bounds, to: window).maxY < $1.convert($1.bounds, to: window).maxY }
        }
    }

    @MainActor
    final class AssistantDebugState {
        static let shared = AssistantDebugState()
        var keyboardOverlap: Double?
        var askLineFrame: CGRect?
    }

#endif
