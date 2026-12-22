import Foundation

/// What a person's page shows, for a contact or for a mail address that is not one. Pure: built
/// from the contact (or the address), the address books and the clock.
///
/// Every hand-off is a URL to one of the phone's own apps (`tel:`, `sms:`, Apple Maps) or the app's
/// own composer: the page never reads or writes the phone's Contacts.
public struct MVPersonPage: Equatable, Sendable {

    public enum ActionKind: String, Sendable, CaseIterable {
        case mail, call, message, directions

        public var title: String {
            switch self {
            case .mail: "Mail"
            case .call: "Call"
            case .message: "Message"
            case .directions: "Directions"
            }
        }

        public var symbol: String {
            switch self {
            case .mail: "envelope"
            case .call: "phone"
            case .message: "message"
            case .directions: "location"
            }
        }
    }

    /// One of the four buttons under the name. Greyed when the contact has no data for it; with
    /// several numbers or addresses the button uses the first and a long press lists them all.
    public struct Action: Equatable, Sendable, Identifiable {
        public let kind: ActionKind
        public let targets: [Target]
        public var id: ActionKind { kind }
        public var isEnabled: Bool { !targets.isEmpty }
        public var primary: Target? { targets.first }
    }

    /// Where a tap goes: a mail address for the composer, or a URL for another app.
    public struct Target: Equatable, Sendable, Identifiable {
        public let label: String
        public let value: String
        /// `nil` for a mail address, which opens the app's own composer.
        public let url: URL?
        public var id: String { "\(label)|\(value)" }
    }

    /// One line in a card: its small label above, its value, and what tapping it does.
    public struct Line: Equatable, Sendable, Identifiable {
        public let label: String
        public let value: String
        public let tap: URL?
        /// A phone line's message bubble, or an address line's directions arrow.
        public let trailing: URL?
        /// Set on mail lines: a tap opens the composer to this address.
        public let composeTo: String?
        public var id: String { "\(label)|\(value)" }
    }

    public struct Birthday: Equatable, Sendable {
        public let dateText: String
        public let pill: String
        public let nearness: MVContactBirthday.Nearness
    }

    public let name: String
    /// "Product designer · Studio Kaltwasser", or the address of someone who is not a contact.
    public let subtitle: String?
    public let avatarIdentity: String
    public let photo: MVAvatarPhotoSource?
    /// The page is for a mail address no contact carries.
    public let isNotAContact: Bool
    /// The name of the read-only address book this contact sits in; `nil` when it can be changed.
    public let readOnlyBook: String?
    public let actions: [Action]
    public let phones: [Line]
    public let emails: [Line]
    public let addresses: [Line]
    public let birthday: Birthday?
    public let websites: [Line]
    public let notes: String?
    public let groups: [String]
    /// "In address book “Personal” on Home server", the page's last line.
    public let bookLine: String?
    /// "Lena": how the mail and event sections address the person.
    public let shortName: String
    /// The addresses whose mail the "Mail with" section lists.
    public let mailAddresses: [String]
    public let canEdit: Bool

