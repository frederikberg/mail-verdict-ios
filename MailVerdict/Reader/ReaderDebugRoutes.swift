#if DEBUG

    import Foundation
    import MailVerdictKit

    /// `/reader/state`: the reader on screen as the app itself sees it — the current row and its
    /// neighbours, the page's zoom, whether the pager can scroll, the find count, and the page's
    /// content width against its own width (equal at rest zoom when a wide newsletter was fitted).
    ///
    /// `/reader/turn?direction=older|newer` turns the page like the chevrons do;
    /// `/reader/scheme/toggle` performs the Options menu's per-message switch on the current
    /// message; `/reader/appearance/measure` starts `ReaderAppearanceProbe` on the current page and
    /// `/reader/appearance` answers its last report (404 until there is one).
    enum ReaderDebugRoutes {
        static let register: @Sendable (inout DebugRouter) -> Void = { router in
            router.register("GET", "/reader/state") { _ in
                // The bridge answers on its own queue; the reader lives on the main thread.
                let state = DispatchQueue.main.sync {
                    MainActor.assumeIsolated { ReaderDebugHook.active?.debugState() }
                }
                guard let state else { return .message("no reader on screen", status: 404) }
                return .encoding(state)
            }
            router.register("GET", "/reader/turn") { request in
                let direction: MVAutoAdvanceDirection = request.query["direction"] == "newer" ? .newer : .older
                let turned = DispatchQueue.main.sync {
                    MainActor.assumeIsolated { () -> Bool in
                        guard let reader = ReaderDebugHook.active else { return false }
                        reader.turn(direction)
                        return true
                    }
                }
                return turned ? .message("turning") : .message("no reader on screen", status: 404)
            }
            router.register("GET", "/reader/scheme/toggle") { _ in
                let title = DispatchQueue.main.sync {
                    MainActor.assumeIsolated { ReaderDebugHook.active?.toggleCurrentScheme() }
                }
                guard let title else { return .message("no per-message switch on screen", status: 404) }
                return .message(title)
            }
            router.register("GET", "/reader/appearance/measure") { _ in
                let started = DispatchQueue.main.sync {
                    MainActor.assumeIsolated { () -> Bool in
                        guard let reader = ReaderDebugHook.active else { return false }
                        ReaderDebugHook.appearanceReport = nil
                        Task { ReaderDebugHook.appearanceReport = await reader.measureAppearance() }
                        return true
                    }
                }
                return started ? .message("measuring") : .message("no reader on screen", status: 404)
            }
            router.register("GET", "/reader/appearance") { _ in
                let report = DispatchQueue.main.sync { MainActor.assumeIsolated { ReaderDebugHook.appearanceReport } }
                guard let report else { return .message("no report yet", status: 404) }
                return DebugRouter.Response(json: Data(report.utf8))
            }
        }
    }

    struct ReaderDebugState: Codable, Sendable {
        let currentId: String
        let olderId: String?
        let newerId: String?
        let title: String?
        let zoomScale: Double
        let pagerScrollEnabled: Bool
        let findResultCount: Int
        let pageLoaded: Bool
        let contentWidth: Double
        let boundsWidth: Double
    }

    /// The reader currently on screen, for the debug bridge and the screenshot sweep.
    @MainActor
    enum ReaderDebugHook {
        static weak var active: ReaderViewController?
        /// The last `/reader/appearance/measure` report, as JSON.
        static var appearanceReport: String?

        /// Waits until the current page shows its conversation, has actually painted a frame
        /// (not merely finished navigation — see `MessagePageView.debugIsPainted`), and, when
        /// asked, its invitation card, read from the page's own document. `false` means the
        /// budget ran out with the page still not genuinely ready; the caller must not report
        /// readiness in that case; see `ReaderScreenshots`.
        static func waitUntilLoaded(invitationCard: Bool = false) async -> Bool {
            for _ in 0..<100 {
                if let reader = active, reader.isCurrentPageLoaded, await reader.currentPagePainted() {
                    var cardShown = true
                    if invitationCard {
                        cardShown = await reader.showsInvitationCard()
                    }
                    if cardShown {
                        // The page swaps a late block in on its next frame.
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        return true
                    }
                }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            return false
        }
    }

#endif
