import Combine
import MailVerdictKit
import PhotosUI
import SwiftUI
import UIKit

/// Which contact form to open, as a sheet's item.
struct ContactFormRequest: Identifiable {
    let id = UUID()
    let mode: MVContactFormStore.Mode
}

/// How a contact form closed.
enum ContactFormOutcome {
    case saved(ContactResponse)
    case deleted(UUID)
    case cancelled
}

/// Adding or editing a contact, as a full-height sheet: photo, name, company and job title, the
/// labelled lists, the five-field address, birthday, groups as chips, notes, the address book of a
/// new contact, and Delete at the end of an edit. Every rule lives in `MVContactFormStore`; this
/// view draws it and hands every change back.
struct ContactFormScreen: View {
    let onFinish: (ContactFormOutcome) -> Void

    @State private var store: MVContactFormStore
    @State private var askDiscard = false
    @State private var askDelete = false
    @State private var askNewGroup = false
    @State private var newGroupName = ""
    @State private var customLabel: CustomLabelTarget?
    @State private var customLabelText = ""
    @State private var birthdayOpen = false
    @State private var pickingPhoto = false
    @State private var photoItem: PhotosPickerItem?
    @State private var photoFailure: String?
    @State private var pickedImage: UIImage?
    /// The avatar's colour for a new contact, taken when a name or mail field is left, so it does
    /// not change with every letter typed.
    @State private var newAvatarIdentity = ""
    @FocusState private var focus: FormField?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase

