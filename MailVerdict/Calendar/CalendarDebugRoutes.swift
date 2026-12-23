#if DEBUG

    import Foundation
    import MailVerdictKit

    /// `/calendar/state`: what the calendar List holds and where it is: the row count, each kind's
    /// height, the content height and offset, the row at the top of the viewport and how far past
    /// it, the first visible rows, the largest difference between a visible row's own height and
    /// its kind's height (anything above a point is a row drawn past its cell), the selected day,
    /// a jump still owed, and which months are known, loading or failed. The measurement behind
    /// "the List never jumps" without a screenshot.
    enum CalendarDebugRoutes {
        static func register(_ router: inout DebugRouter) {
            router.register("GET", "/calendar/state") { _ in
                .encoding(CalendarDebugState.shared.snapshot() ?? CalendarDebugSnapshot.empty)
            }
            router.register("GET", "/calendar/event/state") { _ in
                .encoding(CalendarEventDebugState.shared.snapshot())
            }
            router.register("GET", "/calendar/edit/state") { _ in
                .encoding(CalendarEditDebugState.shared.snapshot())
            }
        }
    }

    struct CalendarDebugSnapshot: Encodable, Sendable {
        let rowCount: Int
        let heights: [String: Double]
        let contentHeight: Double
        let offsetY: Double
        let anchorRow: String?
        let anchorDelta: Double?
        let firstVisibleRows: [String]
        let worstHeightDifference: Double?
        let selectedDay: String
        let pendingJump: String?
        let knownMonths: [String]
        let loadingMonths: [String]
        let failedMonths: [String]
        let queued: Int
        let savedCopyAt: Date?

        static let empty = CalendarDebugSnapshot(
            rowCount: 0, heights: [:], contentHeight: 0, offsetY: 0, anchorRow: nil, anchorDelta: nil,
            firstVisibleRows: [], worstHeightDifference: nil, selectedDay: "", pendingJump: nil, knownMonths: [],
            loadingMonths: [], failedMonths: [], queued: 0, savedCopyAt: nil)
    }

    /// Written on the main thread, read by the debug bridge on its own queue.
    final class CalendarDebugState: @unchecked Sendable {
        static let shared = CalendarDebugState()

        private let lock = NSLock()
        private var latest: CalendarDebugSnapshot?

        func record(_ snapshot: CalendarDebugSnapshot) {
            lock.lock()
            defer { lock.unlock() }
            latest = snapshot
        }

        func snapshot() -> CalendarDebugSnapshot? {
            lock.lock()
            defer { lock.unlock() }
            return latest
        }
    }

    /// `/calendar/event/state`: the open event page's state, its status lines in order, the buttons
    /// it offers, its menu with each entry's availability, and whether it has an answer bar: what
    /// a screenshot of the page cannot show, the menu above all.
    struct CalendarEventDebugSnapshot: Encodable, Sendable {
        struct Entry: Encodable, Sendable {
            let title: String
            let enabled: Bool
        }

        let phase: String
        let title: String?
        let statusLines: [String]
        let actions: [String]
        let menu: [Entry]
        let reminders: [String]
        let reminderObstacle: String?
        let guests: [String]
        let answerBar: String?
    }

    final class CalendarEventDebugState: @unchecked Sendable {
        static let shared = CalendarEventDebugState()

        private let lock = NSLock()
        private var latest = CalendarEventDebugSnapshot(
            phase: "none", title: nil, statusLines: [], actions: [], menu: [], reminders: [], reminderObstacle: nil,
            guests: [], answerBar: nil)

        func record(_ phase: MVEventPageStore.Phase) {
            let snapshot: CalendarEventDebugSnapshot
            switch phase {
            case .shown(let page):
                snapshot = CalendarEventDebugSnapshot(
                    phase: "shown", title: page.title,
                    statusLines: page.statusLines.map { [$0.lead, $0.text].compactMap { $0 }.joined(separator: " ") },
                    actions: page.actions.map(\.title),
                    menu: page.menu.map { .init(title: $0.title, enabled: $0.isEnabled) },
                    reminders: page.reminders?.lines ?? [],
                    reminderObstacle: page.reminders?.obstacle.map {
                        [$0.lead, $0.text].compactMap { $0 }.joined(separator: " ")
                    },
                    guests: [page.invitedBy, page.organizedBy].compactMap { $0 }.map { "\($0.name) (organizer)" }
                        + page.guests.map { "\($0.name): \($0.answer?.title ?? "-")" },
                    answerBar: page.answerBar.map { "\($0.header), current \($0.current?.rawValue ?? "none")" })
            case .loading, .deleted, .unavailable:
                snapshot = CalendarEventDebugSnapshot(
                    phase: "\(phase)", title: nil, statusLines: [], actions: [], menu: [], reminders: [],
                    reminderObstacle: nil, guests: [], answerBar: nil)
            }
            lock.lock()
            defer { lock.unlock() }
            latest = snapshot
        }

        func snapshot() -> CalendarEventDebugSnapshot {
            lock.lock()
            defer { lock.unlock() }
            return latest
        }
    }

    /// `/calendar/edit/state`: the quick sheet as the person sees it: the line, what was understood
    /// in it, the chips in their order with their state, the preview, the confirmation, the notice,
    /// the earlier draft and the question; and the open form's title, save state and question.
    struct CalendarEditDebugSnapshot: Encodable, Sendable {
        struct ChipState: Encodable, Sendable {
            let chip: String
            let text: String
            let set: Bool
            let amber: Bool
            let dimmed: Bool
        }

        let line: String
        let placeholder: String
        let readings: [String]
        let chips: [ChipState]
        let preview: [String]
        let added: String?
        let notice: String?
        let earlierDraft: String?
        let question: String?
        let formTitle: String?
        let formSaveBlock: String?
        let formFailure: String?
        let formQuestion: String?
        let formRestored: String?
    }

    final class CalendarEditDebugState: @unchecked Sendable {
        static let shared = CalendarEditDebugState()

        private let lock = NSLock()
        private var latest = CalendarEditDebugSnapshot(
            line: "", placeholder: "", readings: [], chips: [], preview: [], added: nil, notice: nil,
            earlierDraft: nil, question: nil, formTitle: nil, formSaveBlock: nil, formFailure: nil,
            formQuestion: nil, formRestored: nil)

        @MainActor
        func record(_ quick: MVQuickEventStore?) {
            guard let store = quick ?? CalendarEditing.shared.quickSheet?.store else {
                recordForm()
                return
            }
            let result = store.result
            let preview = store.preview.map { preview in
                [preview.title]
                    + (preview.when + preview.extra).map { part in
                        part.takeBack.map { "\(part.text) [x: \($0)]" } ?? part.text
                    } + [preview.uninvited, preview.guests].compactMap { $0 }
            }
            let form = CalendarEditing.shared.activeFormStore
            let snapshot = CalendarEditDebugSnapshot(
                line: store.line, placeholder: store.placeholder,
                readings: result.readings.map { "\($0.kind.rawValue): \(store.text(of: $0))" },
                chips: store.chips.map {
                    .init(chip: $0.chip.rawValue, text: $0.text, set: $0.isSet, amber: $0.isAmber, dimmed: $0.isDimmed)
                },
                preview: preview ?? [], added: store.added?.message, notice: store.notice,
                earlierDraft: store.earlierDraft?.line, question: store.question?.title,
                formTitle: form?.form.title, formSaveBlock: form?.saveBlockReason, formFailure: form?.saveFailure,
                formQuestion: form?.question.map {
                    [$0.title, $0.change, $0.message, $0.seriesNote, $0.mailNote].compactMap { $0 }.joined(
                        separator: " ")
                },
                formRestored: form?.restoredLine)
            lock.lock()
            defer { lock.unlock() }
            latest = snapshot
        }

        /// The form alone, with no quick sheet under it.
        @MainActor
        private func recordForm() {
            let form = CalendarEditing.shared.activeFormStore
            let snapshot = CalendarEditDebugSnapshot(
                line: "", placeholder: "", readings: [], chips: [], preview: [], added: nil, notice: nil,
                earlierDraft: nil, question: nil, formTitle: form?.form.title, formSaveBlock: form?.saveBlockReason,
                formFailure: form?.saveFailure,
                formQuestion: form?.question.map {
                    [$0.title, $0.change, $0.message, $0.seriesNote, $0.mailNote].compactMap { $0 }.joined(
                        separator: " ")
                },
                formRestored: form?.restoredLine)
            lock.lock()
            defer { lock.unlock() }
            latest = snapshot
        }

        func snapshot() -> CalendarEditDebugSnapshot {
            lock.lock()
            defer { lock.unlock() }
            return latest
        }
    }

#endif
