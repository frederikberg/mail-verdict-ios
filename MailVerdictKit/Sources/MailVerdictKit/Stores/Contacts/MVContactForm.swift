import Foundation

/// What the contact form holds: every field the person can see and change, in the form's own
/// shape. Built from a contact (edit), from a name and a mail address (a new contact from the
/// mail), or empty; turned back into what the server is sent.
///
/// List rows carry an `id` of their own so a row keeps its identity while it is typed in; two forms
/// are compared by their content (`Content`), never by those ids.
public struct MVContactForm: Codable, Equatable, Sendable {

    /// A phone number, a mail address or a website, with the vCard type it is stored under.
    public struct Entry: Codable, Equatable, Sendable, Identifiable {
        public var id: UUID
        /// The vCard `TYPE` as stored (`cell`, `HOME`, a custom word), kept as it was so an entry
        /// the person did not touch is sent back exactly as the server read it.
        public var type: String?
        public var value: String

        public init(id: UUID = UUID(), type: String?, value: String) {
            self.id = id
            self.type = type
            self.value = value
        }
    }

    /// A postal address in the five parts the form shows.
    public struct Address: Codable, Equatable, Sendable, Identifiable {
        public var id: UUID
        public var label: String?
        public var street: String
        public var postalCode: String
        public var city: String
        public var region: String
        public var country: String

        public init(
            id: UUID = UUID(), label: String?, street: String = "", postalCode: String = "", city: String = "",
            region: String = "", country: String = ""
        ) {
            self.id = id
            self.label = label
            self.street = street
            self.postalCode = postalCode
            self.city = city
            self.region = region
            self.country = country
        }

