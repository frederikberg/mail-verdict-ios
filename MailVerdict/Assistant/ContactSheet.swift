import MailVerdictKit
import SwiftUI

/// A contact, read-only — where a contact chip in an assistant chat leads. The app has no contacts
/// screens, so this sheet is the whole of it. An address starts a mail; a phone number, a website
/// and a postal address hand over to the system only after the person taps them.
struct ContactSheet: View {
    let contactId: UUID
    let api: MVApiClient
    let compose: (String) -> Void

    @State private var contact: ContactResponse?
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let contact {
                    details(contact)
                } else if let failure {
                    ErrorStateView(message: failure) { Task { await load() } }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Contact")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        failure = nil
        do {
            contact = try await api.getContact(id: contactId)
        } catch {
            failure = error.mvUserMessage
        }
    }

    private func details(_ contact: ContactResponse) -> some View {
        Form {
            Section {
                Text(contact.summary.isEmpty ? "(no name)" : contact.summary).font(.headline)
                if let organization = contact.organization, !organization.isEmpty {
                    LabeledContent("Organization", value: organization)
                }
                if let title = contact.title, !title.isEmpty {
                    LabeledContent("Title", value: title)
                }
                if let birthday = contact.birthday, !birthday.isEmpty {
                    LabeledContent("Birthday", value: birthday)
                }
            }
            if !contact.emails.isEmpty {
                Section("Email") {
                    ForEach(Array(contact.emails.enumerated()), id: \.offset) { _, email in
                        Button {
                            compose(email.email)
                        } label: {
                            LabeledContent(email.type?.capitalized ?? "Email", value: email.email)
                        }
                    }
                }
            }
            if !contact.phones.isEmpty {
                Section("Phone") {
                    ForEach(Array(contact.phones.enumerated()), id: \.offset) { _, phone in
                        if let url = URL(string: "tel:\(phone.number.filter { $0.isNumber || $0 == "+" })") {
                            Link(destination: url) {
                                LabeledContent(phone.type?.capitalized ?? "Phone", value: phone.number)
                            }
                        } else {
                            LabeledContent(phone.type?.capitalized ?? "Phone", value: phone.number)
                        }
                    }
                }
            }
            if !contact.addresses.isEmpty {
                Section("Address") {
                    ForEach(Array(contact.addresses.enumerated()), id: \.offset) { _, address in
                        VStack(alignment: .leading, spacing: 2) {
                            if let label = address.label {
                                Text(label.capitalized).font(.caption).foregroundStyle(.secondary)
                            }
                            Text(address.text).textSelection(.enabled)
                        }
                    }
                }
            }
            if !contact.urls.isEmpty {
                Section("Websites") {
                    ForEach(contact.urls, id: \.self) { address in
                        if let url = AssistantMarkdown.allowedURL(address) {
                            Link(address, destination: url)
                        } else {
                            Text(address)
                        }
                    }
                }
            }
            if !contact.categories.isEmpty {
                Section("Groups") {
                    Text(contact.categories.joined(separator: ", "))
                }
            }
            if let notes = contact.notes, !notes.isEmpty {
                Section("Notes") {
                    Text(notes).textSelection(.enabled)
                }
            }
            Section {
                LabeledContent("Address Book", value: contact.addressbookName)
            }
        }
    }
}
