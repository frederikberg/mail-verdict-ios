import MailVerdictKit
import SwiftUI

/// Settings > Rules: what happens to the person's mail as it arrives, as sentences grouped by what
/// they do. A rule is switched, moved within its group or removed here, the whole list is paused or
/// restored from its history, and the per-account spam and orders switches sit above it. A new rule
/// is described to the assistant; the rule editor stays on the web.
struct RulesScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: MVRulesStore
    @State private var filter = ""
    @State private var confirmingPause = false
    @State private var showingHistory = false
    @State private var deleting: MVRuleRow?
    @State private var restoring: Int?

    init(environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.environment = environment
        self.connection = connection
        _store = State(initialValue: MVRulesStore(apiClient: connection.apiClient))
    }

    private var view: MVRulesView? { store.view(filter: filter) }

    var body: some View {
        content
            .navigationTitle("Rules")
            .accessibilityIdentifier("rules-screen")
            #if DEBUG
                .screenshotReady(route: .rules, environment: environment, connection: connection)
            #endif
            .toolbar { menu }
            .task { await store.load() }
            .refreshable { await store.load() }
            .onChange(of: store.notice) { _, notice in
                guard let notice else { return }
                environment.toasts.show(.init(variant: .warning, message: notice))
                store.notice = nil
            }
            .confirmationDialog("Pause all rules?", isPresented: $confirmingPause, titleVisibility: .visible) {
                Button("Pause Rules", role: .destructive) { run { await store.setPaused(true) } }
            } message: {
                Text(
                    "Nothing will act on your incoming mail until you resume. Mail that arrives meanwhile is not processed afterwards."
                )
            }
            .confirmationDialog(
                "Delete “\(deleting?.stage.name ?? "")”?",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible, presenting: deleting
            ) { row in
                Button("Delete", role: .destructive) { run { await store.delete(stageId: row.id) } }
            } message: { _ in
                Text(
                    "Removes this rule from your list. Mail already processed keeps what it was given; nothing is undone."
                )
            }
            .sheet(isPresented: $showingHistory) { history }
    }

    @ViewBuilder
    private var content: some View {
        if store.document == nil {
            switch store.state {
            case .failed(let error): ErrorStateView(error: error) { Task { await store.load() } }
            default: ProgressView()
            }
        } else if let view {
            List {
                if case .failed(let error) = store.state {
                    Section {
                        Text("Could not load your rules: \(error.mvUserMessage)").foregroundStyle(.red)
                        Button("Try Again") { Task { await store.load() } }
                    }
                }
                introSection
                if view.paused { pausedSection }
                featuresSection
                if view.ruleCount == 0 {
                    Text("No rules yet. Describe one to the assistant, or write one on the web.")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("rules-empty")
                } else if !view.hasMatches {
                    Text("No rule matches “\(filter)”.").foregroundStyle(.secondary)
                }
                ForEach(view.groups.filter { !$0.rows.isEmpty }) { group in
                    Section("\(group.group.label) · \(group.total)") {
                        ForEach(group.rows) { row in
                            RuleRowView(
                                row: row,
                                onToggle: { on in run { await store.setEnabled(stageId: row.id, enabled: on) } },
                                onMove: { direction in
                                    run {
                                        await store.move(
                                            stageId: row.id, direction: direction, members: row.groupMembers)
                                    }
                                },
                                onDelete: { deleting = row })
                        }
                    }
                }
            }
            .searchable(text: $filter, prompt: "Filter by name or what it does")
        }
    }

    private var introSection: some View {
        Section {
            Text(
                "What happens to your mail as it arrives. Rules run from top to bottom; a rule marked stop ends the list for that mail."
            )
            .font(.subheadline).foregroundStyle(.secondary)
            if connection.assistant.isAvailable {
                Button("Describe a Rule") {
                    Task { await environment.openAssistantChat(.rule(messageId: nil), connection: connection) }
                }
                .accessibilityIdentifier("rules-describe")
            }
        }
    }

    private var pausedSection: some View {
        Section {
            Text("Your rules are paused: nothing acts on your incoming mail.")
            Button("Resume") { run { await store.setPaused(false) } }
                .accessibilityIdentifier("rules-resume")
        }
        .listRowBackground(Color.orange.opacity(0.15))
        .accessibilityIdentifier("rules-paused-banner")
    }

    private var featuresSection: some View {
        Section {
            if store.accounts.isEmpty {
                Text("No accounts yet. Add one, then switch these on here.").foregroundStyle(.secondary)
            }
            ForEach(store.accounts) { account in
                VStack(alignment: .leading, spacing: 4) {
                    Text((account.emoji.map { "\($0) " } ?? "") + account.name)
                    Toggle(
                        "Spam detection",
                        isOn: Binding(
                            get: { account.spamEnabled },
                            set: { on in run { await store.setAccountFeature(accountId: account.id, spam: on) } }))
                    Toggle(
                        "Orders and tickets",
                        isOn: Binding(
                            get: { account.ordersEnabled },
                            set: { on in run { await store.setAccountFeature(accountId: account.id, orders: on) } }))
                }
                .accessibilityIdentifier("rules-features-\(account.id)")
            }
        } header: {
            Text("Automatic features")
        } footer: {
            Text(
                "Per account. Spam the model flags is moved to Junk; which model reads your mail is set by the administrator."
            )
        }
    }

    @ToolbarContentBuilder
    private var menu: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            if let view {
                Menu {
                    Button("History", systemImage: "clock.arrow.circlepath") {
                        showingHistory = true
                        run { await store.loadRevisions() }
                    }
                    if view.paused {
                        Button("Resume Rules", systemImage: "play") { run { await store.setPaused(false) } }
                    } else {
                        Button("Pause All Rules", systemImage: "pause") { confirmingPause = true }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("More rule actions")
                .accessibilityIdentifier("rules-menu")
            }
        }
    }

    private var history: some View {
        NavigationStack {
            Group {
                if let revisions = store.revisions {
                    if revisions.isEmpty {
                        Text("No earlier versions.").foregroundStyle(.secondary)
                    } else {
                        List(revisions, id: \.revision) { revision in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Version \(revision.revision)")
                                    Text(
                                        MVDateFormat.fullDate(revision.createdAt) + " · "
                                            + (revision.note ?? "No note")
                                    )
                                    .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if revision.revision == view?.revision {
                                    Text("current").font(.caption).foregroundStyle(.secondary)
                                } else {
                                    Button("Restore") { restoring = revision.revision }
                                        .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Rule History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { showingHistory = false }
                }
            }
            .confirmationDialog(
                "Restore version \(restoring ?? 0)?",
                isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }),
                titleVisibility: .visible, presenting: restoring
            ) { revision in
                Button("Restore") {
                    showingHistory = false
                    run { await store.restore(revision: revision) }
                }
            } message: { _ in
                Text("Your rules become what they were then. The current list stays in the history.")
            }
        }
    }

    /// A refused change is said in a toast and the list shows what the server holds; a clash is
    /// said by the store's own notice.
    private func run(_ write: @escaping () async -> MVRuleWriteOutcome) {
        Task {
            if case .failed(let message) = await write() {
                environment.toasts.show(.init(variant: .error, message: message))
            }
        }
    }
}

