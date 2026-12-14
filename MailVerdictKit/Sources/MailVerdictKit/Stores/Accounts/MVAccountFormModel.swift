import Foundation

/// Everything the add/edit account sheet needs from its text fields before a request can be
/// built — plain strings, because that is what a `TextField` binds to; parsing and validation
/// happen once, in `buildCreateBody`/`buildUpdateBody`, not per keystroke.
public struct MVAccountFormInput: Equatable, Sendable {
    public var name: String = ""
    /// The provider chosen when adding an account (`MVAccountPresets`); nil is "Other server". With
    /// a provider the person types an address and an app password and the server fields follow.
    public var presetId: String?
    public var email: String = ""
    public var appPassword: String = ""
    public var imapHost: String = ""
    public var imapPort: String = "993"
    public var imapUser: String = ""
    /// The login the account had when the edit opened; `buildUpdateRequest` sends `imapUser`
    /// only when it differs.
    public var originalImapUser: String = ""
    public var imapPassword: String = ""
    public var smtpHost: String = ""
    public var smtpPort: String = ""
    public var smtpUser: String = ""
    public var smtpPassword: String = ""
    public var spamEnabled: Bool = false
    public var ordersEnabled: Bool = false
    /// Empty means "Off" (no retention sweep) — the placeholder text both the web form and this
    /// one use for that state.
    public var trashRetentionDays: String = ""
    public var junkRetentionDays: String = ""
    /// Only ever read on an edit — a glacier can't be configured while creating the account, the
    /// same gate the web form uses, since it needs the account to exist before it can be assigned
    /// a synthetic folder id.
    public var glacierEnabled: Bool = false
    /// Empty means "Off" (manual glaciering only, no automatic sweep) — same shape as the two
    /// retention fields above.
    public var glacierAutoDays: String = ""

    public init() {}

    public var preset: MVAccountPreset? { MVAccountPresets.preset(id: presetId) }

    /// Pre-fills an edit — `imapHost`/`imapPort` are shown but never sent back, since PostIMAP's
    /// own contract makes them insert-only on an existing account.
    public init(account: AccountResponse) {
        name = account.name
        imapHost = account.imapHost
        imapPort = String(account.imapPort)
        imapUser = account.imapUser
        originalImapUser = account.imapUser
        smtpHost = account.smtpHost ?? ""
        smtpPort = account.smtpPort.map(String.init) ?? ""
        smtpUser = account.smtpUser ?? ""
        spamEnabled = account.spamEnabled
        ordersEnabled = account.ordersEnabled
        trashRetentionDays = account.trashRetentionDays.map(String.init) ?? ""
        junkRetentionDays = account.junkRetentionDays.map(String.init) ?? ""
        glacierEnabled = account.glacierEnabled
        glacierAutoDays = account.glacierAutoDays.map(String.init) ?? ""
    }
}

public enum MVAccountFormError: Error, Equatable {
    case missingName
    case missingImapHost
    case missingImapUser
    case missingEmail
    case invalidEmail
    case missingAppPassword
    case invalidImapPort
    case invalidSmtpPort
    case invalidTrashRetention
    case invalidJunkRetention
    case invalidGlacierAutoDays
}

public enum MVAccountFormModel {

    public static func buildCreateRequest(_ input: MVAccountFormInput) throws -> AccountCreateRequest {
        let name = try trimmedOrThrow(input.name, .missingName)
        if let preset = input.preset { return try buildPresetRequest(input, name: name, preset: preset) }
        let imapHost = try trimmedOrThrow(input.imapHost, .missingImapHost)
        let imapUser = try trimmedOrThrow(input.imapUser, .missingImapUser)
        guard let imapPort = Int(input.imapPort.trimmingCharacters(in: .whitespaces)), imapPort > 0 else {
            throw MVAccountFormError.invalidImapPort
        }
        let smtpPort = try optionalPort(input.smtpPort)
        let trashRetentionDays = try optionalRetention(input.trashRetentionDays, error: .invalidTrashRetention)
        let junkRetentionDays = try optionalRetention(input.junkRetentionDays, error: .invalidJunkRetention)
        return AccountCreateRequest(
            name: name, imapHost: imapHost, imapPort: imapPort, imapUser: imapUser,
            imapPassword: emptyToNil(input.imapPassword), smtpHost: emptyToNil(input.smtpHost),
            smtpPort: smtpPort, smtpUser: emptyToNil(input.smtpUser),
            smtpPassword: emptyToNil(input.smtpPassword), spamEnabled: input.spamEnabled,
            ordersEnabled: input.ordersEnabled, trashRetentionDays: trashRetentionDays,
            junkRetentionDays: junkRetentionDays
        )
    }

