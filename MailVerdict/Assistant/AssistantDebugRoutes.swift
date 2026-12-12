#if DEBUG

    import Foundation
    import MailVerdictKit
    import UIKit

    /// `/assistant/state`: where the open chat's parts sit in the window, in points — the "Ask
    /// before changes" line, the navigation bar, the transcript, the composer and the keyboard —
    /// and how far each visible transcript row draws from its cell, so a run can tell a layout
    /// fault from a screenshot that composites the bar oddly. `POST /assistant/keyboard/hide`
    /// hides the keyboard the way the composer's hide button does.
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

        /// A visible row: its cell, and where its SwiftUI content drew, both in the window.
        struct Row: Encodable {
            let cell: Frame
            let content: Frame?
            /// Content top minus cell top; zero when the row draws where the table put it.
            let offset: Double?
            /// Content height minus cell height; zero when the measured height is the drawn one.
            let heightDelta: Double?
        }

        struct Snapshot: Encodable {
            /// SwiftUI's global frame of the line under the title.
            let askLine: Frame?
            /// SwiftUI's global frames of the transcript (with the buttons over it) and the composer.
            let transcript: Frame?
            let composer: Frame?
            /// The visible navigation bar, in its window's coordinates.
            let navigationBar: Frame?
            /// The keyboard's top in the window; absent while it is away.
            let keyboardTop: Double?
            let rows: [Row]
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
            let state = AssistantDebugState.shared
            let windows = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
            let window = windows.first(where: \.isKeyWindow) ?? windows.first
            let bar = window.flatMap { visibleNavigationBar(in: $0) }
            var keyboardTop: Double?
            if let window, let keyboard = state.keyboardFrame, let screen = window.windowScene?.screen {
                let top = window.convert(keyboard, from: screen.coordinateSpace).minY
                if top < window.bounds.maxY - 1 { keyboardTop = Double(top) }
            }
            var rows: [Row] = []
            if let window, let table = state.transcriptTable {
                for case let cell as AssistantItemCell in table.visibleCells {
                    let cellFrame = cell.convert(cell.bounds, to: window)
                    let content = cell.itemId.flatMap { state.rowFrames[$0] }
                    rows.append(
                        Row(
                            cell: Frame(cellFrame), content: content.map(Frame.init),
                            offset: content.map { Double($0.minY - cellFrame.minY) },
                            heightDelta: content.map { Double($0.height - cellFrame.height) }))
                }
            }
            return Snapshot(
                askLine: state.askLineFrame.map(Frame.init),
                transcript: state.transcriptFrame.map(Frame.init),
                composer: state.composerFrame.map(Frame.init),
                navigationBar: bar.flatMap { bar in window.map { Frame(bar.convert(bar.bounds, to: $0)) } },
                keyboardTop: keyboardTop,
                rows: rows,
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
        var askLineFrame: CGRect?
        var transcriptFrame: CGRect?
        var composerFrame: CGRect?
        /// Where each row's SwiftUI content drew, by item id.
        var rowFrames: [UUID: CGRect] = [:]
        weak var transcriptTable: UITableView?
        /// The keyboard's frame in screen coordinates, as its last frame change announced it.
        var keyboardFrame: CGRect?

        private init() {
            NotificationCenter.default.addObserver(
                forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main
            ) { note in
                let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
                MainActor.assumeIsolated { AssistantDebugState.shared.keyboardFrame = frame }
            }
        }
    }

#endif
