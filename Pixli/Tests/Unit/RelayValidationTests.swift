import XCTest
@testable import Pixli

final class RelayValidationTests: XCTestCase {
    func testRequiresHTTPSWithoutEmbeddedCredentialsOrQuery() {
        for value in ["http://mail.example", "https://user:password@mail.example", "https://mail.example?token=abc", "https://mail.example/#fragment", "file:///tmp/relay", "mail.example"] {
            XCTAssertThrowsError(try RelayClient.validatedServer(value), value)
        }
    }
    func testPreservesExplicitHTTPSBasePathAndPort() throws {
        let url = try RelayClient.validatedServer(" https://mail.example:8443/pixli/// \n")
        XCTAssertEqual(url.absoluteString, "https://mail.example:8443/pixli")
        XCTAssertEqual(try RelayClient.validatedServer("https://mail.example/").absoluteString, "https://mail.example")
    }
}
