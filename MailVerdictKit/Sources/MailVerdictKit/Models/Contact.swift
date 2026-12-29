import Foundation

// Mirrors mail_verdict/api/schemas.py's contact and address book shapes: the address book and its
// forms, composer autocomplete and sender-avatar photos. Contacts live on the MailVerdict server
// only; nothing here reads or writes the phone's own Contacts.

public struct ContactSearchHitOut: ContractModel, Codable, Sendable, Equatable, Identifiable {
    public static let schemaName = "ContactSearchHitOut"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case contactId = "contact_id", name, email, source, lastExchangedAt = "last_exchanged_at"
    }
    public typealias CodingKeys = ContractKeys

    public var id: String { "\(contactId?.uuidString ?? "recent")-\(email)" }
    /// `nil` for a `recent` hit: someone mailed with who is not in the address book.
    public let contactId: UUID?
    public let name: String
    public let email: String
    public let source: String
    /// Only a `recent` hit carries it.
    public let lastExchangedAt: Date?

    public init(contactId: UUID?, name: String, email: String, source: String, lastExchangedAt: Date? = nil) {
        self.contactId = contactId
        self.name = name
        self.email = email
        self.source = source
        self.lastExchangedAt = lastExchangedAt
    }

    /// The line under a suggestion that is not an address-book contact, as the web shows it;
    /// `nil` for a contact.
    public func recentCaption(now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard source == "recent" else { return nil }
        guard let lastExchangedAt else { return "Not in contacts" }
        return "Not in contacts · last mail \(MVDateFormat.relativeDate(lastExchangedAt, now: now, calendar: calendar))"
    }
}

public struct ContactPhotoIndexEntry: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "ContactPhotoIndexEntry"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case contactId = "contact_id", photoUrl = "photo_url", version
    }
    public typealias CodingKeys = ContractKeys

    public let contactId: UUID
    public let photoUrl: String
    /// Changes whenever an embedded picture changes; `nil` for a third party's address.
    public let version: String?

    public init(contactId: UUID, photoUrl: String, version: String? = nil) {
        self.contactId = contactId
        self.photoUrl = photoUrl
        self.version = version
    }
}

public struct ContactPhotoIndexResponse: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "ContactPhotoIndexResponse"
    public enum ContractKeys: String, CodingKey, CaseIterable { case byEmail = "by_email", partial }
    public typealias CodingKeys = ContractKeys

    /// Keyed by lower-cased email address.
    public let byEmail: [String: ContactPhotoIndexEntry]
    @MVDefaulted<MVDefaultFalse> public var partial: Bool

    public init(byEmail: [String: ContactPhotoIndexEntry], partial: Bool = false) {
        self.byEmail = byEmail
        self.partial = partial
    }
}

/// Where `AvatarView` loads a photo from — `ContactPhotoIndexEntry.photoUrl` is never ambiguous
/// (the backend only ever sends one of these two shapes), so a caller derives this once per entry
/// rather than re-parsing the string at every row.
public enum MVAvatarPhotoSource: Hashable, Sendable {
    /// This backend's own `/contacts/:id/photo` — fetched with the app's own credential. A new
    /// `version` is a new picture: it is a different source, so no cache serves the old one.
    case embedded(contactId: UUID, version: String? = nil)
    /// A third party's own address — already checked against the requesting account's
    /// image-allowlist by the photo-index request itself, so the loader fetches it directly, but
    /// deliberately never attaches this backend's credential to someone else's server.
    case remote(URL)
}

extension ContactPhotoIndexEntry {
    /// `nil` only for a malformed `photoUrl`, which the backend never sends.
    public var avatarSource: MVAvatarPhotoSource? {
        if photoUrl.hasPrefix("/") {
            return .embedded(contactId: contactId, version: version)
        }
        guard let url = URL(string: photoUrl), url.scheme != nil else { return nil }
        return .remote(url)
    }
}

// MARK: - The address book

