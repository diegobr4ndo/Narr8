import Foundation
import XCTest
import Network
@testable import Narr8

final class AccountTests: XCTestCase {
    func testLocalCallbackMatchesOnlyPendingRegistration() throws {
        let request = "GET /auth/callback?state=test&code=abc&client_id=client HTTP/1.1\r\nHost: 127.0.0.1:9090\r\n\r\n"
        let data = Data(request.utf8)
        let result = try XCTUnwrap(ChatGPTCallback.parse(data, state: "test", port: 9090)).get()
        XCTAssertEqual(result.redirectURI, "http://127.0.0.1:9090/auth/callback")
        XCTAssertEqual(result.clientID, "client")
        XCTAssertEqual(result.code, "abc")
        XCTAssertNil(ChatGPTCallback.parse(data, state: "wrong", port: 9090))
        XCTAssertNil(ChatGPTCallback.parse(data, state: "test", port: 9191))
        let duplicate = request.replacingOccurrences(of: "code=abc", with: "code=abc&code=def")
        XCTAssertNil(ChatGPTCallback.parse(Data(duplicate.utf8), state: "test", port: 9090))
    }

    func testRegistrationAndReauthorizationParameters() throws {
        let proof = ChatGPTOAuth.Proof()
        let redirect = "http://127.0.0.1:5931/auth/callback"
        for client in [nil, "existing"] {
            let url = try proof.authorizationURL(host: "host", client: client, hint: nil, redirect: redirect)
            XCTAssertEqual(url.host, "auth.openai.com")
            XCTAssertFalse(url.absoluteString.contains(proof.verifier))
            let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            func value(_ key: String) -> String? { query.first { $0.name == key }?.value }
            XCTAssertEqual(value("redirect_uri"), redirect)
            XCTAssertEqual(value("client_id"), client ?? "dynamic_agent_client")
            XCTAssertEqual(value("agent_name_hint"), client == nil ? "Narr8" : nil)
            XCTAssertEqual(value("state"), proof.state)
            XCTAssertEqual(value("nonce"), proof.nonce)
            XCTAssertEqual(value("code_challenge_method"), "S256")
            XCTAssertEqual(value("code_challenge")?.count, 43)
        }
    }
}
