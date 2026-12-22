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
        case contactId = "contact_id", photoUrl = "photo_url"
    }
    public typealias CodingKeys = ContractKeys

    public let contactId: UUID
    public let photoUrl: String

    public init(contactId: UUID, photoUrl: String) {
        self.contactId = contactId
        self.photoUrl = photoUrl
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
    /// This backend's own `/contacts/:id/photo` — fetched with the app's own credential.
    case embedded(contactId: UUID)
    /// A third party's own address — already checked against the requesting account's
    /// image-allowlist by the photo-index request itself, so the loader fetches it directly, but
    /// deliberately never attaches this backend's credential to someone else's server.
    case remote(URL)
}

extension ContactPhotoIndexEntry {
    /// `nil` only for a malformed `photoUrl`, which the backend never sends.
    public var avatarSource: MVAvatarPhotoSource? {
        if photoUrl.hasPrefix("/") {
            return .embedded(contactId: contactId)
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

/// One free-text postal address: the server stores it as one line, not as street, city and so on.
public struct ContactAddressIO: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "ContactAddressIO"
    public enum ContractKeys: String, CodingKey, CaseIterable { case label, text }
    public typealias CodingKeys = ContractKeys

    public let label: String?
    public let text: String

    public init(label: String? = nil, text: String) {
        self.label = label
        self.text = text
    }
}

/// Where a contact's picture is. `kind` is `"embedded"` (this server's own
/// `/api/contacts/{id}/photo`) or `"url"` (a third party's address, which is never fetched with
/// this server's credential — see `MVAvatarPhotoSource`).
public struct ContactPhotoOut: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "ContactPhotoOut"
    public enum ContractKeys: String, CodingKey, CaseIterable { case kind, url }
    public typealias CodingKeys = ContractKeys

    public let kind: String
    public let url: String

    public init(kind: String, url: String) {
        self.kind = kind
        self.url = url
    }
}

/// One contact. The name is one string (`summary`) and an address one line; the vCard's other
/// properties are kept by the server on every save but never sent.
public struct ContactResponse: ContractModel, Codable, Sendable, Hashable, Identifiable {
    public static let schemaName = "ContactResponse"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case id, addressbookId = "addressbook_id", addressbookName = "addressbook_name",
            readOnly = "read_only", summary, emails, organization, title, phones, addresses,
            birthday, urls, notes, categories, photo
    }
    public typealias CodingKeys = ContractKeys

    public let id: UUID
    public let addressbookId: UUID
    public let addressbookName: String
    public let readOnly: Bool
    public let summary: String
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
        urls: [String] = [], notes: String? = nil, categories: [String] = [], photo: ContactPhotoOut? = nil
    ) {
        self.id = id
        self.addressbookId = addressbookId
        self.addressbookName = addressbookName
        self.readOnly = readOnly
        self.summary = summary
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

/// One page of `GET /api/contacts`, ordered by name. A page can hold fewer contacts than asked
/// for while `hasMore` is true; the next page is read from `nextCursor`.
public struct ContactListResponse: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "ContactListResponse"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case contacts, hasMore = "has_more", nextCursor = "next_cursor"
    }
    public typealias CodingKeys = ContractKeys

    public let contacts: [ContactResponse]
    public let hasMore: Bool
    public let nextCursor: String?

    public init(contacts: [ContactResponse], hasMore: Bool, nextCursor: String?) {
        self.contacts = contacts
        self.hasMore = hasMore
        self.nextCursor = nextCursor
    }
}

/// A group of the address book: a category some contacts carry, or a group card of the server
/// (a contact stored as a group, which cannot be changed here).
public struct ContactGroupOut: ContractModel, Codable, Sendable, Equatable, Identifiable {
    public static let schemaName = "ContactGroupOut"
    public enum ContractKeys: String, CodingKey, CaseIterable { case id, name, kind, count }
    public typealias CodingKeys = ContractKeys

    /// `category:<name>` or `group_card:<id>`: what `GET /api/contacts`' `group` takes back.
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

/// `POST /api/contacts`. A contact needs a name or a mail address the server can show; the
/// photo travels as a data URL of at most 1,400,000 characters.
public struct ContactCreateRequest: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "ContactCreateRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case addressbookId = "addressbook_id", summary, emails, organization, title, phones, addresses,
            birthday, urls, notes, categories, photoDataUrl = "photo_data_url"
    }
    public typealias CodingKeys = ContractKeys

    public let addressbookId: UUID
    public let summary: String?
    @MVDefaulted<MVDefaultEmptyArray<ContactEmailIO>> public var emails: [ContactEmailIO]
    public let organization: String?
    public let title: String?
    @MVDefaulted<MVDefaultEmptyArray<ContactPhoneIO>> public var phones: [ContactPhoneIO]
    @MVDefaulted<MVDefaultEmptyArray<ContactAddressIO>> public var addresses: [ContactAddressIO]
    public let birthday: String?
    @MVDefaulted<MVDefaultEmptyArray<String>> public var urls: [String]
    public let notes: String?
    @MVDefaulted<MVDefaultEmptyArray<String>> public var categories: [String]
    public let photoDataUrl: String?

    public init(
        addressbookId: UUID, summary: String, emails: [ContactEmailIO], organization: String? = nil,
        title: String? = nil, phones: [ContactPhoneIO] = [], addresses: [ContactAddressIO] = [],
        birthday: String? = nil, urls: [String] = [], notes: String? = nil, categories: [String] = [],
        photoDataUrl: String? = nil
    ) {
        self.addressbookId = addressbookId
        self.summary = summary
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
/// clearing it, `photoDataUrl` included. Unmodelled vCard properties survive every save.
public struct ContactUpdateRequest: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "ContactUpdateRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case summary, emails, organization, title, phones, addresses, birthday, urls, notes,
            categories, photoDataUrl = "photo_data_url"
    }
    public typealias CodingKeys = ContractKeys

    public let summary: String?
    public let emails: [ContactEmailIO]?
    public let organization: String?
    public let title: String?
    public let phones: [ContactPhoneIO]?
    public let addresses: [ContactAddressIO]?
    public let birthday: String?
    public let urls: [String]?
    public let notes: String?
    public let categories: [String]?
    public let photoDataUrl: String?

    public init(
        summary: String? = nil, emails: [ContactEmailIO]? = nil, organization: String? = nil,
        title: String? = nil, phones: [ContactPhoneIO]? = nil, addresses: [ContactAddressIO]? = nil,
        birthday: String? = nil, urls: [String]? = nil, notes: String? = nil, categories: [String]? = nil,
        photoDataUrl: String? = nil
    ) {
        self.summary = summary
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
