import Foundation

// URLSession and friends live in FoundationNetworking on Linux, where the free CI runner builds
// this package. On Apple platforms the module does not exist and Foundation already has them.
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// The backend's error contract is a JSON body carrying `detail` — FastAPI's default
/// `HTTPException` shape, which every route in this backend raises through.
public enum MVError: Error, Equatable {
    /// The server answered with a JSON body carrying `detail`.
    case detail(String, statusCode: Int)
    /// The server answered with a non-JSON body; the status line is all there is.
    case http(statusCode: Int, reason: String)
    case transport(String)
    case decoding(String)
    /// A 3xx response, or a `text/html` body, on an `/api` call — a login-proxy page came back
    /// instead of JSON, most commonly a cookie-only SSO redirecting an unauthenticated request to
    /// its own sign-in screen rather than answering with a status an API client can act on.
    case proxyRequiresBrowserLogin

    /// The HTTP status the server answered with, when it answered at all.
    public var statusCode: Int? {
        switch self {
        case .detail(_, let statusCode), .http(let statusCode, _): return statusCode
        case .transport, .decoding, .proxyRequiresBrowserLogin: return nil
        }
    }

    /// The server or the proxy in front of it refused the credential rather than the request.
    ///
    /// That is a 401, or a 403 that is not the app's own: the app answers every refusal with a
    /// JSON `detail` (`.detail`), whereas the login proxy answers an invalid token with a bare
    /// non-JSON 403 (`.http`). Worth asking of the error rather than of a status code at each
    /// call site: every caller that has to remember to check is a caller that can forget, and
    /// forgetting means the app shows an empty screen instead of asking for a new token.
    public var isAuthenticationFailure: Bool {
        switch self {
        case .detail(_, let statusCode): return statusCode == 401
        case .http(let statusCode, _): return statusCode == 401 || statusCode == 403
        case .transport, .decoding, .proxyRequiresBrowserLogin:
            return false
        }
    }

    /// The app itself refused this one request (a JSON 403): the credential is fine and the user
    /// stays signed in, the request is simply not theirs to make.
    public var isForbidden: Bool {
        if case .detail(_, 403) = self { return true }
        return false
    }

    /// The app refused because the signed-in user was disabled — the one 403 that ends the
    /// session, since nothing the user does can make the next request succeed.
    public var isDisabled: Bool {
        if case .detail(Self.disabledDetail, 403) = self { return true }
        return false
    }

    /// The `detail` the backend's auth middleware answers a disabled user with.
    static let disabledDetail = "user_disabled"

    /// The server signed this device out: its entry in the list of signed-in devices was revoked,
    /// or the token maps to no device it knows (`device_unrecognised`, which fails closed).
    /// Refreshing the token cannot help, since the refusal follows the device, not the token.
    public var isDeviceRevoked: Bool {
        if case .detail(let detail, 401) = self { return Self.deviceRefusalDetails.contains(detail) }
        return false
    }

    static let deviceRefusalDetails: Set<String> = ["device_revoked", "device_unrecognised"]

    /// What a signed-out device is told, whichever screen the refusal reached first.
    public static let deviceRevokedMessage = "This device was signed out"

    /// The server holds no keys of this person until one of their devices unlocks it, which this app
    /// does by itself (`MVDeviceAccess`). Nothing is lost and nothing was refused.
    public var isLocked: Bool {
        if case .detail("locked", 423) = self { return true }
        return false
    }

    /// The sign-in is fine, but the request carried no device session that counts.
    public var isDeviceRequired: Bool {
        if case .detail("device_required", 403) = self { return true }
        return false
    }

    /// Stands for a server that could not be unlocked just now.
    static let catchingUp = MVError.detail("locked", statusCode: 423)

    /// The server looked at the request and said no, so nothing was changed. Without an answer, or with
    /// one that failed on the way, nobody knows.
    public var isAnswered: Bool { statusCode.map { (400..<500).contains($0) } ?? false }

    /// Whether the app should treat this as the end of the session: a rejected credential, or a
    /// disabled user.
    public var endsSession: Bool { isAuthenticationFailure || isDisabled }

    /// What the user should see. Always non-empty.
    ///
    /// `.decoding`'s own associated text is never this: every call site builds it from
    /// `"\(error)"`, a `DecodingError`'s own verbose, not-for-screens description — it stays
    /// available through `mvTechnicalDetail` (`Formatting/UserFacingError.swift`) for a
    /// disclosure, never as the line shown by default.
    public var userMessage: String {
        if isDeviceRevoked { return Self.deviceRevokedMessage }
        if isLocked { return "MailVerdict is catching up. This continues by itself in a moment." }
        if isDeviceRequired { return "Open MailVerdict on this iPhone to go on." }
        switch self {
        case let .detail(text, _): return Self.words[text] ?? text
        case let .http(code, reason): return "HTTP \(code): \(reason)"
        case let .transport(text): return text
        case .decoding: return "The server's response could not be read."
        case .proxyRequiresBrowserLogin:
            return "This server's login proxy wants a browser sign-in and does not accept an "
                + "access token for API requests."
        }
    }
}

extension MVError {
    /// The server's codes that can reach a screen, in words.
    private static let words = [
        "search_unavailable": "Search is not available right now. Try again in a moment.",
        "provider_not_agreed":
            "The assistant is off until your mail may go to its AI provider. Settings, Security has the switch.",
        "provider_changed": "The AI provider has changed meanwhile. Look again at what is asked.",
        "last_way_in": "This is your last way in. Check your Mail Key or set up another device first.",
        "proof_refused": "This iPhone could not show that it is yours. Try again.",
        "unreachable": "The server does not answer right now. Try again in a moment.",
        "slow_down": "That was a lot of tries. Wait a few minutes.",
    ]
}

private struct ErrorBody: Decodable {
    let detail: String
}

extension MVError {
    /// Build from a response the transport already has in hand.
    public static func from(statusCode: Int, body: Data) -> MVError {
        if let parsed = try? JSONDecoder().decode(ErrorBody.self, from: body),
            !parsed.detail.isEmpty
        {
            return .detail(parsed.detail, statusCode: statusCode)
        }
        return .http(
            statusCode: statusCode,
            reason: HTTPURLResponse.localizedString(forStatusCode: statusCode)
        )
    }
}