    init(
        request: ContactFormRequest, connection: AppEnvironment.Connection, serverURL: String,
        onFinish: @escaping (ContactFormOutcome) -> Void
    ) {
        self.onFinish = onFinish
        let holder = ContactsStoreHolder.shared
        let contacts = holder.store(for: connection, serverURL: serverURL)
        _store = State(initialValue: MVContactFormStore(mode: request.mode, contacts: contacts, drafts: holder.drafts))
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(store.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar }
        }
        .interactiveDismissDisabled(store.isDirty)
        .background(DismissAttemptObserver { attemptClose() })
        .confirmationDialog("Discard changes?", isPresented: $askDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive) {
                Task {
                    await store.discard()
                    close(.cancelled)
                }
            }
            Button("Keep Editing", role: .cancel) {}
        }
        .modifier(
            ContactFormPrompts(
                customLabelShown: customLabelShown,
                customLabelText: $customLabelText, useCustomLabel: applyCustomLabel, newGroupShown: $askNewGroup,
                newGroupName: $newGroupName, addGroup: applyNewGroup)
        )
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { Task { await store.flushDraft() } }
        }
        .onDisappear { Task { await store.closed() } }
        .task {
            #if DEBUG
                ContactsFixtures.activeFormStore = store
            #endif
            if !store.isOpen { await store.open() }
        }
        #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: ContactsDebugState.expandFormBirthday)) { _ in
                birthdayOpen = true
            }
            .onReceive(NotificationCenter.default.publisher(for: ContactsDebugState.askFormCustomLabel)) { _ in
                if let first = store.form.phones.first { askCustomLabel(.phone(first.id)) }
            }
        #endif
    }

    // MARK: - Frame

    @ViewBuilder
    private var content: some View {
        if let failure = store.openFailure {
            ContentUnavailableView(failure, systemImage: "person.crop.circle.badge.xmark")
        } else if !store.isOpen {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                form
                    #if DEBUG
                        .onReceive(NotificationCenter.default.publisher(for: ContactsDebugState.scrollForm)) { note in
                            if let anchor = note.object as? String {
                                proxy.scrollTo(anchor, anchor: .top)
                            }
                        }
                    #endif
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") { attemptClose() }
        }
        ToolbarItem(placement: .confirmationAction) {
            Button("Save") { Task { await save() } }
                .buttonStyle(.borderedProminent)
                .disabled(!store.canSave)
                .accessibilityHint(saveHint)
        }
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button {
                focus = nil
            } label: {
                Label("Hide", systemImage: "keyboard.chevron.compact.down")
            }
        }
    }

    /// Why Save is off: the band's reason, else a phone line's.
    private var saveHint: String {
        store.saveBlockReason ?? (store.form.phonesWithoutDigit.isEmpty ? "" : MVContactForm.phoneNeedsDigit)
    }

    private func attemptClose() {
        if store.isDirty {
            askDiscard = true
        } else {
            Task {
                await store.discard()
                close(.cancelled)
            }
        }
    }

    private func close(_ outcome: ContactFormOutcome) {
        onFinish(outcome)
        dismiss()
    }

    private func save() async {
        focus = nil
        if let saved = await store.save() { close(.saved(saved)) }
    }

    // MARK: - The form

    private var form: some View {
        Form {
            draftLines
            photoSection.id("photo")
            nameSection.id("name")
            entrySection(.phones).id("phones")
            entrySection(.emails).id("emails")
            addressSection.id("addresses")
            birthdaySection.id("birthday")
            entrySection(.websites).id("websites")
            groupsSection.id("groups")
            notesSection.id("notes")
            if store.isNew, store.writableAddressbooks.count > 1 { addressbookSection }
            if !store.isNew { deleteSection.id("delete") }
        }
        .scrollDismissesKeyboard(.interactively)
        // The photo starts right under the bar, not a screen's quarter below it.
        .contentMargins(.top, 4, for: .scrollContent)
        // Why Save is off or did not go through, pinned under the bar wherever the form is scrolled.
        .safeAreaInset(edge: .top, spacing: 0) { saveNotice }
        .onChange(of: focus) { _, field in keepAvatarColour(leaving: field) }
        .task(id: store.isOpen) { newAvatarIdentity = store.avatarIdentity }
        // Presentations hang on the form itself, never on a section whose rows come and go.
        .photosPicker(isPresented: $pickingPhoto, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            Task { await usePhoto(item) }
        }
        .confirmationDialog(store.deleteQuestion.title, isPresented: $askDelete, titleVisibility: .visible) {
            Button(store.deleteQuestion.confirm, role: .destructive) {
                Task {
                    if await store.delete(), case .edit(let id) = store.mode { close(.deleted(id)) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(store.deleteQuestion.message)
        }
    }

    /// What became of an earlier draft, above the fields so it is read first: restored (with
    /// Discard), discarded (with Undo), or another person's unfinished contact waiting.
    @ViewBuilder
    private var draftLines: some View {
        if let line = store.restoredLine {
            Section {
                draftLine(line, symbol: "arrow.uturn.backward.circle", button: "Discard") {
                    store.discardRestored()
                }
            }
        } else if let line = store.discardedLine {
            Section {
                draftLine(line, symbol: "trash", button: "Undo") { store.undoDiscard() }
            }
        }
        if let name = store.waitingDraftName {
            Section {
                draftLine("An unfinished contact is waiting: \(name).", symbol: "doc.badge.clock", button: "Open it") {
                    Task { await store.openWaitingDraft() }
                }
            }
        }
    }

    /// The sentence and its button side by side; at the accessibility sizes the button goes under
    /// the sentence, which would otherwise wrap into a narrow column beside it.
    private func draftLine(_ text: String, symbol: String, button: String, action: @escaping () -> Void)
        -> some View
    {
        let layout =
            dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        return layout {
            Label(text, systemImage: symbol).font(.subheadline)
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
            Button(button, action: action)
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderless)
        }
    }

    /// A refused or failed save or delete, or why Save is off, on a band under the bar.
    @ViewBuilder
    private var saveNotice: some View {
        if let failure = store.saveFailure ?? store.deleteFailure {
            noticeBand {
                Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(MVPalette.destructive)
            }
        } else if let reason = store.saveBlockReason, store.isDirty || !store.isNew {
            noticeBand {
                Text(reason).foregroundStyle(.secondary)
            }
        }
    }

    private func noticeBand<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(.bar)
    }

    /// A new contact's avatar takes its colour once a name or mail field is left.
    private func keepAvatarColour(leaving field: FormField?) {
        switch field {
        case .given?, .family?, .email(_)?: return
        default: newAvatarIdentity = store.avatarIdentity
        }
    }

    // MARK: Photo

    private var photoSection: some View {
        Section {
            VStack(spacing: 8) {
                photoView
                Menu {
                    Button {
                        pickingPhoto = true
                    } label: {
                        Label("Choose Photo", systemImage: "photo.on.rectangle")
                    }
                    if hasPhoto {
                        Button(role: .destructive) {
                            pickedImage = nil
                            store.removePhoto()
                        } label: {
                            Label("Remove Photo", systemImage: "trash")
                        }
                    }
                } label: {
                    Text(hasPhoto ? "Change Photo" : "Add Photo").font(.subheadline.weight(.semibold))
                }
                if let removed = store.removedPhoto {
                    HStack(spacing: 8) {
                        Text("Photo removed").font(.footnote).foregroundStyle(.secondary)
                        Button("Undo") { store.undoRemoval(removed.id) }
                            .font(.footnote.weight(.semibold))
                            .buttonStyle(.borderless)
                    }
                }
                if let photoFailure {
                    Text(photoFailure).font(.footnote).foregroundStyle(MVPalette.destructive)
                }
            }
            .frame(maxWidth: .infinity)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
            .listRowBackground(Color.clear)
        }
        .listSectionSpacing(.compact)
    }

    private var hasPhoto: Bool {
        switch store.form.photo {
        case .set: true
        case .removed: false
        case .unchanged: store.form.hadPhoto
        }
    }

    @ViewBuilder
    private var photoView: some View {
        let name = [store.form.given, store.form.family].joined(separator: " ").trimmingCharacters(in: .whitespaces)
        if let image = pickedImage ?? restoredImage {
            Image(uiImage: image).resizable().scaledToFill().frame(width: 96, height: 96).clipShape(Circle())
        } else if case .unchanged = store.form.photo, let stored = store.storedPhoto {
            AvatarView(identity: store.avatarIdentity, displayName: name, photo: stored, diameter: 96)
        } else if name.isEmpty {
            Image(systemName: "camera")
                .font(.title)
                .foregroundStyle(.secondary)
                .frame(width: 96, height: 96)
                .background(Circle().fill(Color(uiColor: .tertiarySystemFill)))
        } else {
            AvatarView(identity: avatarIdentity, displayName: name, photo: nil, diameter: 96)
        }
    }

    /// The person's colour as the list and their page draw it; a new contact's settles as its
    /// fields are left.
    private var avatarIdentity: String {
        store.isNew ? (newAvatarIdentity.isEmpty ? store.avatarIdentity : newAvatarIdentity) : store.avatarIdentity
    }

    /// A picture chosen before the app was closed, back from the draft.
    private var restoredImage: UIImage? {
        guard case .set(let url) = store.form.photo, let comma = url.firstIndex(of: ","),
            let data = Data(base64Encoded: String(url[url.index(after: comma)...]))
        else { return nil }
        return UIImage(data: data)
    }

    private func usePhoto(_ item: PhotosPickerItem) async {
        photoFailure = nil
        guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data),
            let prepared = ContactPhotoPreparation.squareJPEG(image)
        else {
            photoFailure = "This photo could not be read."
            return
        }
        pickedImage = prepared.image
        store.update { $0.photo = .set(dataURL: MVContactPhotoRules.dataURL(jpeg: prepared.jpeg)) }
    }

    // MARK: Name

    private var nameSection: some View {
        Section {
            LabelledField(
                label: "First name", text: binding(\.given), contentType: .givenName, focus: $focus, field: .given,
                order: order)
            LabelledField(
                label: "Last name", text: binding(\.family), contentType: .familyName, focus: $focus, field: .family,
                order: order)
            LabelledField(
                label: "Company", text: binding(\.company), contentType: .organizationName, focus: $focus,
                field: .company, order: order)
            LabelledField(
                label: "Job title", text: binding(\.jobTitle), contentType: .jobTitle, focus: $focus,
                field: .jobTitle, order: order)
        } footer: {
            // Without a name the contact is called by something else; said before Save, not after.
            if let shownAs = store.form.borrowedName {
                Text("Without a name, this contact is shown as \(shownAs).")
            }
        }
    }

    // MARK: Phones, mail addresses, websites

    enum EntryList {
        case phones, emails, websites
    }

    private func entries(_ list: EntryList) -> [MVContactForm.Entry] {
        switch list {
        case .phones: store.form.phones
        case .emails: store.form.emails
        case .websites: store.form.websites
        }
    }

    private func editEntries(_ list: EntryList, _ change: @escaping (inout [MVContactForm.Entry]) -> Void) {
        store.update { form in
            switch list {
            case .phones: change(&form.phones)
            case .emails: change(&form.emails)
            case .websites: change(&form.websites)
            }
        }
    }

    private func removalList(_ list: EntryList) -> MVContactFormRemoval.List {
        switch list {
        case .phones: .phones
        case .emails: .emails
        case .websites: .websites
        }
    }

    private func entrySection(_ list: EntryList) -> some View {
        Section {
            ForEach(store.entryRows(removalList(list))) { row in
                entryRowOrRemoved(list, row: row)
            }
            AddRowButton(title: addTitle(list)) {
                let entry = MVContactForm.Entry(type: defaultType(list), value: "")
                editEntries(list) { $0.append(entry) }
                focus = field(list, entry.id)
            }
        }
    }

    @ViewBuilder
    private func entryRowOrRemoved(_ list: EntryList, row: MVContactFormRow<MVContactForm.Entry>) -> some View {
        switch row {
        case .item(let entry): entryRow(list, entry: entry)
        case .removed(let removal): RemovedRow(removal: removal) { store.undoRemoval(removal.id) }
        }
    }

    private func entryRow(_ list: EntryList, entry: MVContactForm.Entry) -> some View {
        let id = entry.id
        let kind = removalList(list)
        let layout = labelAndValue(stacked: list != .phones)
        return HStack(spacing: 10) {
            RemoveRowButton(title: removeTitle(list)) { store.removeEntry(id, from: kind) }
            VStack(alignment: .leading, spacing: 4) {
                layout {
                    entryLabel(list, entry: entry)
                    entryField(list, entry: entry)
                }
                if list == .phones, store.form.phonesWithoutDigit.contains(id) {
                    Text(MVContactForm.phoneNeedsDigit).font(.footnote).foregroundStyle(MVPalette.destructive)
                }
            }
        }
    }

    /// A row's label beside its value, or above it where a label column would leave the value a
    /// few letters: at the accessibility sizes, and always for mail addresses and websites, whose
    /// values are long and must be read whole before Save.
    private func labelAndValue(stacked: Bool = false) -> AnyLayout {
        stacked || dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 10))
    }

    private var labelWidth: CGFloat? { dynamicTypeSize.isAccessibilitySize ? nil : formLabelWidth }

    @ViewBuilder
    private func entryLabel(_ list: EntryList, entry: MVContactForm.Entry) -> some View {
        if list == .websites {
            Text("website").font(.caption).foregroundStyle(.secondary)
        } else {
            labelMenu(list, entry: entry)
        }
    }

    private func entryField(_ list: EntryList, entry: MVContactForm.Entry) -> some View {
        let text = Binding(
            get: { entries(list).first { $0.id == entry.id }?.value ?? "" },
            set: { value in
                editEntries(list) { rows in
                    if let index = rows.firstIndex(where: { $0.id == entry.id }) { rows[index].value = value }
                }
            })
        let id = field(list, entry.id)
        return TextField(placeholder(list), text: text)
            .accessibilityLabel(placeholder(list))
            .keyboardType(keyboard(list))
            .textContentType(contentType(list))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($focus, equals: id)
            .modifier(NextField(focus: $focus, field: id, order: order))
    }

    private func labelOptions(_ list: EntryList) -> [MVContactLabels.Option] {
        list == .phones ? MVContactLabels.phone : MVContactLabels.email
    }

    private func labelTitle(_ list: EntryList, _ type: String?) -> String {
        list == .phones ? MVContactLabels.phoneTitle(type) : MVContactLabels.emailTitle(type)
    }

    private func customLabelTarget(_ list: EntryList, _ id: UUID) -> CustomLabelTarget {
        list == .phones ? .phone(id) : .email(id)
    }

    private func labelMenu(_ list: EntryList, entry: MVContactForm.Entry) -> some View {
        let options = labelOptions(list)
        let selected = MVContactLabels.selected(entry.type, in: options) { labelTitle(list, $0) }
        let selectedType: String? = selected?.type
        let target = customLabelTarget(list, entry.id)
        return Menu {
            ForEach(options) { option in
                labelOption(option, isSelected: option.type == selectedType) {
                    editEntries(list) { rows in
                        if let index = rows.firstIndex(where: { $0.id == entry.id }) { rows[index].type = option.type }
                    }
                }
            }
            Button("Custom…") { askCustomLabel(target) }
        } label: {
            LabelMenuTitle(title: labelTitle(list, entry.type))
        }
        .frame(width: labelWidth, alignment: .leading)
    }

    /// One choice of a label menu, ticked when it is the entry's label.
    private func labelOption(
        _ option: MVContactLabels.Option, isSelected: Bool, choose: @escaping () -> Void
    ) -> some View {
        Button(action: choose) {
            if isSelected { Label(option.title, systemImage: "checkmark") } else { Text(option.title) }
        }
    }

    private func keyboard(_ list: EntryList) -> UIKeyboardType {
        switch list {
        case .phones: .phonePad
        case .emails: .emailAddress
        case .websites: .URL
        }
    }

    private func contentType(_ list: EntryList) -> UITextContentType {
        switch list {
        case .phones: .telephoneNumber
        case .emails: .emailAddress
        case .websites: .URL
        }
    }

    private func removeTitle(_ list: EntryList) -> String {
        switch list {
        case .phones: "Remove phone"
        case .emails: "Remove mail address"
        case .websites: "Remove website"
        }
    }

    private func addTitle(_ list: EntryList) -> String {
        switch list {
        case .phones: "Add Phone"
        case .emails: "Add Mail Address"
        case .websites: "Add Website"
        }
    }

    private func placeholder(_ list: EntryList) -> String {
        switch list {
        case .phones: "Phone"
        case .emails: "Mail address"
        case .websites: "Website"
        }
    }

    private func defaultType(_ list: EntryList) -> String? {
        switch list {
        case .phones: MVContactLabels.defaultPhoneType
        case .emails: MVContactLabels.defaultEmailType
        case .websites: nil
        }
    }

    private func field(_ list: EntryList, _ id: UUID) -> FormField {
        switch list {
        case .phones: .phone(id)
        case .emails: .email(id)
        case .websites: .website(id)
        }
    }

    // MARK: Addresses

    private var addressSection: some View {
        Section {
            ForEach(store.addressRows) { row in
                addressRowOrRemoved(row)
            }
            AddRowButton(title: "Add Address") {
                let address = MVContactForm.Address(label: MVContactLabels.defaultAddressType)
                store.update { $0.addresses.append(address) }
                focus = .street(address.id)
            }
        }
    }

    @ViewBuilder
    private func addressRowOrRemoved(_ row: MVContactFormRow<MVContactForm.Address>) -> some View {
        switch row {
        case .item(let address): addressRow(address)
        case .removed(let removal): RemovedRow(removal: removal) { store.undoRemoval(removal.id) }
        }
    }

    private func addressRow(_ address: MVContactForm.Address) -> some View {
        let id = address.id
        let remove: () -> Void = { store.removeAddress(id) }
        let change: (@escaping (inout MVContactForm.Address) -> Void) -> Void = { edit in
            store.update { form in
                if let index = form.addresses.firstIndex(where: { $0.id == id }) { edit(&form.addresses[index]) }
            }
        }
        return AddressBlock(
            address: address, focus: $focus, order: order, labelMenu: addressLabelMenu(address), remove: remove,
            change: change)
    }

    private func addressLabelMenu(_ address: MVContactForm.Address) -> some View {
        let selected = MVContactLabels.selected(address.label, in: MVContactLabels.address) {
            MVContactLabels.addressTitle($0)
        }
        let selectedType: String? = selected?.type
        return Menu {
            ForEach(MVContactLabels.address) { option in
                labelOption(option, isSelected: option.type == selectedType) {
                    store.update { form in
                        if let index = form.addresses.firstIndex(where: { $0.id == address.id }) {
                            form.addresses[index].label = option.type
                        }
                    }
                }
            }
            Button("Custom…") { askCustomLabel(.address(address.id)) }
        } label: {
            LabelMenuTitle(title: MVContactLabels.addressTitle(address.label))
        }
    }

    // MARK: Birthday

    @ViewBuilder
    private var birthdaySection: some View {
        Section {
            if let birthday = store.form.birthday {
                birthdayRow(birthday)
                if birthdayOpen { birthdayEditor(birthday) }
            } else if let unread = store.form.unreadBirthday {
                unreadBirthdayRow(unread)
            } else if let removed = store.removedBirthday {
                RemovedRow(removal: removed) { store.undoRemoval(removed.id) }
            } else {
                AddRowButton(title: "Add Birthday", action: addBirthday)
            }
        }
    }

    private func birthdayRow(_ birthday: MVContactForm.Birthday) -> some View {
        let textColor: Color = birthdayOpen ? MVPalette.tint : .primary
        return HStack(spacing: 10) {
            RemoveRowButton(title: "Remove birthday", action: removeBirthday)
            Text("Birthday").frame(width: labelWidth, alignment: .leading)
            Button {
                birthdayOpen.toggle()
            } label: {
                Text(ContactBirthdayText.text(birthday))
                    .foregroundStyle(textColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
        }
    }

    @ViewBuilder
    private func birthdayEditor(_ birthday: MVContactForm.Birthday) -> some View {
        BirthdayWheels(birthday: birthday) { next in store.update { $0.birthday = next.clamped } }
        Toggle("Year unknown", isOn: yearUnknown)
    }

    private var yearUnknown: Binding<Bool> {
        Binding(
            get: { store.form.birthday?.year == nil },
            set: { unknown in store.setBirthdayYearUnknown(unknown) })
    }

    private func unreadBirthdayRow(_ unread: String) -> some View {
        HStack(spacing: 10) {
            RemoveRowButton(title: "Remove birthday") { store.removeBirthday() }
            Text("Birthday").frame(width: labelWidth, alignment: .leading)
            Text(unread).foregroundStyle(.secondary)
        }
    }

    private func removeBirthday() {
        birthdayOpen = false
        store.removeBirthday()
    }

    private func addBirthday() {
        let today = Calendar.current.dateComponents([.day, .month], from: Date())
        store.update {
            $0.birthday = MVContactForm.Birthday(day: today.day ?? 1, month: today.month ?? 1, year: nil)
        }
        birthdayOpen = true
    }

    // MARK: Groups

    private var groupsSection: some View {
        Section("Groups") {
            AssistantFlowLayout(spacing: 8) {
                ForEach(store.groupChoices, id: \.self) { group in
                    groupButton(group)
                }
                Button {
                    newGroupName = ""
                    askNewGroup = true
                } label: {
                    GroupChip(title: "New Group", isOn: false, symbol: "plus")
                }
                .buttonStyle(.borderless)
            }
            .padding(.vertical, 4)
        }
    }

    private func groupButton(_ group: String) -> some View {
        let isOn = store.form.groups.contains(group)
        let traits: AccessibilityTraits = isOn ? .isSelected : []
        return Button {
            store.toggleGroup(group)
        } label: {
            GroupChip(title: group, isOn: isOn)
        }
        .buttonStyle(.borderless)
        .accessibilityAddTraits(traits)
    }

    // MARK: Notes, address book, delete

    private var notesSection: some View {
        Section("Notes") {
            TextField("Notes", text: binding(\.notes), axis: .vertical)
                .accessibilityLabel("Notes")
                .lineLimit(3...12)
                .focused($focus, equals: .notes)
        }
    }

    private var addressbookSection: some View {
        Section("Address book") {
            Picker(
                "Save in",
                selection: Binding(
                    get: { store.form.addressbookId },
                    set: { id in store.update { $0.addressbookId = id } })
            ) {
                ForEach(store.writableAddressbooks) { book in
                    Text("\(book.displayName) · \(book.davAccountName)").tag(Optional(book.id))
                }
            }
            // A menu on the row: the choice is written on the tap, with no page to go Back from.
            .pickerStyle(.menu)
        }
    }

    private var deleteSection: some View {
        Section {
            Button(role: .destructive) {
                askDelete = true
            } label: {
                Label("Delete Contact", systemImage: "trash")
            }
            .disabled(store.isDeleting)
        }
    }

    // MARK: - Focus order and bindings

    /// Return moves through the fields in the order they are drawn.
    private var order: [FormField] {
        var fields: [FormField] = [.given, .family, .company, .jobTitle]
        fields += store.form.phones.map { FormField.phone($0.id) }
        fields += store.form.emails.map { FormField.email($0.id) }
        for address in store.form.addresses {
            let parts: [FormField] = [
                .street(address.id), .postalCode(address.id), .city(address.id), .region(address.id),
                .country(address.id),
            ]
            fields += parts
        }
        fields += store.form.websites.map { FormField.website($0.id) }
        fields.append(.notes)
        return fields
    }

    // The key path is captured by the binding's sendable closures.
    private func binding(_ path: WritableKeyPath<MVContactForm, String> & Sendable) -> Binding<String> {
        Binding(get: { store.form[keyPath: path] }, set: { value in store.update { $0[keyPath: path] = value } })
    }

    // MARK: - Prompts

    enum CustomLabelTarget: Equatable {
        case phone(UUID)
        case email(UUID)
        case address(UUID)
    }

    private var customLabelShown: Binding<Bool> {
        Binding(get: { customLabel != nil }, set: { if !$0 { customLabel = nil } })
    }

    private func askCustomLabel(_ target: CustomLabelTarget) {
        customLabelText = ""
        customLabel = target
    }

    private func applyCustomLabel() {
        let label = customLabelText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let target = customLabel, !label.isEmpty else { return }
        store.update { form in
            switch target {
            case .phone(let id):
                if let index = form.phones.firstIndex(where: { $0.id == id }) { form.phones[index].type = label }
            case .email(let id):
                if let index = form.emails.firstIndex(where: { $0.id == id }) { form.emails[index].type = label }
            case .address(let id):
                if let index = form.addresses.firstIndex(where: { $0.id == id }) { form.addresses[index].label = label }
            }
        }
        customLabel = nil
    }

    private func applyNewGroup() {
        store.addGroup(named: newGroupName)
        newGroupName = ""
    }
}

/// The two text prompts (a custom label, a new group), kept out of the screen's body so its
/// presentation modifiers stay few.
private struct ContactFormPrompts: ViewModifier {
    @Binding var customLabelShown: Bool
    @Binding var customLabelText: String
    let useCustomLabel: () -> Void
    @Binding var newGroupShown: Bool
    @Binding var newGroupName: String
    let addGroup: () -> Void

    func body(content: Content) -> some View {
        content
            .alert("Custom label", isPresented: $customLabelShown) {
                TextField("Label", text: $customLabelText)
                Button("Cancel", role: .cancel) {}
                Button("Use") { useCustomLabel() }
            }
            .alert("New group", isPresented: $newGroupShown) {
                TextField("Name", text: $newGroupName)
                Button("Cancel", role: .cancel) {}
                Button("Add") { addGroup() }
            } message: {
                Text("The contact goes into the new group. It is kept while at least one contact is in it.")
            }
    }
}

/// Every field Return can move to.
enum FormField: Hashable {
    case given, family, company, jobTitle, notes
    case phone(UUID), email(UUID), website(UUID)
    case street(UUID), postalCode(UUID), city(UUID), region(UUID), country(UUID)
}

/// Return on a field goes to the next one; the last one hides the keyboard.
struct NextField: ViewModifier {
    let focus: FocusState<FormField?>.Binding
    let field: FormField
    let order: [FormField]

    func body(content: Content) -> some View {
        content
            .submitLabel(.next)
            .onSubmit {
                guard let index = order.firstIndex(of: field), index + 1 < order.count else {
                    focus.wrappedValue = nil
                    return
                }
                focus.wrappedValue = order[index + 1]
            }
    }
}

/// The column of a row's label (mobile, private, website, Birthday): as narrow as its words allow,
/// so a mail address in the field beside it is cut as late as possible.
private let formLabelWidth: CGFloat = 76

/// A field with its small label above the value, so two fields are never told apart by position.
struct LabelledField: View {
    let label: String
    @Binding var text: String
    var placeholder: String?
    var contentType: UITextContentType?
    let focus: FocusState<FormField?>.Binding
    let field: FormField
    let order: [FormField]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
                .accessibilityHidden(true)
            // No placeholder repeating the label above it; a hint only where one helps. VoiceOver
            // hears the label as the field's own.
            TextField(placeholder ?? "", text: $text)
                .accessibilityLabel(label)
                .textContentType(contentType)
                .focused(focus, equals: field)
                .modifier(NextField(focus: focus, field: field, order: order))
        }
        // Every line under a field starts where its label does.
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        .accessibilityElement(children: .contain)
    }
}

