import Foundation
import Testing

@testable import API

extension SharedClientTests {
  /// Signing in again to a saved server, after its sign-in stopped working.
  @MainActor
  struct ReauthenticationTests {
    private var authentication: AuthenticationService { Audiobookshelf.shared.authentication }
    private let alternative = URL(string: "https://away.example.invalid")!
    private let headers = ["X-Proxy": "yes"]

    enum Method: CaseIterable {
      case password, apiKey
    }

    @Test(arguments: Method.allCases)
    func keepsTheConnectionsSettings(method: Method) async throws {
      defer { signOutEverywhere() }
      let access = jwt("access", "new")
      let stub = try StubServer { _ in .init(body: authorized(["accessToken": access, "refreshToken": "new"])) }
      defer { stub.stop() }
      let server = try await savedServer(at: stub.start())

      let id = try await signInAgain(server, method: method, secret: "new-key")

      #expect(id == "mine")
      #expect(Array(authentication.servers.keys) == ["mine"])
      let saved = try #require(authentication.servers["mine"])
      #expect(saved.token.bearer == (method == .password ? "Bearer \(access)" : "Bearer new-key"))
      #expect(saved.alias == "Home")
      #expect(saved.alternativeURL == alternative)
      #expect(saved.customHeaders == headers)
      #expect(saved.username == "guest")
      #expect(saved.status == .connected)
      #expect(stub.requests.first?.headers["x-proxy"] == "yes")
    }

    @Test(arguments: Method.allCases)
    func aRefusalLeavesTheOldSignInUntouched(method: Method) async throws {
      defer { signOutEverywhere() }
      let stub = try StubServer { _ in .init(status: 401) }
      defer { stub.stop() }
      let server = try await savedServer(at: stub.start())
      server.status = .authenticationError

      await #expect(throws: (any Error).self) {
        try await signInAgain(server, method: method, secret: "wrong")
      }

      let saved = try #require(authentication.servers["mine"])
      #expect(saved.token.bearer == "Bearer old-access")
      #expect(saved.token.refreshToken == "old-refresh")
      #expect(saved.alias == "Home")
      #expect(saved.alternativeURL == alternative)
      #expect(saved.customHeaders == headers)
      #expect(saved.status == .authenticationError)
    }

    private func savedServer(at url: URL) throws -> Server {
      addServer(
        "mine",
        at: url,
        token: .bearer(accessToken: "old-access", refreshToken: "old-refresh", expiresAt: 0, legacyToken: nil),
        headers: headers
      )
      authentication.updateAlias("mine", alias: "Home")
      authentication.updateAlternativeURL("mine", url: alternative)
      return try #require(authentication.servers["mine"])
    }

    /// As the sign-in screen does it: the saved address and headers, and the new secret.
    private func signInAgain(_ server: Server, method: Method, secret: String) async throws -> String {
      switch method {
      case .password:
        try await authentication.login(
          serverURL: server.baseURL.absoluteString,
          username: "guest",
          password: secret,
          customHeaders: server.customHeaders,
          existingServerID: server.id
        )
      case .apiKey:
        try await authentication.loginWithAPIKey(
          serverURL: server.baseURL.absoluteString,
          apiKey: secret,
          customHeaders: server.customHeaders,
          existingServerID: server.id
        )
      }
    }
  }
}