    public static func contact(
        _ contact: ContactResponse, addressbooks: [AddressbookSummaryResponse], now: Date, calendar: Calendar
    ) -> MVPersonPage {
        let phones = contact.phones.filter { !$0.number.trimmingCharacters(in: .whitespaces).isEmpty }
        let emails = contact.emails.filter { !$0.email.trimmingCharacters(in: .whitespaces).isEmpty }
        let addresses = contact.addresses.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let book = addressbooks.first { $0.id == contact.addressbookId }
        let bookName = book?.displayName ?? contact.addressbookName
        let birthday = MVContactBirthday(contact.birthday)
        return MVPersonPage(
            name: MVContactNames.shownName(contact), subtitle: MVContactNames.titleAndCompany(contact),
            avatarIdentity: MVContactNames.avatarIdentity(contact),
            photo: contact.photo?.avatarSource(contactId: contact.id),
            isNotAContact: false, readOnlyBook: contact.readOnly ? bookName : nil,
            actions: [
                Action(kind: .mail, targets: emails.map { mailTarget($0) }),
                Action(kind: .call, targets: phones.compactMap { phoneTarget($0, scheme: "tel") }),
                Action(
                    kind: .message, targets: phones.filter(takesMessages).compactMap { phoneTarget($0, scheme: "sms") }),
                Action(kind: .directions, targets: addresses.compactMap(directionsTarget)),
            ],
            phones: phones.map { phone in
                Line(
                    label: phoneLabel(phone.type), value: phone.number, tap: telURL(phone.number, scheme: "tel"),
                    trailing: takesMessages(phone) ? telURL(phone.number, scheme: "sms") : nil, composeTo: nil)
            },
            emails: emails.map {
                Line(label: mailLabel($0.type), value: $0.email, tap: nil, trailing: nil, composeTo: $0.email)
            },
            addresses: addresses.map { address in
                let url = mapsURL(address.text)
                return Line(
                    label: address.label.map(lowercasedLabel) ?? "address", value: addressLines(address),
                    tap: url, trailing: url, composeTo: nil)
            },
            birthday: birthday.map {
                Birthday(
                    dateText: $0.dateText(calendar: calendar), pill: $0.pagePill(now: now, calendar: calendar),
                    nearness: $0.nearness(now: now, calendar: calendar))
            },
            websites: contact.urls.compactMap { raw in
                webURL(raw).map {
                    Line(label: "website", value: displayedWebsite(raw), tap: $0, trailing: nil, composeTo: nil)
                }
            },
            notes: contact.notes.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 },
            groups: contact.categories,
            bookLine: book.map { "In address book “\($0.displayName)” on \($0.davAccountName)" }
                ?? "In address book “\(contact.addressbookName)”",
            shortName: MVContactNames.shortName(contact), mailAddresses: emails.map(\.email),
            canEdit: !contact.readOnly)
    }

    /// The page of a mail address no contact carries: the name the mail gave, the address, and mail.
    public static func address(email: String, name: String?) -> MVPersonPage {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let shown = trimmed.isEmpty ? email : trimmed
        return MVPersonPage(
            name: shown, subtitle: trimmed.isEmpty ? nil : email, avatarIdentity: email.lowercased(), photo: nil,
            isNotAContact: true, readOnlyBook: nil,
            actions: [
                Action(kind: .mail, targets: [mailTarget(ContactEmailIO(email: email))]),
                Action(kind: .call, targets: []), Action(kind: .message, targets: []),
                Action(kind: .directions, targets: []),
            ],
            phones: [], emails: [], addresses: [], birthday: nil, websites: [], notes: nil, groups: [], bookLine: nil,
            shortName: MVContactNames.withoutTitle(shown), mailAddresses: [email],
            canEdit: false)
    }

    // MARK: - Hand-offs

    /// A fax or a pager number is never offered for a text message.
    static func takesMessages(_ phone: ContactPhoneIO) -> Bool {
        let types = (phone.type ?? "").lowercased().split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        return !types.contains { $0 == "fax" || $0 == "pager" }
    }

    private static func mailTarget(_ email: ContactEmailIO) -> Target {
        Target(label: mailLabel(email.type), value: email.email, url: nil)
    }

    private static func phoneTarget(_ phone: ContactPhoneIO, scheme: String) -> Target? {
        telURL(phone.number, scheme: scheme).map { Target(label: phoneLabel(phone.type), value: phone.number, url: $0) }
    }

    private static func directionsTarget(_ address: ContactAddressIO) -> Target? {
        mapsURL(address.text).map {
            Target(label: address.label.map(lowercasedLabel) ?? "address", value: addressLines(address), url: $0)
        }
    }

    /// `tel:+491715550142`: the digits and a leading plus, nothing a dialer could read as a pause
    /// or a code. `nil` for a value without a digit.
    static func telURL(_ number: String, scheme: String) -> URL? {
        let trimmed = number.trimmingCharacters(in: .whitespaces)
        let digits = MVContactSearchIndex.digits(trimmed)
        guard !digits.isEmpty else { return nil }
        return URL(string: "\(scheme):\(trimmed.hasPrefix("+") ? "+" : "")\(digits)")
    }

    /// Apple Maps searching for the address as written.
    static func mapsURL(_ text: String) -> URL? {
        var components = URLComponents(string: "https://maps.apple.com/")
        components?.queryItems = [URLQueryItem(name: "q", value: text)]
        return components?.url
    }

    /// A website as stored, opened only over http or https; one without a scheme gets https.
    static func webURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: candidate), let scheme = url.scheme?.lowercased(),
            scheme == "https" || scheme == "http", url.host?.isEmpty == false
        else { return nil }
        return url
    }

    static func displayedWebsite(_ raw: String) -> String {
        var shown = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://", "http://"] where shown.lowercased().hasPrefix(prefix) {
            shown = String(shown.dropFirst(prefix.count))
        }
        return shown.hasSuffix("/") ? String(shown.dropLast()) : shown
    }

    /// An address as written on an envelope: street, postal code and city, region, country, one per
    /// line. An address the server holds only as text is split where its ", " joins are.
    static func addressLines(_ address: ContactAddressIO) -> String {
        guard address.hasParts else {
            return address.text.components(separatedBy: ", ").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }.joined(separator: "\n")
        }
        let place = [address.postalCode, address.city].filter { !$0.isEmpty }.joined(separator: " ")
        return [address.street, place, address.region, address.country]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    /// The label above a number, in the words the form offers: mobile, home, work, other.
    static func phoneLabel(_ type: String?) -> String {
        switch type?.lowercased() {
        case "cell", "mobile", "iphone": "mobile"
        case let other?: lowercasedLabel(other)
        case nil: "phone"
        }
    }

    /// The label above a mail address: private, work, other.
    static func mailLabel(_ type: String?) -> String {
        switch type?.lowercased() {
        case "home", "private", "internet": "private"
        case let other?: lowercasedLabel(other)
        case nil: "mail"
        }
    }

    private static func lowercasedLabel(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "other" : trimmed.lowercased()
    }

    // MARK: - Sharing

    /// The contact as plain text, for "Share as text".
    public var shareText: String {
        var lines = [name]
        if let subtitle, !isNotAContact { lines.append(subtitle) }
        lines += phones.map { "\($0.label): \($0.value)" }
        lines += emails.map { "\($0.label): \($0.value)" }
        lines += addresses.map { "\($0.label): \($0.value.replacingOccurrences(of: "\n", with: ", "))" }
        lines += websites.map(\.value)
        return lines.joined(separator: "\n")
    }
}

