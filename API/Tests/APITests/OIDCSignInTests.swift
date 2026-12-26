import CryptoKit
import Foundation
import Testing

@testable import API

extension SharedClientTests {
  /// Single sign-on, from the server's redirect to the saved tokens. A closure stands in for the browser.
  @MainActor
  struct OIDCSignInTests {
    private var authentication: AuthenticationService { Audiobookshelf.shared.authentication }
    private let headers = ["X-Proxy": "yes"]

    /// A server that sends the browser to `signInPage`, then signs in whoever comes back.
    private func server(signInPage: String = "https://id.example.com/authorize?state=abc") throws -> StubServer {
      let access = jwt("access")
      return try StubServer { request in
        guard request.path == "/auth/openid" else {
          return .init(body: authorized(["accessToken": access, "refreshToken": "refresh"]))
        }
        return .init(status: 302, headers: ["Location": signInPage, "Set-Cookie": "sid=cookie; Path=/; HttpOnly"])
      }
    }

    @Test func signsInWithTheCodeFromTheBrowser() async throws {
      defer { signOutEverywhere() }
      let stub = try server()
      defer { stub.stop() }
      let manager = try await OIDCAuthenticationManager(serverURL: stub.start().absoluteString, customHeaders: headers)

      let id = try await manager.start { page, _ in
        #expect(page.absoluteString == "https://id.example.com/authorize?state=abc")
        return URL(string: "siren://oauth?code=the-code&state=abc")!
      }

      try #require(stub.requests.map(\.path) == ["/auth/openid", "/auth/openid/callback"])
      let (first, callback) = (stub.requests[0], stub.requests[1])
      #expect(first.query["redirect_uri"] == "siren://oauth")
      #expect(first.query["code_challenge_method"] == "S256")
      #expect(first.headers["x-proxy"] == "yes")
      #expect(callback.query["code"] == "the-code")
      #expect(callback.query["state"] == "abc")
      #expect(callback.headers["cookie"] == "sid=cookie")
      #expect(callback.headers["x-proxy"] == "yes")
      // The server accepts the code only from whoever holds the verifier behind the first request.
      let verifier = try #require(callback.query["code_verifier"])
      let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
      #expect(verifier.count == 43)
      #expect(first.query["code_challenge"] == challenge)
      #expect(authentication.servers[id]?.token.refreshToken == "refresh")
    }

    /// Another sign-in's callback, one without a state, a refusal, and one without a code.
    @Test(arguments: ["code=c&state=other", "code=c", "error=access_denied&state=abc", "state=abc"])
    func refusesACallbackItCannotTrust(query: String) async throws {
      defer { signOutEverywhere() }
      let stub = try server()
      defer { stub.stop() }
      let manager = try await OIDCAuthenticationManager(serverURL: stub.start().absoluteString)

      await #expect(throws: OIDCError.self) {
        try await manager.start { _, _ in URL(string: "siren://oauth?\(query)")! }
      }

      #expect(stub.requests.map(\.path) == ["/auth/openid"])
      #expect(authentication.servers.isEmpty)
    }

    /// The server's own headers can hold a proxy's secret, so the identity provider doesn't get them.
    @Test(arguments: [
      ("https://id.example.com/authorize?state=abc", false), ("http://127.0.0.1/login?state=abc", true),
    ])
    func sendsTheServersHeadersOnlyToTheServer(page: String, sent: Bool) async throws {
      defer { signOutEverywhere() }
      let stub = try server(signInPage: page)
      defer { stub.stop() }
      let manager = try await OIDCAuthenticationManager(serverURL: stub.start().absoluteString, customHeaders: headers)

      _ = try await manager.start { _, pageHeaders in
        #expect(pageHeaders == (sent ? headers : [:]))
        return URL(string: "siren://oauth?code=c&state=abc")!
      }
    }

    @Test func explainsAServerThatRefusesTheAppsAddress() async throws {
      let stub = try StubServer { _ in .init(status: 400, body: "Invalid redirect_uri") }
      defer { stub.stop() }
      let manager = try await OIDCAuthenticationManager(serverURL: stub.start().absoluteString)

      do {
        _ = try await manager.start { page, _ in page }
        Issue.record("start should have thrown")
      } catch OIDCError.invalidCallback {
        // The message that tells the person which address to allow.
      }
    }
  }
}