public struct ContactEmailIO: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "ContactEmailIO"
    public enum ContractKeys: String, CodingKey, CaseIterable { case email, type }
    public typealias CodingKeys = ContractKeys

    public let email: String
    public let type: String?

    public init(email: String, type: String? = nil) {
        self.email = email
        self.type = type
    }
}

public struct ContactPhoneIO: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "ContactPhoneIO"
    public enum ContractKeys: String, CodingKey, CaseIterable { case number, type }
    public typealias CodingKeys = ContractKeys

    public let number: String
    public let type: String?

    public init(number: String, type: String? = nil) {
        self.number = number
        self.type = type
    }
}

/// A contact's name in its parts, as the card's N holds it; each part is "" when empty. A card
/// stored the old way reads as the whole name in `family` and nothing else.
public struct ContactNameIO: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "ContactNameIO"
    public enum ContractKeys: String, CodingKey, CaseIterable { case given, family, additional, prefix, suffix }
    public typealias CodingKeys = ContractKeys

    @MVDefaulted<MVDefaultEmptyString> public var given: String
    @MVDefaulted<MVDefaultEmptyString> public var family: String
    @MVDefaulted<MVDefaultEmptyString> public var additional: String
    @MVDefaulted<MVDefaultEmptyString> public var prefix: String
    @MVDefaulted<MVDefaultEmptyString> public var suffix: String

    public init(
        given: String = "", family: String = "", additional: String = "", prefix: String = "", suffix: String = ""
    ) {
        self.given = given
        self.family = family
        self.additional = additional
        self.prefix = prefix
        self.suffix = suffix
    }
}

/// One postal address as read: its parts (each "" when empty) and `text`, the non-empty parts
/// joined with ", " (street, city, region, postal code, country).
public struct ContactAddressIO: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "ContactAddressIO"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case label, text, street, postalCode = "postal_code", city, region, country
    }
    public typealias CodingKeys = ContractKeys

    public let label: String?
    public let text: String
    @MVDefaulted<MVDefaultEmptyString> public var street: String
    @MVDefaulted<MVDefaultEmptyString> public var postalCode: String
    @MVDefaulted<MVDefaultEmptyString> public var city: String
    @MVDefaulted<MVDefaultEmptyString> public var region: String
    @MVDefaulted<MVDefaultEmptyString> public var country: String

    public init(
        label: String? = nil, text: String, street: String = "", postalCode: String = "", city: String = "",
        region: String = "", country: String = ""
    ) {
        self.label = label
        self.text = text
        self.street = street
        self.postalCode = postalCode
        self.city = city
        self.region = region
        self.country = country
    }

    /// Whether any part is filled: an address the server holds only as text has none.
    public var hasParts: Bool {
        [street, postalCode, city, region, country].contains { !$0.isEmpty }
    }
}

/// One postal address as written. Sent with its parts, it is stored structured and `text` is
/// ignored; the phone always sends the parts.
public struct ContactAddressIn: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "ContactAddressIn"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case label, text, street, postalCode = "postal_code", city, region, country
    }
    public typealias CodingKeys = ContractKeys

    public let label: String?
    @MVDefaulted<MVDefaultEmptyString> public var text: String
    public let street: String?
    public let postalCode: String?
    public let city: String?
    public let region: String?
    public let country: String?

    public init(
        label: String?, street: String, postalCode: String, city: String, region: String, country: String
    ) {
        self.label = label
        self.text = ""
        self.street = street
        self.postalCode = postalCode
        self.city = city
        self.region = region
        self.country = country
    }
}

/// Where a contact's picture is. `kind` is `"embedded"` (this server's own
/// `/api/contacts/{id}/photo`) or `"url"` (a third party's address, which is never fetched with
/// this server's credential — see `MVAvatarPhotoSource`).
public struct ContactPhotoOut: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "ContactPhotoOut"
    public enum ContractKeys: String, CodingKey, CaseIterable { case kind, url, version }
    public typealias CodingKeys = ContractKeys

    public let kind: String
    public let url: String
    /// Changes whenever an embedded picture changes.
    public let version: String?

    public init(kind: String, url: String, version: String? = nil) {
        self.kind = kind
        self.url = url
        self.version = version
    }
}

