import Foundation
import MailVerdictKit
import Observation
import SwiftUI

/// Which quick sheet to show, as a sheet's item: its store is made when it opens, so a kept draft
/// is read once.
struct QuickEventRequest: Identifiable {
    let id = UUID()
    let store: MVQuickEventStore
}

/// Which event form to open, as a sheet's item.
struct EventFormRequest: Identifiable {
    let id = UUID()
    let mode: MVEventFormStore.Mode
    /// A refused event made on this phone that a save of this form replaces.
    var replacesQueued: String? = nil
}

/// The quick sheet the calendar presents: one place that opens it, so the +, a long press in a
/// grid and a person's page all reach the same sheet. Each screen presents its own event form.
@Observable
@MainActor
final class CalendarEditing {
    static let shared = CalendarEditing()

    var quickSheet: QuickEventRequest?
    /// The last closed sheet's write of its line. The next sheet reads the stored line only after
    /// it, so a + tapped right after a Discard never brings the discarded line back.
    @ObservationIgnored var quickDraftWrite: Task<Void, Never>?

    /// Opens the quick sheet for `context`: the day and, from a grid, the time pressed; or a
    /// person to start the title with.
    func openQuick(_ context: MVQuickEventStore.Context, connection: AppEnvironment.Connection, serverURL: String) {
        let holder = CalendarStoreHolder.shared
        let calendarStore = holder.store(for: connection, serverURL: serverURL)
        quickSheet = QuickEventRequest(
            store: MVQuickEventStore(
                context: context, calendarStore: calendarStore, drafts: holder.drafts, now: holder.clock))
    }

    #if DEBUG
        /// The form on screen, for a screenshot that fills it before the picture.
        var activeFormStore: MVEventFormStore?
        /// What a screenshot asks the event page on screen to open over itself.
        var pageRequest: EventPageEditing?
        /// A screenshot asks the open form to show its Repeat list.
        var formShowsRepeat = false
        /// A screenshot asks the open form to show the wheel under Starts' time.
        var formOpensStartTime = false
        /// A screenshot asks the open form to scroll its reminders into view.
        var formScrollsToReminders = false
        /// A screenshot asks the page on screen for its delete question.
        var pageAsksDelete = false
        /// A screenshot presses More in the quick sheet.
        var quickOpensMore = false
        /// A screenshot presses the quick sheet's Guests chip.
        var quickShowsGuests = false
    #endif
}

/// Presents the quick sheet over whatever the stack shows: the calendar, a person's page, a mail.
/// It hangs on the app's one navigation stack, so every way in opens the same sheet once.
struct CalendarQuickSheetPresenter: ViewModifier {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var editing = CalendarEditing.shared

    func body(content: Content) -> some View {
        content.sheet(item: $editing.quickSheet) { request in
            QuickEventSheet(
                store: request.store, connection: connection, serverURL: environment.backendURL,
                toasts: environment.toasts)
        }
    }
}