/// Splits text into runs of plain text and web links, for a contact's notes: links in them are
/// tappable, everything else is shown as written.
public enum MVLinkRuns {
    public struct Run: Equatable, Sendable {
        public let text: String
        public let url: URL?
    }

    public static func runs(_ text: String) -> [Run] {
        guard
            let pattern = try? NSRegularExpression(pattern: #"(https?://|www\.)[^\s<>"]+"#, options: [.caseInsensitive])
        else { return [Run(text: text, url: nil)] }
        let ns = text as NSString
        var runs: [Run] = []
        var cursor = 0
        for found in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            var range = found.range
            // A sentence's closing punctuation is not part of the link.
            while range.length > 0,
                ".,;:!?)".contains(ns.substring(with: NSRange(location: range.upperBound - 1, length: 1)))
            {
                range.length -= 1
            }
            if range.location > cursor {
                runs.append(
                    Run(text: ns.substring(with: NSRange(location: cursor, length: range.location - cursor)), url: nil))
            }
            let linkText = ns.substring(with: range)
            runs.append(Run(text: linkText, url: MVPersonPage.webURL(linkText)))
            cursor = range.upperBound
        }
        if cursor < ns.length { runs.append(Run(text: ns.substring(from: cursor), url: nil)) }
        return runs
    }
}