    /// The provider's servers with the address as the SMTP login and the app password for both
    /// sign-ins, as the web form's `presetConnection` builds it.
    private static func buildPresetRequest(
        _ input: MVAccountFormInput, name: String, preset: MVAccountPreset
    ) throws -> AccountCreateRequest {
        let address = try trimmedOrThrow(input.email, .missingEmail)
        guard looksLikeAddress(address) else { throw MVAccountFormError.invalidEmail }
        guard !input.appPassword.isEmpty else { throw MVAccountFormError.missingAppPassword }
        let trashRetentionDays = try optionalRetention(input.trashRetentionDays, error: .invalidTrashRetention)
        let junkRetentionDays = try optionalRetention(input.junkRetentionDays, error: .invalidJunkRetention)
        let connection = preset.connection(address: address, appPassword: input.appPassword)
        return AccountCreateRequest(
            name: name, imapHost: connection.imapHost, imapPort: connection.imapPort,
            imapUser: connection.imapUser, imapPassword: connection.password, smtpHost: connection.smtpHost,
            smtpPort: connection.smtpPort, smtpUser: connection.smtpUser, smtpPassword: connection.password,
            spamEnabled: input.spamEnabled, ordersEnabled: input.ordersEnabled,
            trashRetentionDays: trashRetentionDays, junkRetentionDays: junkRetentionDays)
    }

    /// Something on both sides of an `@` and no space: enough to catch a typo, not a validator.
    private static func looksLikeAddress(_ value: String) -> Bool {
        guard let at = value.firstIndex(of: "@"), at != value.startIndex else { return false }
        return value.index(after: at) != value.endIndex && !value.contains(" ")
    }

    /// `imapHost`/`imapPort` are never part of this request at all — they are insert-only
    /// regardless of what the disabled fields show. `imapUser` is sent only when it differs from
    /// the login the edit opened with. Retention is always sent
    /// explicitly, never omitted — `.some(nil)` when the field is blank is what actually clears
    /// it back to "Off" (`AccountUpdateRequest.trashRetentionDays`'s own doc comment).
    public static func buildUpdateRequest(_ input: MVAccountFormInput) throws -> AccountUpdateRequest {
        let name = try trimmedOrThrow(input.name, .missingName)
        let typedImapUser = input.imapUser.trimmingCharacters(in: .whitespacesAndNewlines)
        let imapUser: String?
        if typedImapUser == input.originalImapUser {
            imapUser = nil
        } else {
            imapUser = try trimmedOrThrow(typedImapUser, .missingImapUser)
        }
        let smtpPort = try optionalPort(input.smtpPort)
        let trashRetentionDays = try optionalRetention(input.trashRetentionDays, error: .invalidTrashRetention)
        let junkRetentionDays = try optionalRetention(input.junkRetentionDays, error: .invalidJunkRetention)
        let glacierAutoDays = try optionalRetention(input.glacierAutoDays, error: .invalidGlacierAutoDays)
        return AccountUpdateRequest(
            name: name, imapUser: imapUser,
            imapPassword: emptyToNil(input.imapPassword), smtpHost: emptyToNil(input.smtpHost),
            smtpPort: smtpPort, smtpUser: emptyToNil(input.smtpUser),
            smtpPassword: emptyToNil(input.smtpPassword), spamEnabled: input.spamEnabled,
            ordersEnabled: input.ordersEnabled, trashRetentionDays: .some(trashRetentionDays),
            junkRetentionDays: .some(junkRetentionDays), glacierEnabled: input.glacierEnabled,
            glacierAutoDays: .some(glacierAutoDays)
        )
    }

    // MARK: - Field parsing

    private static func trimmedOrThrow(_ value: String, _ error: MVAccountFormError) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw error }
        return trimmed
    }

    private static func emptyToNil(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func optionalPort(_ value: String) throws -> Int? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        guard let port = Int(trimmed), port > 0 else { throw MVAccountFormError.invalidSmtpPort }
        return port
    }

    /// `nil` is "Off" — PostIMAP's retention sweep never runs for this folder. A value below 1
    /// would clear the folder on the next tick (zero) or never run at all (negative), so both are
    /// rejected here the same way the backend's own `ge=1` constraint does.
    private static func optionalRetention(_ value: String, error: MVAccountFormError) throws -> Int? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        guard let days = Int(trimmed), days >= 1 else { throw error }
        return days
    }
}
