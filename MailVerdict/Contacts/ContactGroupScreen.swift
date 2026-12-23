import MailVerdictKit
import SwiftUI

/// The contacts of one group, opened from a group on a person's page. Pushed, so Back returns to
/// that page; the main list's chip and search are left as they were. A group is a handful of
/// people, so a plain list draws every row, and only a larger group is cut by letter headers.
/// "Mail 4" writes one mail to everyone in it who has an address, the reason people keep groups.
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
            .toolbar { mailToolbar }
            #if DEBUG
                .screenshotReady(route: .contactGroup(name), environment: environment, connection: connection)
            #endif
            .task { await store.load() }
    }

    private var sections: [MVContactsSection] { store.groupSections(name) }

    private var recipients: [String] { store.mailRecipients(group: name) }

    @ToolbarContentBuilder
    private var mailToolbar: some ToolbarContent {
        if !recipients.isEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                // Words, not a label: the bar draws a labelled button as its symbol alone, an
                // envelope that says neither what it does nor to how many.
                Button("Mail \(recipients.count)", action: mailGroup)
                    .accessibilityLabel("Mail all \(recipients.count) in \(name)")
            }
        }
    }

    private func mailGroup() {
        guard environment.presentedCompose == nil else { return }
        environment.presentedCompose = ComposeIntent(kind: .mailto(MailtoLink(to: recipients)))
    }

    private var countLine: String {
        count == 1 ? "1 contact" : "\(count) contacts"
    }

    @ViewBuilder
    private var content: some View {
        if sections.isEmpty {
            ContentUnavailableView("No one is in \(name) any more", systemImage: "tag")
        } else {
            List {
                if count < Self.lettersFrom {
                    ForEach(sections.flatMap(\.items), id: \.self) { item in row(item) }
                } else {
                    ForEach(sections) { section in lettered(section) }
                }
            }
            .listStyle(.plain)
        }
    }

    /// A letter header per person would leave a short group mostly headers.
    private static let lettersFrom = 12

    private var count: Int { sections.reduce(0) { $0 + $1.items.count } }

    private func lettered(_ section: MVContactsSection) -> some View {
        Section {
            ForEach(section.items, id: \.self) { item in row(item) }
        } header: {
            Text(section.title)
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
