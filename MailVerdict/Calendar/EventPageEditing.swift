import MailVerdictKit
import SwiftUI

/// What the event page has open over it: the form (Edit, Duplicate) or the question Delete asks.
enum EventPageEditing: Identifiable {
    case form(EventFormRequest)
    case delete(MVEventQuestion)

    var id: String {
        switch self {
        case .form(let request): return "form-\(request.id)"
        case .delete(let question): return "delete-\(question.title)"
        }
    }
}

/// Presents the page's form and its delete question, and says afterwards what happened: the form's
/// message, or the deletion with who was told, then back to where the page was opened from.
struct EventPageEditingModifier: ViewModifier {
    @Binding var editing: EventPageEditing?
    let page: MVEventPageStore
    let connection: AppEnvironment.Connection
    let serverURL: String
    let toasts: MVToastStore
    let leave: () -> Void

    /// A delete is on its way: the question's buttons wait, so a second press sends nothing.
    @State private var deleting = false

    func body(content: Content) -> some View {
        content.sheet(item: $editing) { item in
            sheet(item)
        }
        #if DEBUG
            .onChange(of: CalendarEditing.shared.pageRequest?.id, initial: true) { _, id in
                guard id != nil, let request = CalendarEditing.shared.pageRequest else { return }
                CalendarEditing.shared.pageRequest = nil
                editing = request
            }
            .onChange(of: CalendarEditing.shared.pageAsksDelete) { _, asks in
                guard asks else { return }
                CalendarEditing.shared.pageAsksDelete = false
                if !page.deletesWithUndo, let question = page.deleteQuestion { editing = .delete(question) }
            }
        #endif
    }

    @ViewBuilder
    private func sheet(_ item: EventPageEditing) -> some View {
        switch item {
        case .form(let request):
            EventFormScreen(request: request, connection: connection, serverURL: serverURL) { outcome in
                formFinished(outcome, replacing: request.replacesQueued)
            }
        case .delete(let question):
            EventQuestionSheet(
                question: question, isBusy: deleting,
                onConfirm: { mail, whole in delete(mail: mail, wholeSeries: whole) },
                onCancel: { editing = nil })
        }
    }

    /// A save that replaces a refused event made on this phone lets that one go and leaves its
    /// page, which would otherwise say the event is gone.
    private func formFinished(_ outcome: EventFormOutcome, replacing uid: String?) {
        guard case .saved(let saved) = outcome else { return }
        EventFormToast.show(
            saved, calendarStore: CalendarStoreHolder.shared.store(for: connection, serverURL: serverURL),
            toasts: toasts)
        if let uid {
            leave()
            Task { await page.discardQueued(uid: uid) }
        } else {
            Task { await page.refresh() }
        }
    }

    private func delete(mail: Bool, wholeSeries: Bool) {
        guard !deleting else { return }
        deleting = true
        Task {
            let result = await page.delete(mail: mail, wholeSeries: wholeSeries)
            deleting = false
            editing = nil
            switch result {
            case .deleted(let message):
                toasts.show(MVToast(variant: .success, message: message))
                leave()
            case .failed(let message):
                toasts.show(MVToast(variant: .error, message: message, duration: 0))
            }
        }
    }
}
