#if DEBUG

    import Foundation
    import MailVerdictKit
    import Observation

    /// The mail list's screenshot states, all over the fixture folder: the list itself, select
    /// mode with rows ticked, and the Options sheet a short left swipe opens. UIKit offers no way
    /// to open a row's swipe actions without a real gesture, so the swipe's own revealed buttons
    /// are a device check rather than a sweep entry. A scene that does not reach what it pictures
    /// never reports ready, so the sweep fails on it.
    enum MailListScreenshots {
        static let entries: [MVScreenshotEntry] = [
            MVScreenshotEntry(id: "list", destination: .route(route)) { _, _ in
                _ = await loadedStore()
            },
            // The message after an action, over the bar whose buttons come next.
            MVScreenshotEntry(id: "list-undo", destination: .route(route)) { _, _ in
                let store = await loadedStore()
                let row = await firstRow(of: store)
                store.perform(.delete, on: row.id)
                try? await Task.sleep(for: .milliseconds(700))
            },
            MVScreenshotEntry(id: "list-unsent-notice", destination: .route(route)) { _, _ in
                let store = await loadedStore()
                NotificationsFixtures.registerUnsent()
                store.apply([.notificationsChanged])
                let inView = { @MainActor in MailListDebugState.shared.current?.noticesInView == true }
                await require("the unsent notices in view", inView)
                // Asked again once settled: a later read or layout pass could take them away.
                try? await Task.sleep(for: .milliseconds(400))
                await require("the unsent notices still in view", inView)
            },
            MVScreenshotEntry(id: "list-select-mode", destination: .route(route)) { _, _ in
                let store = await loadedStore()
                store.setSelecting(true)
                for row in store.rows.prefix(3) { store.toggleSelection(of: row.id) }
                await require("3 rows ticked") {
                    let state = MailListDebugState.shared.current
                    return state?.isSelecting == true && (state?.selectionCount ?? 0) == 3
                }
            },
            MVScreenshotEntry(id: "list-swipe-options", destination: .route(route)) { _, _ in
                let row = await firstRow(of: await loadedStore())
                MailListScreenshotStage.shared.optionsRowId = row.id
                await require("the Options sheet") { MailListScreenshotStage.shared.isOptionsSheetVisible }
            },
            MVScreenshotEntry(id: "list-move-picker", destination: .route(route)) { _, _ in
                let row = await firstRow(of: await loadedStore())
                MailListScreenshotStage.shared.movePickerRowId = row.id
                await require("the Move picker") { MailListScreenshotStage.shared.isMovePickerVisible }
                // `MovePickerSheet` loads its own target list asynchronously from a fixture
                // response after it appears — `isMovePickerVisible` only means the sheet is on
                // screen, not that its list (the glacier row among the targets) has painted yet.
                try? await Task.sleep(for: .milliseconds(300))
            },
            // The glacier's own folder as the open list — its toolbar carries Select and Mark
            // All as Read (both now resolve against it server-side) but no Empty Folder…, since
            // that one's confirmation count still resolves against the live `messages` table
            // alone and would always read 0.
            MVScreenshotEntry(id: "list-glacier", destination: .route(glacierRoute)) { _, _ in
                _ = await loadedStore()
            },
            // Select mode within the glacier's own list — the Options menu (mark read/unread,
            // star/unstar, move) and the bottom bar's Archive/Delete all now resolve a glacier
            // selection server-side; only the junk toggle stays out, spam rulings on glaciered
            // mail still being unsupported.
            MVScreenshotEntry(id: "list-glacier-select-mode", destination: .route(glacierRoute)) { _, _ in
                let store = await loadedStore()
                store.setSelecting(true)
                for row in store.rows.prefix(2) { store.toggleSelection(of: row.id) }
                await require("2 rows ticked") {
                    let state = MailListDebugState.shared.current
                    return state?.isSelecting == true && (state?.selectionCount ?? 0) == 2
                }
            },
        ]

        private static let route = Route.list(MVMailListFixtures.scope, aroundMessageId: nil)
        private static let glacierRoute = Route.list(MVMailListFixtures.glacierScope, aroundMessageId: nil)

        /// The fixture list's store once its rows are on screen — the controller has applied
        /// them, not merely the store loaded them.
        @MainActor
        private static func loadedStore() async -> MVMailListStore {
            await require("the list's rows") {
                MailListScreenshotStage.shared.store?.phase == .loaded
                    && (MailListDebugState.shared.current?.loadedCount ?? 0) > 0
            }
            guard let store = MailListScreenshotStage.shared.store else { return await neverReady("the list's store") }
            return store
        }

        @MainActor
        private static func firstRow(of store: MVMailListStore) async -> MessageSummary {
            guard let row = store.rows.first else { return await neverReady("a first row") }
            return row
        }

        @MainActor
        private static func require(_ what: String, _ condition: @MainActor () -> Bool) async {
            for _ in 0..<100 {
                if condition() { return }
                try? await Task.sleep(for: .milliseconds(50))
            }
            if !condition() { let _: Void = await neverReady(what) }
        }

        /// Says in the log what was missing and where the list stood, then never returns.
        @MainActor
        private static func neverReady<T>(_ what: String) async -> T {
            let state = MailListDebugState.shared.current
            let measured = state.map {
                "rows=\($0.loadedCount) shownNotices=\($0.shownNoticeCount) noticeHeight=\($0.noticeHeight) "
                    + "offset=\($0.contentOffsetY) topInset=\($0.topInset) onScreen=\($0.isOnScreen)"
            }
            let held = MailListScreenshotStage.shared.store?.unsentNotices.count ?? -1
            DebugLogBuffer.shared.append(
                .error, "screenshot",
                "not ready, missing \(what): storeNotices=\(held) \(measured ?? "no list state")")
            // Never resumed: the screen stays unreported and the sweep fails on it.
            return await withUnsafeContinuation { (_: UnsafeContinuation<T, Never>) in }
        }
    }

    /// Screenshot states that are not a `Route`: which row's Options sheet to open, and whether
    /// it has appeared.
    @Observable
    @MainActor
    final class MailListScreenshotStage {
        static let shared = MailListScreenshotStage()

        @ObservationIgnored weak var store: MVMailListStore?
        var optionsRowId: UUID?
        var isOptionsSheetVisible = false
        /// Which row's Move picker to open with no touch available, and whether it has appeared —
        /// the fixture folder order carries a glacier target, so this is what the sweep uses to
        /// show it.
        var movePickerRowId: UUID?
        var isMovePickerVisible = false
    }

#endif