/// The five labelled parts of one postal address, postal code and city side by side.
private struct AddressBlock<LabelMenu: View>: View {
    let address: MVContactForm.Address
    let focus: FocusState<FormField?>.Binding
    let order: [FormField]
    let labelMenu: LabelMenu
    let remove: () -> Void
    let change: (@escaping (inout MVContactForm.Address) -> Void) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RemoveRowButton(title: "Remove address", action: remove).padding(.top, 14)
            if dynamicTypeSize.isAccessibilitySize {
                // The label above the parts: beside them it would leave the street a few letters.
                VStack(alignment: .leading, spacing: 8) {
                    labelMenu.padding(.top, 14)
                    parts
                }
            } else {
                labelMenu.frame(width: formLabelWidth, alignment: .leading).padding(.top, 14)
                parts
            }
        }
    }

    private var parts: some View {
        VStack(alignment: .leading, spacing: 8) {
            part("Street", "Street and number", \.street, .street(address.id), .fullStreetAddress)
            Divider()
            HStack(spacing: 12) {
                part("Postal code", "Postal code", \.postalCode, .postalCode(address.id), .postalCode)
                    .frame(maxWidth: 110)
                part("City", "City", \.city, .city(address.id), .addressCity)
            }
            Divider()
            part("Region", "State or province", \.region, .region(address.id), .addressState)
            Divider()
            part("Country", "Country", \.country, .country(address.id), .countryName)
        }
    }

    private func part(
        _ label: String, _ placeholder: String, _ path: WritableKeyPath<MVContactForm.Address, String> & Sendable,
        _ field: FormField, _ contentType: UITextContentType
    ) -> some View {
        LabelledField(
            label: label,
            text: Binding(get: { address[keyPath: path] }, set: { value in change { $0[keyPath: path] = value } }),
            placeholder: placeholder, contentType: contentType, focus: focus, field: field, order: order)
    }
}