/// One contact. `summary` is the name shown (FN), `name` its parts (`nil` when the card has no
/// N); the vCard's other properties are kept by the server on every save but never sent.
public struct ContactResponse: ContractModel, Codable, Sendable, Hashable, Identifiable {
    public static let schemaName = "ContactResponse"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case id, addressbookId = "addressbook_id", addressbookName = "addressbook_name",
            readOnly = "read_only", summary, name, emails, organization, title, phones, addresses,
            birthday, urls, notes, categories, photo
    }
    public typealias CodingKeys = ContractKeys

    public let id: UUID
    public let addressbookId: UUID
    public let addressbookName: String
    public let readOnly: Bool
    public let summary: String
    public let name: ContactNameIO?
    public let emails: [ContactEmailIO]
    public let organization: String?
    public let title: String?
    public let phones: [ContactPhoneIO]
    public let addresses: [ContactAddressIO]
    /// `YYYY-MM-DD`, or `--MM-DD` when the year is not known.
    public let birthday: String?
    public let urls: [String]
    public let notes: String?
    public let categories: [String]
    public let photo: ContactPhotoOut?

    public init(
        id: UUID, addressbookId: UUID, addressbookName: String, readOnly: Bool, summary: String,
        emails: [ContactEmailIO] = [], organization: String? = nil, title: String? = nil,
        phones: [ContactPhoneIO] = [], addresses: [ContactAddressIO] = [], birthday: String? = nil,
        urls: [String] = [], notes: String? = nil, categories: [String] = [], photo: ContactPhotoOut? = nil,
        name: ContactNameIO? = nil
    ) {
        self.id = id
        self.addressbookId = addressbookId
        self.addressbookName = addressbookName
        self.readOnly = readOnly
        self.summary = summary
        self.name = name
        self.emails = emails
        self.organization = organization
        self.title = title
        self.phones = phones
        self.addresses = addresses
        self.birthday = birthday
        self.urls = urls
        self.notes = notes
        self.categories = categories
        self.photo = photo
    }
}

/// One page of `POST /api/contacts/list`, ordered by name. A page can hold fewer contacts than asked
/// for while `hasMore` is true; the next page is read from `nextCursor`, a key that a contact added
/// or removed meanwhile does not shift. Only the first page carries `total` (contacts under the
/// same filters; `nil` under a category) and `syncToken`, minted before the read, for
/// `GET /api/contacts/changes`.
public struct ContactListResponse: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "ContactListResponse"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case contacts, hasMore = "has_more", nextCursor = "next_cursor", total, syncToken = "sync_token"
    }
    public typealias CodingKeys = ContractKeys

    public let contacts: [ContactResponse]
    public let hasMore: Bool
    public let nextCursor: String?
    public let total: Int?
    public let syncToken: String?

    public init(
        contacts: [ContactResponse], hasMore: Bool, nextCursor: String?, total: Int? = nil, syncToken: String? = nil
    ) {
        self.contacts = contacts
        self.hasMore = hasMore
        self.nextCursor = nextCursor
        self.total = total
        self.syncToken = syncToken
    }
}

/// `GET /api/contacts/changes?since=`: every contact added, edited or moved since the token, the
/// ids removed (or turned into group cards), and the token for the next ask. Entries can repeat
/// across answers, so they are applied by id. A 410 means the book must be read whole again.
public struct ContactChangesResponse: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "ContactChangesResponse"
    public enum ContractKeys: String, CodingKey, CaseIterable { case changed, removed, syncToken = "sync_token" }
    public typealias CodingKeys = ContractKeys

    public let changed: [ContactResponse]
    public let removed: [UUID]
    public let syncToken: String

    public init(changed: [ContactResponse], removed: [UUID], syncToken: String) {
        self.changed = changed
        self.removed = removed
        self.syncToken = syncToken
    }
}

