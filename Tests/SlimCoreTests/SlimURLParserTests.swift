import XCTest
@testable import SlimCore

final class SlimURLParserTests: XCTestCase {
    func testExtractsFirstHttpsURL() {
        let line = "Tunnel ready at https://abc123.slim.link for port 3000"

        let url = SlimURLParser.extractFirstURL(from: line)

        XCTAssertEqual(url?.absoluteString, "https://abc123.slim.link")
    }

    func testReturnsNilWithoutURL() {
        let line = "starting share session..."

        let url = SlimURLParser.extractFirstURL(from: line)

        XCTAssertNil(url)
    }

    func testTrimsTrailingPunctuation() {
        let line = "Open this: https://foo.example.com/bar?x=1)."

        let url = SlimURLParser.extractFirstURL(from: line)

        XCTAssertEqual(url?.absoluteString, "https://foo.example.com/bar?x=1")
    }
}
