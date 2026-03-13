import XCTest
@testable import SlimCore

final class SlimErrorMapperTests: XCTestCase {
    func testMapsAuthErrorToActionableGuidance() {
        let message = "Error: not authenticated, please login"

        let mapped = SlimErrorMapper.userFacingMessage(from: message)

        XCTAssertEqual(mapped, "Slim authentication is required. Run `slim login` in Terminal, then retry.")
    }

    func testMapsPermissionErrorToActionableGuidance() {
        let message = "permission denied while creating network route"

        let mapped = SlimErrorMapper.userFacingMessage(from: message)

        XCTAssertEqual(mapped, "Slim needs local system permissions. Approve macOS prompts and retry.")
    }

    func testPassesThroughUnknownErrors() {
        let message = "unexpected remote API response"

        let mapped = SlimErrorMapper.userFacingMessage(from: message)

        XCTAssertEqual(mapped, message)
    }
}
