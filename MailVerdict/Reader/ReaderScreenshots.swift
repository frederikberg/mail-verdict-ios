#if DEBUG

    import MailVerdictKit

    /// The reader's screenshot entries, all on the fixture list (`ReaderFixtures`). Each waits
    /// for its page to finish loading before it reports ready, so the sweep never captures the
    /// loading placeholder.
    enum ReaderScreenshots {
        private static let conversation = Route.reader(
            ReaderFixtures.context(opening: ReaderFixtures.conversationRowId))

        /// A genuine timeout means the page never became what it claims to be — hanging here,
        /// rather than returning, is what keeps `screenshotReady` from ever reporting this
        /// screen ready: the sweep's own poll of `/screen/current` then times out and fails the
        /// run honestly, instead of publishing a screenshot of whatever is actually on screen.
        /// Typed `-> Void`, not `-> Never`, even though it never actually returns — a
        /// `Never`-returning call used as a `guard`'s `return` expression does not always infer
        /// against an async closure's declared `Void` result.
        private static func neverReady() async {
            while true { try? await Task.sleep(nanoseconds: 60 * 60 * 1_000_000_000) }
        }

        /// The page with a message over it, shown for as long as the picture takes.
        private static func message(_ id: String, _ text: String, undo: Bool) -> MVScreenshotEntry {
            let toast = MVToast(
                variant: undo ? .success : .info, message: text, duration: 120, actionTitle: undo ? "Undo" : nil,
                action: undo ? { @Sendable () -> Void in } : nil)
            return MVScreenshotEntry(id: id, destination: .route(conversation)) { environment, _ in
                guard await ReaderDebugHook.waitUntilLoaded() else {
                    await neverReady()
                    return
                }
                environment.toasts.show(toast)
                try? await Task.sleep(nanoseconds: 600_000_000)
            }
        }

        static let entries: [MVScreenshotEntry] = [
            MVScreenshotEntry(id: "reader-default", destination: .route(conversation)) { _, _ in
                guard await ReaderDebugHook.waitUntilLoaded() else {
                    await neverReady()
                    return
                }
            },
            message("reader-undo", "This mail moved to Trash", undo: true),
            message("reader-undo-conversation", "Conversation moved to Archive", undo: true),
            message("reader-moved-elsewhere", "This mail was moved to Archive", undo: false),
            // Two unread mails around a reply: both unfolded, and which one the buttons are for.
            MVScreenshotEntry(id: "reader-conversation", destination: .route(.reader(ReaderFixtures.groupedContext())))
            {
                _, _ in
                guard await ReaderDebugHook.waitUntilLoaded() else {
                    await neverReady()
                    return
                }
            },
            MVScreenshotEntry(
                id: "reader-conversation-options", destination: .route(.reader(ReaderFixtures.groupedContext()))
            ) { _, _ in
                guard await ReaderDebugHook.waitUntilLoaded() else {
                    await neverReady()
                    return
                }
                ReaderDebugHook.active?.showOptionsPreview()
                try? await Task.sleep(nanoseconds: 800_000_000)
            },
            MVScreenshotEntry(id: "reader-zoomed", destination: .route(conversation)) { _, _ in
                guard await ReaderDebugHook.waitUntilLoaded() else {
                    await neverReady()
                    return
                }
                ReaderDebugHook.active?.zoomCurrentPage(to: 2)
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard (ReaderDebugHook.active?.currentZoomScale ?? 0) >= 1.5 else {
                    await neverReady()
                    return
                }
            },
            // A system menu cannot be opened without a touch, so this shows the menu's own
            // content in a sheet — the same groups, in the same order.
            MVScreenshotEntry(id: "reader-options", destination: .route(conversation)) { _, _ in
                guard await ReaderDebugHook.waitUntilLoaded() else {
                    await neverReady()
                    return
                }
                ReaderDebugHook.active?.showOptionsPreview()
                try? await Task.sleep(nanoseconds: 800_000_000)
            },
            MVScreenshotEntry(
                id: "reader-invitation",
                destination: .route(.reader(ReaderFixtures.context(opening: ReaderFixtures.invitationRowId)))
            ) { _, _ in
                guard await ReaderDebugHook.waitUntilLoaded(invitationCard: true) else {
                    await neverReady()
                    return
                }
            },
            // Scrolled to its end: nothing of the card is left under the bar.
            MVScreenshotEntry(
                id: "reader-invitation-end",
                destination: .route(.reader(ReaderFixtures.context(opening: ReaderFixtures.invitationRowId)))
            ) { _, _ in
                guard await ReaderDebugHook.waitUntilLoaded(invitationCard: true) else {
                    await neverReady()
                    return
                }
                ReaderDebugHook.active?.scrollCurrentPageToEnd()
                try? await Task.sleep(nanoseconds: 300_000_000)
            },
            MVScreenshotEntry(
                id: "reader-invitation-review",
                destination: .route(.reader(ReaderFixtures.context(opening: ReaderFixtures.reviewRowId)))
            ) { _, _ in
                guard await ReaderDebugHook.waitUntilLoaded(invitationCard: true) else {
                    await neverReady()
                    return
                }
            },
            // The first adaptive fixture body; `Tooling/probes/mail-appearance.sh` pages through the
            // rest from here, measuring and photographing each in both schemes.
            MVScreenshotEntry(
                id: "reader-appearance", destination: .route(.reader(ReaderFixtures.appearanceContext()))
            ) { _, _ in
                guard await ReaderDebugHook.waitUntilLoaded() else {
                    await neverReady()
                    return
                }
            },
            // A glaciered message with an attachment: the provenance banner, the body still
            // rendering, and the bottom bar reading Delete Forever rather than Delete.
            MVScreenshotEntry(id: "reader-glacier", destination: .route(.reader(ReaderFixtures.glacierContext()))) {
                _, _ in
                guard await ReaderDebugHook.waitUntilLoaded() else {
                    await neverReady()
                    return
                }
            },
        ]
    }

#endif