/// A contact the person last exchanged mail with, newest first.
public struct RecentContactOut: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "RecentContactOut"
    public typealias ContractKeys = Keys
    public enum Keys: String, CodingKey, CaseIterable {
        case id, addressbookId = "addressbook_id", addressbookName = "addressbook_name",
            readOnly = "read_only", summary, name, emails, organization, title, phones, addresses,
            birthday, urls, notes, categories, photo, lastExchangedAt = "last_exchanged_at"
    }

    public let contact: ContactResponse
    public let lastExchangedAt: Date

    public init(contact: ContactResponse, lastExchangedAt: Date) {
        self.contact = contact
        self.lastExchangedAt = lastExchangedAt
    }

    public init(from decoder: Decoder) throws {
        contact = try ContactResponse(from: decoder)
        lastExchangedAt = try decoder.container(keyedBy: Keys.self).decode(Date.self, forKey: .lastExchangedAt)
    }

    public func encode(to encoder: Encoder) throws {
        try contact.encode(to: encoder)
        var container = encoder.container(keyedBy: Keys.self)
        try container.encode(lastExchangedAt, forKey: .lastExchangedAt)
    }
}

public struct RecentContactsResponse: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "RecentContactsResponse"
    public enum ContractKeys: String, CodingKey, CaseIterable { case contacts }
    public typealias CodingKeys = ContractKeys

    public let contacts: [RecentContactOut]

    public init(contacts: [RecentContactOut]) {
        self.contacts = contacts
    }
}

/// A group of the address book: a category some contacts carry, or a group card of the server
/// (a contact stored as a group, which cannot be changed here).
public struct ContactGroupOut: ContractModel, Codable, Sendable, Equatable, Identifiable {
    public static let schemaName = "ContactGroupOut"
    public enum ContractKeys: String, CodingKey, CaseIterable { case id, name, kind, count }
    public typealias CodingKeys = ContractKeys

    /// `category:<name>` or `group_card:<id>`: what `POST /api/contacts/list`'s `group` takes back.
    public let id: String
    public let name: String
    /// `"category"` or `"group_card"`.
    public let kind: String
    public let count: Int

    public var isGroupCard: Bool { kind == "group_card" }

    public init(id: String, name: String, kind: String, count: Int) {
        self.id = id
        self.name = name
        self.kind = kind
        self.count = count
    }
}

public struct ContactGroupsResponse: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "ContactGroupsResponse"
    public enum ContractKeys: String, CodingKey, CaseIterable { case groups, partial }
    public typealias CodingKeys = ContractKeys

    public let groups: [ContactGroupOut]
    /// The server's scan ran out of time: a book with more groups than shown may still have them.
    @MVDefaulted<MVDefaultFalse> public var partial: Bool

    public init(groups: [ContactGroupOut], partial: Bool = false) {
        self.groups = groups
        self.partial = partial
    }
}

/// `POST /api/contacts`. A contact needs a name, a company, a mail address or a phone number;
/// without `summary` the server shows the name's parts joined, else the company, else the first
/// address, else the first phone number. The photo travels as a data URL of at most 1,400,000
/// characters.
public struct ContactCreateRequest: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "ContactCreateRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case addressbookId = "addressbook_id", summary, name, emails, organization, title, phones, addresses,
            birthday, urls, notes, categories, photoDataUrl = "photo_data_url"
    }
    public typealias CodingKeys = ContractKeys

    public let addressbookId: UUID
    public let summary: String?
    public let name: ContactNameIO?
    @MVDefaulted<MVDefaultEmptyArray<ContactEmailIO>> public var emails: [ContactEmailIO]
    public let organization: String?
    public let title: String?
    @MVDefaulted<MVDefaultEmptyArray<ContactPhoneIO>> public var phones: [ContactPhoneIO]
    @MVDefaulted<MVDefaultEmptyArray<ContactAddressIn>> public var addresses: [ContactAddressIn]
    public let birthday: String?
    @MVDefaulted<MVDefaultEmptyArray<String>> public var urls: [String]
    public let notes: String?
    @MVDefaulted<MVDefaultEmptyArray<String>> public var categories: [String]
    public let photoDataUrl: String?

    public init(
        addressbookId: UUID, summary: String? = nil, name: ContactNameIO? = nil, emails: [ContactEmailIO] = [],
        organization: String? = nil, title: String? = nil, phones: [ContactPhoneIO] = [],
        addresses: [ContactAddressIn] = [], birthday: String? = nil, urls: [String] = [], notes: String? = nil,
        categories: [String] = [], photoDataUrl: String? = nil
    ) {
        self.addressbookId = addressbookId
        self.summary = summary
        self.name = name
        self.emails = emails
        self.organization = organization
        self.title = title
        self.phones = phones
        self.addresses = addresses
        self.birthday = birthday
        self.urls = urls
        self.notes = notes
        self.categories = categories
        self.photoDataUrl = photoDataUrl
    }
}

