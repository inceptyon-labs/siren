import Foundation
import Testing

@testable import API

extension SharedClientTests {
  @MainActor
  struct SignInTests {
    private var authentication: AuthenticationService { Audiobookshelf.shared.authentication }

    @Test func passwordSignInKeepsTheTokensAndTheAccount() async throws {
      defer { signOutEverywhere() }
      let access = jwt("access")
      let stub = try StubServer { _ in .init(body: authorized(["accessToken": access, "refreshToken": "refresh"])) }
      defer { stub.stop() }

      let id = try await authentication.login(
        serverURL: stub.start().absoluteString,
        username: "guest",
        password: "p\"ss",
        customHeaders: ["X-Proxy": "yes"]
      )

      let request = try #require(stub.requests.first)
      #expect(request.method == "POST" && request.path == "/login")
      #expect(request.headers["x-return-tokens"] == "true")
      #expect(request.headers["x-proxy"] == "yes")
      #expect(
        try JSONDecoder().decode([String: String].self, from: request.body) == [
          "username": "guest", "password": "p\"ss",
        ]
      )
      let server = try #require(authentication.servers[id])
      #expect(server.token.bearer == "Bearer \(access)")
      #expect(server.token.refreshToken == "refresh")
      #expect(server.customHeaders == ["X-Proxy": "yes"])
      #expect(server.username == "guest")
    }

    /// A wrong password, and a server that accepts it but sends no token.
    @Test(arguments: [(401, "Unauthorized"), (200, authorized())])
    func passwordSignInThatFailsAddsNoServer(status: Int, body: String) async throws {
      defer { signOutEverywhere() }
      let stub = try StubServer { _ in .init(status: status, body: body) }
      defer { stub.stop() }
      let address = try await stub.start().absoluteString

      await #expect(throws: (any Error).self) {
        try await authentication.login(serverURL: address, username: "guest", password: "wrong")
      }

      #expect(authentication.servers.isEmpty)
    }

    @Test func signingInAgainKeepsTheConnection() async throws {
      defer { signOutEverywhere() }
      let access = jwt("access", "new")
      let stub = try StubServer { _ in .init(body: authorized(["accessToken": access, "refreshToken": "new"])) }
      defer { stub.stop() }
      let url = try await stub.start()
      addServer(
        "mine",
        at: url,
        token: .bearer(accessToken: "old", refreshToken: "old", expiresAt: 0, legacyToken: nil)
      )
      authentication.updateAlias("mine", alias: "Home")
      let server = try #require(authentication.servers["mine"])
      server.status = .authenticationError

      let id = try await authentication.login(
        serverURL: url.absoluteString,
        username: "guest",
        password: "right",
        existingServerID: "mine"
      )

      #expect(id == "mine")
      #expect(Array(authentication.servers.keys) == ["mine"])
      #expect(server.token.bearer == "Bearer \(access)")
      #expect(server.alias == "Home")
      #expect(server.status == .connected)
    }

    @Test func aRefusedSignInKeepsTheOldTokens() async throws {
      defer { signOutEverywhere() }
      let stub = try StubServer { _ in .init(status: 401) }
      defer { stub.stop() }
      let url = try await stub.start()
      addServer(
        "mine",
        at: url,
        token: .bearer(accessToken: "old", refreshToken: "old", expiresAt: 0, legacyToken: nil)
      )

      await #expect(throws: (any Error).self) {
        try await authentication.login(
          serverURL: url.absoluteString,
          username: "guest",
          password: "wrong",
          existingServerID: "mine"
        )
      }
      await #expect(throws: (any Error).self) {
        try await authentication.loginWithAPIKey(
          serverURL: url.absoluteString,
          apiKey: "wrong",
          existingServerID: "mine"
        )
      }

      #expect(authentication.servers["mine"]?.token.refreshToken == "old")
    }

    @Test func apiKeySignInChecksTheKeyFirst() async throws {
      defer { signOutEverywhere() }
      let stub = try StubServer { request in
        .init(status: request.headers["authorization"] == "Bearer good" ? 200 : 401, body: authorized())
      }
      defer { stub.stop() }
      let address = try await stub.start().absoluteString

      await #expect(throws: (any Error).self) {
        try await authentication.loginWithAPIKey(serverURL: address, apiKey: "bad")
      }
      #expect(authentication.servers.isEmpty)

      let id = try await authentication.loginWithAPIKey(serverURL: address, apiKey: "good")
      #expect(authentication.servers[id]?.token.bearer == "Bearer good")
    }

    /// An invite link carries a refresh token, which is traded for a new pair before anything is saved.
    @Test func anInviteTradesItsRefreshToken() async throws {
      defer { signOutEverywhere() }
      let invite = jwt("refresh", "invite")
      let access = jwt("access")
      let stub = try StubServer { _ in
        .init(body: #"{"user": {"accessToken": "\#(access)", "refreshToken": "next"}}"#)
      }
      defer { stub.stop() }

      let id = try await authentication.loginWithJWT(serverURL: stub.start(), token: invite, alias: "Shared")

      #expect(stub.requests.map(\.path) == ["/auth/refresh"])
      #expect(stub.requests.first?.headers["x-refresh-token"] == invite)
      #expect(authentication.server?.id == id)
      #expect(authentication.server?.alias == "Shared")
      #expect(authentication.server?.token.bearer == "Bearer \(access)")
      #expect(authentication.server?.token.refreshToken == "next")
    }

    /// A refused invite, and one with a token of the wrong kind, which isn't sent at all.
    @Test(arguments: [("refresh", 1), ("access", 0)])
    func anInviteThatFailsAddsNoServer(type: String, requests: Int) async throws {
      defer { signOutEverywhere() }
      let stub = try StubServer { _ in .init(status: 401) }
      defer { stub.stop() }
      let address = try await stub.start()

      await #expect(throws: (any Error).self) {
        try await authentication.loginWithJWT(serverURL: address, token: jwt(type))
      }

      #expect(stub.requests.count == requests)
      #expect(authentication.servers.isEmpty)
      #expect(authentication.server == nil)
    }
  }
}
