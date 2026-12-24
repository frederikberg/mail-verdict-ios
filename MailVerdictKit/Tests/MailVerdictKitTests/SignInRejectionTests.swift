import XCTest

@testable import MailVerdictKit

/// The sign-in screen after a refusal says one fact once, in words, never the server's code.
final class SignInRejectionTests: XCTestCase {
    func testARefusalIsOneSentenceInWords() {
        let revoked = MVSignInRejection.sentence(MVError.detail("device_revoked", statusCode: 401).userMessage)
        XCTAssertEqual(revoked, "This device was signed out. Sign in again to keep using MailVerdict here.")
        let disabled = MVSignInRejection.sentence(MVError.detail("user_disabled", statusCode: 403).userMessage)
        XCTAssertEqual(disabled, "Your account on this server is turned off. Signing in again does not change that.")
        for detail in [
            MVError.detail("not_authenticated", statusCode: 401).userMessage, "Your sign-in has ended.", nil,
        ] {
            let sentence = MVSignInRejection.sentence(detail)
            XCTAssertEqual(sentence, "Your sign-in has ended. Sign in again.", detail ?? "nil")
        }
    }
}
