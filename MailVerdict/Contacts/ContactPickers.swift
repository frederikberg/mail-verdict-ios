import MailVerdictKit
import SwiftUI

/// "Add to Group": the groups of the book, and a new one by name. Picking one closes the sheet.
struct ContactGroupPicker: View {
    let groups: [String]
    let pick: (String) -> Void

    @State private var newName = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("New group", text: $newName)
                            .submitLabel(.done)
                            .onSubmit(addNew)
                        Button("Add", action: addNew)
                            .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                if !groups.isEmpty {
                    Section("Groups") {
                        ForEach(groups, id: \.self) { group in
                            Button {
                                choose(group)
                            } label: {
                                Label(group, systemImage: "tag").foregroundStyle(.primary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add to Group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func addNew() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        // A name that exists in another case is that group, not a second one.
        choose(groups.first { $0.lowercased() == name.lowercased() } ?? name)
    }

    private func choose(_ group: String) {
        pick(group)
        dismiss()
    }
}

/// "Add to a Contact…": the person's writable contacts, searched as typed; picking one adds the
/// address to it, once: a second tap while the sheet closes writes nothing.
struct ContactPicker: View {
    let store: MVContactsStore
    let title: String
    let pick: (ContactResponse) -> Void

    @State private var query = ""
    @State private var picked = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(store.writableContacts(matching: query)) { contact in
                Button {
                    guard !picked else { return }
                    picked = true
                    pick(contact)
                    dismiss()
                } label: {
                    row(contact)
                }
            }
            .searchable(
                text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Name, mail, phone"
            )
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func row(_ contact: ContactResponse) -> some View {
        let name = MVContactNames.shownName(contact)
        let line: String? = contact.emails.first?.email ?? contact.organization
        return HStack(spacing: 12) {
            AvatarView(
                identity: MVContactNames.avatarIdentity(contact), displayName: name,
                photo: contact.photo?.avatarSource(contactId: contact.id), diameter: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).foregroundStyle(.primary)
                if let line {
                    Text(line).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
    }
}
