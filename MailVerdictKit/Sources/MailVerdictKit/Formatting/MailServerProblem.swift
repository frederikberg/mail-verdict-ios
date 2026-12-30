import Foundation

/// Why the mail server did not do something, in the words of whoever reads them. Only a refusal is quoted:
/// that is a sentence of the mail server's own, the rest names the server's parts. The same words on the web.
public func mvMailServerProblem(errorClass: String?, text: String?) -> String? {
    switch errorClass {
    case "sign_in_refused": return "the mail server refused the password"
    case "host_unreachable": return "the mail server could not be reached"
    case "tls_failed": return "no secure connection to the mail server was possible"
    case "timeout": return "the mail server did not answer in time"
    case "too_large": return "it is too large for the mail server"
    case "not_found": return "what it was about is no longer on the mail server"
    case "conflict": return "it was changed on the mail server meanwhile"
    case "internal": return "something went wrong on this server"
    default: return text
    }
}
