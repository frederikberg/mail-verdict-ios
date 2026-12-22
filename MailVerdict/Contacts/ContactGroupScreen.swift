import MailVerdictKit
import SwiftUI

/// The contacts of one group, opened from a group on a person's page. Pushed, so Back returns to
/// that page; the main list's chip and search are left as they were. A group is a handful of
/// people, so a plain list draws every row.
struct ContactGroupScreen: View {
    let name: String
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: MVContactsStore

    init(name: String, environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.name = name
        self.environment = environment
        self.connection = connection
        _store = State(
            initialValue: ContactsStoreHolder.shared.store(for: connection, serverURL: environment.backendURL))
    }

    var body: some View {
        content
            .navigationTitle(name)
            .navigationSubtitle(countLine)
            .navigationBarTitleDisplayMode(.inline)
            #if DEBUG
                .screenshotReady(route: .contactGroup(name), environment: environment, connection: connection)
            #endif
            .task { await store.load() }
    }

    private var sections: [MVContactsSection] { store.groupSections(name) }

    private var countLine: String {
        let count = sections.reduce(0) { $0 + $1.items.count }
        return count == 1 ? "1 contact" : "\(count) contacts"
    }

    @ViewBuilder
    private var content: some View {
        if sections.isEmpty {
            ContentUnavailableView("No one is in \(name) any more", systemImage: "tag")
        } else {
            List {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.items, id: \.self) { item in row(item) }
                    } header: {
                        Text(section.title)
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    @ViewBuilder
    private func row(_ item: MVContactsItem) -> some View {
        if let data = store.rowData(for: item, searchMarks: false), case .contact(let id) = item {
            Button {
                environment.navigationPath.append(.person(.contact(id)))
            } label: {
                ContactRowView(data: data)
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
        }
    }
}
