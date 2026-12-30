import Foundation
import XCTest

@testable import MailVerdictKit

final class MVSpellingsTests: XCTestCase {
    func testUmlautsAndTheirTwoLettersFindEachOther() {
        for (typed, text) in [
            ("mueller", "Müller"), ("müller", "Mueller"), ("muller", "Müller"), ("strasse", "Straße"),
            ("straße", "Strasse"), ("jörg", "Joerg"),
        ] {
            XCTAssertTrue(MVSpellings.contains(typed, in: text), "\(typed) in \(text)")
        }
        XCTAssertFalse(MVSpellings.contains("neu", in: "nü"), "the ue of neue is no ü")
        XCTAssertFalse(MVSpellings.contains("fae", in: "Fahrt"), "one letter for two only as a whole end")
        XCTAssertTrue(MVSpellings.contains("fae", in: "Fä"))
    }

    func testTheMarkCoversTheLettersAsWritten() {
        XCTAssertEqual(
            MVMarkedText.marking("strasse", in: "Alte Straße 3").pieces.filter(\.marked).map(\.text), ["Straße"])
    }
}