/// `PATCH /api/contacts/{id}`. A field given replaces that property whole (the whole list of
/// mail addresses, not one); a `nil` field is left alone and the server reads `""` or `[]` as
/// clearing it, `photoDataUrl` included. `name` without `summary` sets the shown name from the
/// parts. An entry sent back as the server read it keeps its stored line byte for byte, and
/// unmodelled vCard properties survive every save.
public struct ContactUpdateRequest: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "ContactUpdateRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case summary, name, emails, organization, title, phones, addresses, birthday, urls, notes,
            categories, photoDataUrl = "photo_data_url"
    }
    public typealias CodingKeys = ContractKeys

    public var summary: String?
    public var name: ContactNameIO?
    public var emails: [ContactEmailIO]?
    public var organization: String?
    public var title: String?
    public var phones: [ContactPhoneIO]?
    public var addresses: [ContactAddressIn]?
    public var birthday: String?
    public var urls: [String]?
    public var notes: String?
    public var categories: [String]?
    public var photoDataUrl: String?

    public init(
        summary: String? = nil, name: ContactNameIO? = nil, emails: [ContactEmailIO]? = nil,
        organization: String? = nil, title: String? = nil, phones: [ContactPhoneIO]? = nil,
        addresses: [ContactAddressIn]? = nil, birthday: String? = nil, urls: [String]? = nil, notes: String? = nil,
        categories: [String]? = nil, photoDataUrl: String? = nil
    ) {
        self.summary = summary
        self.name = name
        self.emails = emails
        self.organization = organization
        self.title = title
        self.phones = phones
        self.addresses = addresses
        self.birthday = birthday
        self.urls = urls
        self.notes = notes
        self.categories = categories
        self.photoDataUrl = photoDataUrl
    }

    /// Nothing to send: every field is left alone.
    public var isEmpty: Bool { self == ContactUpdateRequest() }
}

public struct AddressbookSummaryResponse: ContractModel, Codable, Sendable, Equatable, Identifiable {
    public static let schemaName = "AddressbookSummaryResponse"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case id, davAccountId = "dav_account_id", davAccountName = "dav_account_name",
            displayName = "display_name", readOnly = "read_only", totalCount = "total_count"
    }
    public typealias CodingKeys = ContractKeys

    public let id: UUID
    public let davAccountId: UUID
    public let davAccountName: String
    public let displayName: String
    public let readOnly: Bool
    public let totalCount: Int

    public init(
        id: UUID, davAccountId: UUID, davAccountName: String, displayName: String, readOnly: Bool,
        totalCount: Int
    ) {
        self.id = id
        self.davAccountId = davAccountId
        self.davAccountName = davAccountName
        self.displayName = displayName
        self.readOnly = readOnly
        self.totalCount = totalCount
    }
}

public struct AddressbookCreateRequest: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "AddressbookCreateRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case davAccountId = "dav_account_id", displayName = "display_name"
    }
    public typealias CodingKeys = ContractKeys

    public let davAccountId: UUID
    public let displayName: String

    public init(davAccountId: UUID, displayName: String) {
        self.davAccountId = davAccountId
        self.displayName = displayName
    }
}