/// A line the red minus took out: what it held, struck through, and Undo where its value was,
/// until the form is saved or closed.
private struct RemovedRow: View {
    let removal: MVContactFormRemoval
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "minus.circle").foregroundStyle(.secondary).font(.title3)
            Text(removal.text)
                .strikethrough()
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Undo", action: undo)
                .fontWeight(.semibold)
                .buttonStyle(.borderless)
                .frame(minHeight: 44)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Removed: \(removal.text)")
        .accessibilityAction(named: "Undo", undo)
    }
}

/// The red minus at the start of a removable row.
private struct RemoveRowButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "minus.circle.fill").foregroundStyle(MVPalette.destructive).font(.title3)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(title)
    }
}

/// The green plus that adds a row.
private struct AddRowButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "plus.circle.fill").foregroundStyle(.green).font(.title3)
                Text(title)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
    }
}

/// A label menu's visible part: the label and a small chevron.
private struct LabelMenuTitle: View {
    let title: String

    var body: some View {
        HStack(spacing: 2) {
            Text(title).lineLimit(1)
            Image(systemName: "chevron.down").font(.caption2)
        }
        .foregroundStyle(MVPalette.tint)
    }
}

/// A group chip: ticked and tinted when the contact is in the group.
struct GroupChip: View {
    let title: String
    let isOn: Bool
    var symbol: String?