private struct RuleRowView: View {
    let row: MVRuleRow
    let onToggle: (Bool) -> Void
    let onMove: (Int) -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(row.stage.name)
                    .fontWeight(.medium)
                    .strikethrough(!row.stage.enabled)
                    .foregroundStyle(row.stage.enabled ? .primary : .secondary)
                Text(sentence)
                    .font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Text(row.scope).font(.caption).foregroundStyle(.secondary)
                    if row.summary.stop { badge("stop", color: .secondary) }
                    if row.summary.permanent { badge("permanent", color: .red) }
                }
                ForEach(row.warnings, id: \.text) {
                    Text($0.text).font(.caption).foregroundStyle(.red)
                }
            }
            Spacer(minLength: 4)
            Toggle("Enabled", isOn: Binding(get: { row.stage.enabled }, set: onToggle))
                .labelsHidden()
                .accessibilityLabel("\(row.stage.name) enabled")
                .accessibilityIdentifier("rule-toggle-\(row.id)")
            Menu {
                Button("Move Up", systemImage: "arrow.up") { onMove(-1) }.disabled(!row.canMoveUp)
                Button("Move Down", systemImage: "arrow.down") { onMove(1) }.disabled(!row.canMoveDown)
                if row.canDelete {
                    Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
                }
            } label: {
                Image(systemName: "ellipsis").frame(width: 32, height: 32).contentShape(Rectangle())
            }
            .accessibilityLabel("Actions for \(row.stage.name)")
            .accessibilityIdentifier("rule-actions-\(row.id)")
        }
        .padding(.vertical, 2)
        .accessibilityIdentifier("rule-\(row.id)")
    }

    /// "If <condition> → <actions>", or the fixed sentence of a built-in step, with what the rule
    /// is about in bold.
    private var sentence: AttributedString {
        var result = AttributedString()
        func add(_ parts: [MVRulePart]) {
            for part in parts {
                var piece = AttributedString(part.text)
                if part.strong { piece.inlinePresentationIntent = .stronglyEmphasized }
                result += piece
            }
        }
        if row.summary.thenParts.isEmpty {
            add(row.summary.whenParts)
        } else {
            result += AttributedString("If ")
            add(row.summary.whenParts)
            result += AttributedString(" → ")
            add(row.summary.thenParts)
        }
        return result
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
            .foregroundStyle(color)
    }
}
