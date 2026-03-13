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

    func testFailureMessageIfPresentDetectsAuthHintsWithoutErrorKeyword() {
        let line = "Please run slim login to continue"

        let message = SlimErrorMapper.failureMessageIfPresent(in: line)

        XCTAssertEqual(message, "Slim authentication is required. Run `slim login` in Terminal, then retry.")
    }

    func testFailureMessageIfPresentReturnsNilForNonFailureLogLine() {
        let line = "connected to edge relay"

        let message = SlimErrorMapper.failureMessageIfPresent(in: line)

        XCTAssertNil(message)
    }

    func testIsAuthenticationRequiredMessageRecognizesMappedHint() {
        let message = "Slim authentication is required. Run `slim login` in Terminal, then retry."

        XCTAssertTrue(SlimErrorMapper.isAuthenticationRequiredMessage(message))
    }

    func testIsAuthenticationRequiredMessageRejectsGenericFailure() {
        let message = "The selected host port is already in use. Pick another published port and retry."

        XCTAssertFalse(SlimErrorMapper.isAuthenticationRequiredMessage(message))
    }
}