    var body: some View {
        HStack(spacing: 4) {
            if isOn {
                Image(systemName: "checkmark").font(.caption.weight(.bold))
            } else if let symbol {
                Image(systemName: symbol).font(.caption.weight(.bold))
            }
            Text(title)
        }
        .font(.subheadline.weight(.medium))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .foregroundStyle(isOn ? MVPalette.tint : .primary)
        .background(Capsule().fill(isOn ? MVPalette.tint.opacity(0.15) : Color(uiColor: .secondarySystemFill)))
    }
}

/// Day, month and year as wheels under the birthday row.
private struct BirthdayWheels: View {
    let birthday: MVContactForm.Birthday
    let change: (MVContactForm.Birthday) -> Void

    private static let months = MVContactBirthday.monthNames

    var body: some View {
        HStack(spacing: 0) {
            Picker("Day", selection: value(\.day)) {
                ForEach(1...MVContactForm.Birthday.days(inMonth: birthday.month, year: birthday.year), id: \.self) {
                    Text("\($0)").tag($0)
                }
            }
            Picker("Month", selection: value(\.month)) {
                ForEach(1...12, id: \.self) { Text(Self.months[$0 - 1]).tag($0) }
            }
            if birthday.year != nil {
                Picker(
                    "Year",
                    selection: Binding(
                        get: { birthday.year ?? 1990 },
                        set: { year in
                            var next = birthday
                            next.year = year
                            change(next)
                        })
                ) {
                    ForEach((1900...Calendar.current.component(.year, from: Date())).reversed(), id: \.self) {
                        Text(String($0)).tag($0)
                    }
                }
            }
        }
        .pickerStyle(.wheel)
        .frame(height: 150)
    }