        var isEmpty: Bool {
            [street, postalCode, city, region, country].allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty }
        }
    }

    /// Day, month and, unless "Year unknown", year.
    public struct Birthday: Codable, Equatable, Sendable {
        public var day: Int
        public var month: Int
        public var year: Int?

        public init(day: Int, month: Int, year: Int?) {
            self.day = day
            self.month = month
            self.year = year
        }

        /// The days a month has; February has 29 when the year is unknown, so a 29 February birthday
        /// can be entered without one.
        public static func days(inMonth month: Int, year: Int?) -> Int {
            if month == 2 { return year.map { MVContactBirthday.isLeapYear($0) ? 29 : 28 } ?? 29 }
            return [4, 6, 9, 11].contains(month) ? 30 : 31
        }

        /// This birthday with its day moved into the month when the month or year left it outside
        /// (31 March changed to April is 30 April).
        public var clamped: Birthday {
            var result = self
            result.day = min(day, Self.days(inMonth: month, year: year))
            return result
        }

        /// `YYYY-MM-DD`, or `--MM-DD` without a year: what the server stores.
        public var wire: String {
            let monthDay = String(format: "%02d-%02d", month, day)
            return year.map { String(format: "%04d-", $0) + monthDay } ?? "--\(monthDay)"
        }
    }

    /// The picture: as stored, a new one (a JPEG `data:` URL), or taken away.
    public enum Photo: Codable, Equatable, Sendable {
        case unchanged
        case set(dataURL: String)
        case removed
    }

    public var given: String
    public var family: String
    /// The name parts the form does not show (prefix, middle names, suffix), sent back as read.
    public var otherNameParts: ContactNameIO
    public var company: String
    public var jobTitle: String
    public var phones: [Entry]
    public var emails: [Entry]
    public var addresses: [Address]
    public var websites: [Entry]
    public var birthday: Birthday?
    /// A stored birthday this form cannot read; kept unless the person sets or removes one.
    public var unreadBirthday: String?
    /// The contact's groups (its categories), in order.
    public var groups: [String]
    public var notes: String
    public var photo: Photo
    /// Whether the contact shown has a picture of its own, for "Add photo" or "Change photo".
    public var hadPhoto: Bool
    /// Where a new contact is saved; `nil` when editing.
    public var addressbookId: UUID?

    public init(
        given: String = "", family: String = "", otherNameParts: ContactNameIO = ContactNameIO(), company: String = "",
        jobTitle: String = "", phones: [Entry] = [], emails: [Entry] = [], addresses: [Address] = [],
        websites: [Entry] = [], birthday: Birthday? = nil, unreadBirthday: String? = nil, groups: [String] = [],
        notes: String = "", photo: Photo = .unchanged, hadPhoto: Bool = false, addressbookId: UUID? = nil
    ) {
        self.given = given
        self.family = family
        self.otherNameParts = otherNameParts
        self.company = company
        self.jobTitle = jobTitle
        self.phones = phones
        self.emails = emails
        self.addresses = addresses
        self.websites = websites
        self.birthday = birthday
        self.unreadBirthday = unreadBirthday
        self.groups = groups
        self.notes = notes
        self.photo = photo
        self.hadPhoto = hadPhoto
        self.addressbookId = addressbookId
    }

    // MARK: - Opening

    /// The form over a stored contact. A name stored the old way, whole in the family part, opens
    /// split at its last space; it is written back in parts only if the contact is saved.
    public init(contact: ContactResponse) {
        let name = Self.nameFields(contact)
        let birthday = MVContactBirthday(contact.birthday)
        self.init(
            given: name.given, family: name.family, otherNameParts: name.other,
            company: contact.organization ?? "", jobTitle: contact.title ?? "",
            phones: contact.phones.map { Entry(type: $0.type, value: $0.number) },
            emails: contact.emails.map { Entry(type: $0.type, value: $0.email) },
            addresses: contact.addresses.map { Self.address($0) },
            websites: contact.urls.map { Entry(type: nil, value: $0) },
            birthday: birthday.map { Birthday(day: $0.day, month: $0.month, year: $0.year) },
            unreadBirthday: birthday == nil ? contact.birthday.flatMap { $0.isEmpty ? nil : $0 } : nil,
            groups: contact.categories, notes: contact.notes ?? "", photo: .unchanged, hadPhoto: contact.photo != nil)
    }

    /// A new contact for someone from the mail: their name split at the last space, their address.
    public static func newContact(name: String?, email: String?, addressbookId: UUID?) -> MVContactForm {
        let split = splitName(name ?? "")
        return MVContactForm(
            given: split.given, family: split.family,
            emails: email.map { [Entry(type: MVContactLabels.defaultEmailType, value: $0)] } ?? [],
            addressbookId: addressbookId)
    }

    /// A new contact carrying everything of another one, for copying a contact into one of the
    /// person's own address books. The picture is not copied.
    public static func copy(of contact: ContactResponse, into addressbookId: UUID?) -> MVContactForm {
        var form = MVContactForm(contact: contact)
        form.photo = .unchanged
        form.hadPhoto = false
        form.addressbookId = addressbookId
        return form
    }

    static func address(_ address: ContactAddressIO) -> Address {
        // An address the server holds only as text has no parts: it is all street.
        guard address.hasParts else { return Address(label: address.label, street: address.text) }
        return Address(
            label: address.label, street: address.street, postalCode: address.postalCode, city: address.city,
            region: address.region, country: address.country)
    }

    /// First and last name as the form shows them, and the parts it does not show.
    static func nameFields(_ contact: ContactResponse) -> (given: String, family: String, other: ContactNameIO) {
        guard let name = contact.name else {
            let split = splitName(contact.summary)
            return (split.given, split.family, ContactNameIO())
        }
        let other = ContactNameIO(additional: name.additional, prefix: name.prefix, suffix: name.suffix)
        let isOneString =
            name.given.isEmpty && other == ContactNameIO()
            && name.family.trimmingCharacters(in: .whitespaces) == contact.summary.trimmingCharacters(in: .whitespaces)
        guard isOneString else { return (name.given, name.family, other) }
        let split = splitName(name.family)
        return (split.given, split.family, ContactNameIO())
    }

    /// "Lena Hofmann" is first name "Lena", last name "Hofmann": the last word is the last name, and
    /// a single word stays a last name, as a name stored whole was.
    public static func splitName(_ name: String) -> (given: String, family: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let space = trimmed.lastIndex(where: { $0 == " " }) else { return ("", trimmed) }
        return (
            String(trimmed[..<space]).trimmingCharacters(in: .whitespaces),
            String(trimmed[trimmed.index(after: space)...]).trimmingCharacters(in: .whitespaces)
        )
    }

    // MARK: - Who the form is about

    /// The name as typed, first name first.
    public var typedName: String {
        [given, family].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// The first mail address typed, lower-cased.
    var firstEmail: String? {
        emails.lazy.map { $0.value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.first {
            !$0.isEmpty
        }
    }

    /// Whom a new contact's form was begun from, which its draft is kept under: their mail address,
    /// else their name, else what the form holds. `nil` for the empty form.
    public var prefillSlot: String? {
        var blank = MVContactForm()
        blank.addressbookId = addressbookId
        guard !sameContent(as: blank) else { return nil }
        if let firstEmail { return "mail:\(firstEmail)" }
        if !typedName.isEmpty { return "name:\(typedName.lowercased())" }
        return "form:\(fingerprint)"
    }

    /// Whether two forms are about the same person: a mail address in common, or the same name
    /// where neither has an address.
    public func isAboutTheSamePerson(as other: MVContactForm) -> Bool {
        let mine = Set(emails.map { $0.value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
            .subtracting([""])
        let theirs = Set(other.emails.map { $0.value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
            .subtracting([""])
        if !mine.isEmpty, !theirs.isEmpty { return !mine.isDisjoint(with: theirs) }
        return !typedName.isEmpty && typedName.lowercased() == other.typedName.lowercased()
    }

    /// What colours a new contact's avatar, as the list will once it is saved
    /// (`MVContactNames.avatarIdentity`): the first mail address, else the name typed.
    public var avatarIdentity: String {
        emails.lazy.map { $0.value.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? typedName
    }

    // MARK: - The save rule

    private static func filled(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Why the form cannot be saved yet, or `nil`: a contact needs something the server can show it
    /// by (a name, a company, a mail address or a phone number, the server's own rule), and a new
    /// one an address book to go to.
    public func saveBlockReason(isNew: Bool) -> String? {
        if isNew, addressbookId == nil { return "There is no address book this contact can be saved in." }
        let hasName = Self.filled(given) || Self.filled(family)
        let hasEmail = emails.contains { Self.filled($0.value) }
        let hasPhone = phones.contains { Self.filled($0.value) }
        guard hasName || Self.filled(company) || hasEmail || hasPhone else {
            return "Add a name, a company, a mail address or a phone number to save this contact."
        }
        if case .set(let url) = photo, url.count > MVContactPhotoRules.maxDataURLLength {
            return "The photo is too large to save. Choose a smaller one."
        }
        return nil
    }

    /// The phone lines that hold something but no digit at all ("Lead designer"): never a number
    /// anyone can call, so the form is not saved while one stands. Letters beside digits stay
    /// allowed ("+49 171 555 0142 ext 12"). Said at the line, not in the band under the bar, so no
    /// field moves while it is typed.
    public var phonesWithoutDigit: Set<UUID> {
        Set(phones.filter { Self.filled($0.value) && !$0.value.contains(where: \.isNumber) }.map(\.id))
    }

    public static let phoneNeedsDigit = "A phone number needs at least one digit."

    /// What the list and the page will call the contact while no name is typed: its company, else
    /// its first mail address, else its first number, the order the server names such a card by.
    /// `nil` while a name is typed, or while nothing could name it (Save then says why it is off).
    public var borrowedName: String? {
        guard !Self.filled(given), !Self.filled(family) else { return nil }
        let candidates = [company] + emails.map(\.value) + phones.map(\.value)
        return candidates.lazy.map(Self.trimmed).first { !$0.isEmpty }
    }

    // MARK: - What the server is sent

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var wireName: ContactNameIO {
        ContactNameIO(
            given: Self.trimmed(given), family: Self.trimmed(family), additional: otherNameParts.additional,
            prefix: otherNameParts.prefix, suffix: otherNameParts.suffix)
    }

    var wireEmails: [ContactEmailIO] {
        emails.filter { Self.filled($0.value) }.map { ContactEmailIO(email: Self.trimmed($0.value), type: $0.type) }
    }

    var wirePhones: [ContactPhoneIO] {
        phones.filter { Self.filled($0.value) }.map { ContactPhoneIO(number: Self.trimmed($0.value), type: $0.type) }
    }

    var wireAddresses: [ContactAddressIn] {
        addresses.filter { !$0.isEmpty }.map {
            ContactAddressIn(
                label: $0.label, street: Self.trimmed($0.street), postalCode: Self.trimmed($0.postalCode),
                city: Self.trimmed($0.city), region: Self.trimmed($0.region), country: Self.trimmed($0.country))
        }
    }

    var wireWebsites: [String] { websites.map { Self.trimmed($0.value) }.filter { !$0.isEmpty } }

    var wireBirthday: String { birthday?.wire ?? unreadBirthday ?? "" }

    var wireGroups: [String] {
        var seen = Set<String>()
        return groups.map(Self.trimmed).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// `POST /contacts` for a new contact. `nil` without an address book.
    public func createRequest() -> ContactCreateRequest? {
        guard let addressbookId else { return nil }
        let name = wireName
        let hasName = !name.given.isEmpty || !name.family.isEmpty
        var photoURL: String?
        if case .set(let url) = photo { photoURL = url }
        return ContactCreateRequest(
            addressbookId: addressbookId, name: hasName ? name : nil, emails: wireEmails,
            organization: Self.filled(company) ? Self.trimmed(company) : nil,
            title: Self.filled(jobTitle) ? Self.trimmed(jobTitle) : nil, phones: wirePhones,
            addresses: wireAddresses, birthday: wireBirthday.isEmpty ? nil : wireBirthday, urls: wireWebsites,
            notes: Self.filled(notes) ? notes.trimmingCharacters(in: .whitespacesAndNewlines) : nil,
            categories: wireGroups, photoDataUrl: photoURL)
    }

    /// The fields an edit sends: those the person changed from `base`, and the name when the form
    /// opened a name stored whole split in two, which saving writes back in its parts.
    public func fieldsToSend(base: MVContactForm, contact: ContactResponse) -> Set<Field> {
        var fields = changedFields(from: base)
        if base.wireName != (contact.name ?? ContactNameIO(family: contact.summary)) { fields.insert(.name) }
        return fields
    }

    /// `PATCH /contacts/{id}` carrying only what differs from the contact as the server holds it,
    /// so every other field, and every entry of a list that is still in it, keeps its stored line.
    /// A field emptied is sent as `""` or `[]`, which is how the server clears it.
    public func updateRequest(against contact: ContactResponse) -> ContactUpdateRequest {
        var request = ContactUpdateRequest()
        let storedName = contact.name ?? ContactNameIO(family: contact.summary)
        if wireName != storedName { request.name = wireName }
        if wireEmails != contact.emails { request.emails = wireEmails }
        if Self.trimmed(company) != (contact.organization ?? "") { request.organization = Self.trimmed(company) }
        if Self.trimmed(jobTitle) != (contact.title ?? "") { request.title = Self.trimmed(jobTitle) }
        if wirePhones != contact.phones { request.phones = wirePhones }
        let storedAddresses = contact.addresses.map { MVContactForm.address($0) }.map {
            ContactAddressIn(
                label: $0.label, street: $0.street, postalCode: $0.postalCode, city: $0.city, region: $0.region,
                country: $0.country)
        }
        if wireAddresses != storedAddresses { request.addresses = wireAddresses }
        if wireBirthday != (contact.birthday ?? "") { request.birthday = wireBirthday }
        if wireWebsites != contact.urls { request.urls = wireWebsites }
        let notesText = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if notesText != (contact.notes ?? "") { request.notes = notesText }
        if wireGroups != contact.categories { request.categories = wireGroups }
        switch photo {
        case .unchanged: break
        case .set(let url): request.photoDataUrl = url
        case .removed: if contact.photo != nil { request.photoDataUrl = "" }
        }
        return request
    }

    // MARK: - Content, changes and the fingerprint

    /// The fields a draft and a comparison look at, one value each.
    public enum Field: String, Codable, CaseIterable, Sendable {
        case name, company, jobTitle, phones, emails, addresses, websites, birthday, groups, notes, photo, addressbook
    }

    /// The form's content without the rows' ids: what "the same form" means.
    struct Content: Codable, Equatable {
        struct EntryContent: Codable, Equatable {
            let type: String?
            let value: String
        }
        struct AddressContent: Codable, Equatable {
            let label: String?
            let street, postalCode, city, region, country: String
        }
        let given, family, company, jobTitle, notes: String
        let otherNameParts: ContactNameIO
        let phones, emails, websites: [EntryContent]
        let addresses: [AddressContent]
        let birthday: String
        let groups: [String]
        let photo: Photo
        let addressbookId: UUID?
    }

    var content: Content {
        func entries(_ list: [Entry]) -> [Content.EntryContent] { list.map { .init(type: $0.type, value: $0.value) } }
        return Content(
            given: given, family: family, company: company, jobTitle: jobTitle, notes: notes,
            otherNameParts: otherNameParts, phones: entries(phones), emails: entries(emails),
            websites: entries(websites),
            addresses: addresses.map {
                .init(
                    label: $0.label, street: $0.street, postalCode: $0.postalCode, city: $0.city, region: $0.region,
                    country: $0.country)
            }, birthday: wireBirthday, groups: groups, photo: photo, addressbookId: addressbookId)
    }

    /// Whether two forms hold the same thing, whatever their rows' ids.
    public func sameContent(as other: MVContactForm) -> Bool { content == other.content }

    /// The fields where this form differs from `base`.
    public func changedFields(from base: MVContactForm) -> Set<Field> {
        let mine = content
        let theirs = base.content
        var changed = Set<Field>()
        if mine.given != theirs.given || mine.family != theirs.family { changed.insert(.name) }
        if mine.company != theirs.company { changed.insert(.company) }
        if mine.jobTitle != theirs.jobTitle { changed.insert(.jobTitle) }
        if mine.phones != theirs.phones { changed.insert(.phones) }
        if mine.emails != theirs.emails { changed.insert(.emails) }
        if mine.addresses != theirs.addresses { changed.insert(.addresses) }
        if mine.websites != theirs.websites { changed.insert(.websites) }
        if mine.birthday != theirs.birthday { changed.insert(.birthday) }
        if mine.groups != theirs.groups { changed.insert(.groups) }
        if mine.notes != theirs.notes { changed.insert(.notes) }
        if mine.photo != theirs.photo { changed.insert(.photo) }
        if mine.addressbookId != theirs.addressbookId { changed.insert(.addressbook) }
        return changed
    }

    /// Only the fields changed from `base`, as an edit's draft keeps them.
    public func changes(from base: MVContactForm) -> Changes {
        let fields = changedFields(from: base)
        var changes = Changes()
        if fields.contains(.name) { changes.name = Changes.Name(given: given, family: family) }
        if fields.contains(.company) { changes.company = company }
        if fields.contains(.jobTitle) { changes.jobTitle = jobTitle }
        if fields.contains(.phones) { changes.phones = phones }
        if fields.contains(.emails) { changes.emails = emails }
        if fields.contains(.addresses) { changes.addresses = addresses }
        if fields.contains(.websites) { changes.websites = websites }
        if fields.contains(.birthday) {
            changes.birthday = Changes.BirthdayValue(value: birthday, unread: unreadBirthday)
        }
        if fields.contains(.groups) { changes.groups = groups }
        if fields.contains(.notes) { changes.notes = notes }
        if fields.contains(.photo) { changes.photo = photo }
        return changes
    }

    /// The fields an edit changed, each whole; a field missing here was not touched.
    public struct Changes: Codable, Equatable, Sendable {
        public struct Name: Codable, Equatable, Sendable {
            public var given: String
            public var family: String
        }
        /// A birthday set, or taken away (`value` and `unread` both `nil`).
        public struct BirthdayValue: Codable, Equatable, Sendable {
            public var value: Birthday?
            public var unread: String?
        }
        public var name: Name?
        public var company: String?
        public var jobTitle: String?
        public var phones: [Entry]?
        public var emails: [Entry]?
        public var addresses: [Address]?
        public var websites: [Entry]?
        public var birthday: BirthdayValue?
        public var groups: [String]?
        public var notes: String?
        public var photo: Photo?

        public init() {}

        public var isEmpty: Bool { self == Changes() }
    }

    /// This form with `changes` laid over it: a changed field takes the person's value whole.
    public func applying(_ changes: Changes) -> MVContactForm {
        var form = self
        if let name = changes.name {
            form.given = name.given
            form.family = name.family
        }
        if let company = changes.company { form.company = company }
        if let jobTitle = changes.jobTitle { form.jobTitle = jobTitle }
        if let phones = changes.phones { form.phones = phones }
        if let emails = changes.emails { form.emails = emails }
        if let addresses = changes.addresses { form.addresses = addresses }
        if let websites = changes.websites { form.websites = websites }
        if let birthday = changes.birthday {
            form.birthday = birthday.value
            form.unreadBirthday = birthday.unread
        }
        if let groups = changes.groups { form.groups = groups }
        if let notes = changes.notes { form.notes = notes }
        if let photo = changes.photo { form.photo = photo }
        return form
    }

    /// A short, stable digest of every field the form shows: an edit's draft keeps the one of the
    /// contact as it was when the draft began, so reopening can tell whether the contact changed
    /// since. Stable across launches (FNV-1a over sorted-key JSON), never a security measure.
    public var fingerprint: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let basis = content
        let shown = Content(
            given: basis.given, family: basis.family, company: basis.company, jobTitle: basis.jobTitle,
            notes: basis.notes, otherNameParts: basis.otherNameParts, phones: basis.phones, emails: basis.emails,
            websites: basis.websites, addresses: basis.addresses, birthday: basis.birthday, groups: basis.groups,
            photo: .unchanged, addressbookId: nil)
        let data = (try? encoder.encode(shown)) ?? Data()
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}

extension ContactUpdateRequest {
    /// Only the fields named: what the person changed in the form, so a field changed on another
    /// device while the form was open is not written back with the value the form opened on.
    public func keeping(_ fields: Set<MVContactForm.Field>) -> ContactUpdateRequest {
        var kept = ContactUpdateRequest()
        if fields.contains(.name) { kept.name = name }
        if fields.contains(.company) { kept.organization = organization }
        if fields.contains(.jobTitle) { kept.title = title }
        if fields.contains(.phones) { kept.phones = phones }
        if fields.contains(.emails) { kept.emails = emails }
        if fields.contains(.addresses) { kept.addresses = addresses }
        if fields.contains(.websites) { kept.urls = urls }
        if fields.contains(.birthday) { kept.birthday = birthday }
        if fields.contains(.groups) { kept.categories = categories }
        if fields.contains(.notes) { kept.notes = notes }
        if fields.contains(.photo) { kept.photoDataUrl = photoDataUrl }
        return kept
    }
}

/// The fingerprint of a contact as the form would show it, photo included by its version.
extension ContactResponse {
    public var formFingerprint: String {
        MVContactForm(contact: self).fingerprint + "-" + (photo?.version ?? (photo == nil ? "none" : "photo"))
    }
}

/// The labels the form's menus offer, and the vCard type each is stored as.
public enum MVContactLabels {
    public struct Option: Equatable, Sendable, Identifiable {
        public let title: String
        public let type: String
        public var id: String { type }
    }

    public static let phone = [
        Option(title: "mobile", type: "cell"), Option(title: "home", type: "home"), Option(title: "work", type: "work"),
        Option(title: "other", type: "other"),
    ]
    public static let email = [
        Option(title: "private", type: "home"), Option(title: "work", type: "work"),
        Option(title: "other", type: "other"),
    ]
    public static let address = [
        Option(title: "home", type: "home"), Option(title: "work", type: "work"), Option(title: "other", type: "other"),
    ]

    public static let defaultPhoneType = "cell"
    public static let defaultEmailType = "home"
    public static let defaultAddressType = "home"

    /// What a stored type reads as in the form: the same words as the person page.
    public static func phoneTitle(_ type: String?) -> String { MVPersonPage.phoneLabel(type) }
    public static func emailTitle(_ type: String?) -> String { MVPersonPage.mailLabel(type) }
    public static func addressTitle(_ type: String?) -> String {
        let trimmed = type?.trimmingCharacters(in: .whitespaces) ?? ""
        return trimmed.isEmpty ? "address" : trimmed.lowercased()
    }

    /// Which offered option a stored type is, if any: a type stored in another case or spelling
    /// ("CELL", "iPhone") still ticks the option it reads as.
    public static func selected(_ type: String?, in options: [Option], title: (String?) -> String) -> Option? {
        let shown = title(type)
        return options.first { $0.title == shown }
    }
}

/// What a contact picture may be when it is sent.
public enum MVContactPhotoRules {
    /// The server refuses a `photo_data_url` longer than this.
    public static let maxDataURLLength = 1_400_000
    /// The longest side, in pixels, of the square picture the phone sends.
    public static let maxSide = 512

    public static func dataURL(jpeg: Data) -> String {
        "data:image/jpeg;base64," + jpeg.base64EncodedString()
    }
}
