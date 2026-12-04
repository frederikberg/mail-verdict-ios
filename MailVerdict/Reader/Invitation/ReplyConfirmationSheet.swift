import MailVerdictKit
import SwiftUI

/// What an RSVP mails, shown before it goes out: recipient, sender, subject and the exact text
/// with the note. "Don't send" records the answer without mailing the organizer.
struct ReplyConfirmationSheet: View {
    let store: InvitationStore
    let reply: RespondRequest.Reply
    /// Runs the chosen answer; `sendReply: false` is "Don't send".
    let onAnswer: (_ note: String, _ sendReply: Bool) -> Void

    @State private var note: String
    @Environment(\.dismiss) private var dismiss

    init(
        store: InvitationStore, reply: RespondRequest.Reply, onAnswer: @escaping (String, Bool) -> Void
    ) {
        self.store = store
        self.reply = reply
        self.onAnswer = onAnswer
        _note = State(initialValue: store.model?.comment ?? "")
    }

    var body: some View {
        NavigationStack {
            if let confirmation = store.confirmation(for: reply, comment: note) {
                Form {
                    Section {
                        Text(confirmation.routing)
                    }
                    Section("Mail") {
                        Text(confirmation.subject).font(.subheadline.weight(.semibold))
                        Text(confirmation.text).font(.footnote).foregroundStyle(.secondary)
                        Text(confirmation.attachmentNote).font(.footnote).foregroundStyle(.secondary)
                    }
                    Section("Note to the organizer (optional)") {
                        TextField("Note", text: $note, axis: .vertical).lineLimit(2...6)
                    }
                    Section {
                        Button("Send reply") { finish(sendReply: true) }
                        Button("Don't send") { finish(sendReply: false) }
                    } footer: {
                        Text("Don't send marks your answer in your own calendar; the organizer is not told.")
                    }
                }
                .navigationTitle(confirmation.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func finish(sendReply: Bool) {
        onAnswer(note, sendReply)
        dismiss()
    }
}
