import XCTest

@testable import MailVerdictKit

final class MVThisDeviceTests: XCTestCase {
    /// Two phones in one list are told apart without anybody naming them, and a name once given wins
    /// over the model everywhere.
    func testStartsWithTheModelAndKeepsTheNameGiven() throws {
        let suite = "this-device-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertNotEqual(
            MVThisDevice.name(identifier: "iPhone18,1", defaults: defaults),
            MVThisDevice.name(identifier: "iPhone17,3", defaults: defaults))
        XCTAssertEqual(MVThisDevice.name(identifier: "iPhone99,1", defaults: defaults), "iPhone")
        MVThisDevice.remember("  ", defaults: defaults)
        MVThisDevice.remember("Pocket", defaults: defaults)
        XCTAssertEqual(MVThisDevice.name(identifier: "iPhone18,1", defaults: defaults), "Pocket")
    }
}