    private func value(_ path: WritableKeyPath<MVContactForm.Birthday, Int> & Sendable) -> Binding<Int> {
        Binding(
            get: { birthday[keyPath: path] },
            set: { newValue in
                var next = birthday
                next[keyPath: path] = newValue
                change(next)
            })
    }
}

/// "12 March 1992", or "12 March" without a year.
enum ContactBirthdayText {
    static func text(_ birthday: MVContactForm.Birthday) -> String {
        MVContactBirthday(birthday.wire)?.dateText(calendar: Calendar(identifier: .gregorian)) ?? birthday.wire
    }
}

/// A picked photo made ready to send: cropped to a centred square, at most 512 px a side, JPEG.
@MainActor
enum ContactPhotoPreparation {
    static func squareJPEG(_ image: UIImage) -> (image: UIImage, jpeg: Data)? {
        let size = image.size
        let side = min(size.width, size.height)
        guard side > 0 else { return nil }
        let target = min(side * image.scale, CGFloat(MVContactPhotoRules.maxSide))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: target, height: target), format: format)
        let scale = target / side
        let drawn = renderer.image { _ in
            let origin = CGPoint(x: -(size.width - side) / 2 * scale, y: -(size.height - side) / 2 * scale)
            image.draw(in: CGRect(origin: origin, size: CGSize(width: size.width * scale, height: size.height * scale)))
        }
        // A lower quality only when the picture would not fit the server's limit.
        for quality in [0.85, 0.7, 0.5] as [CGFloat] {
            if let jpeg = drawn.jpegData(compressionQuality: quality),
                MVContactPhotoRules.dataURL(jpeg: jpeg).count <= MVContactPhotoRules.maxDataURLLength
            {
                return (drawn, jpeg)
            }
        }
        return nil
    }
}
