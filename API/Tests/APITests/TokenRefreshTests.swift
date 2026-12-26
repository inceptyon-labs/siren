import Foundation
import Testing

@testable import API

extension SharedClientTests {
  @MainActor
  struct TokenRefreshTests {
    private var authentication: AuthenticationService { Audiobookshelf.shared.authentication }

    private func token(_ access: String, expiresIn seconds: TimeInterval, legacy: String? = nil) -> Credentials {
      .bearer(
        accessToken: access,
        refreshToken: "\(access)-refresh",
        expiresAt: Date().timeIntervalSince1970 + seconds,
        legacyToken: legacy
      )
    }

    private nonisolated static func refreshed(_ access: String) -> StubServer.Reply {
      .init(body: #"{"user": {"accessToken": "\#(access)", "refreshToken": "new-refresh"}}"#)
    }

    /// The access token is replaced a minute before it runs out.
    @Test(arguments: [(-10.0, true), (30, true), (300, false)])
    func refreshesATokenAboutToExpire(expiresIn: TimeInterval, refreshes: Bool) async throws {
      defer { signOutEverywhere() }
      let access = jwt("access", "new")
      let stub = try StubServer { _ in Self.refreshed(access) }
      defer { stub.stop() }
      try await addServer("a", at: stub.start(), token: token("old", expiresIn: expiresIn), headers: ["X-Proxy": "yes"])
      let server = try #require(authentication.servers["a"])
      var saves = 0
      authentication.onTokenUpdated = { saves += 1 }
      defer { authentication.onTokenUpdated = nil }

      let fresh = try await server.freshToken

      #expect(fresh.bearer == (refreshes ? "Bearer \(access)" : "Bearer old"))
      #expect(server.token.bearer == fresh.bearer)
      #expect(server.token.refreshToken == (refreshes ? "new-refresh" : "old-refresh"))
      #expect(saves == (refreshes ? 1 : 0))
      #expect(stub.requests.map(\.path) == (refreshes ? ["/auth/refresh"] : []))
      if refreshes {
        #expect(stub.requests.first?.headers["x-refresh-token"] == "old-refresh")
        #expect(stub.requests.first?.headers["x-proxy"] == "yes")
      }
    }

    /// A refresh token works once, so requests made together have to share one refresh.
    @Test func requestsMadeTogetherShareOneRefresh() async throws {
      defer { signOutEverywhere() }
      let access = jwt("access", "new")
      let stub = try StubServer { _ in
        Thread.sleep(forTimeInterval: 0.1)  // a slow server, so the others arrive during the refresh
        return Self.refreshed(access)
      }
      defer { stub.stop() }
      try await addServer("a", at: stub.start(), token: token("old", expiresIn: -10))
      let server = try #require(authentication.servers["a"])

      let bearers = try await withThrowingTaskGroup(of: String.self) { group in
        for _ in 0..<5 { group.addTask { try await server.freshToken.bearer } }
        return try await group.reduce(into: []) { $0.append($1) }
      }

      #expect(bearers == Array(repeating: "Bearer \(access)", count: 5))
      #expect(stub.requests.count == 1)
    }

    /// A proxy in front of the server can answer 401 or 403 too, so neither may erase the sign-in.
    /// After any failure the next try waits.
    @Test(arguments: [(401, Server.Status.authenticationError), (403, .authenticationError), (500, .connectionError)])
    func aFailedRefreshKeepsTheSignIn(status: Int, shown: Server.Status) async throws {
      defer { signOutEverywhere() }
      let stub = try StubServer { _ in .init(status: status) }
      defer { stub.stop() }
      try await addServer("a", at: stub.start(), token: token("old", expiresIn: -10))
      let server = try #require(authentication.servers["a"])

      for _ in 0..<2 {
        await #expect(throws: (any Error).self) { try await server.freshToken }
      }

      #expect(server.token.refreshToken == "old-refresh")
      #expect(server.status == shown)
      #expect(stub.requests.count == 1)
    }

    @Test func aRefusedRefreshFallsBackToTheLegacyToken() async throws {
      defer { signOutEverywhere() }
      let stub = try StubServer { _ in .init(status: 401) }
      defer { stub.stop() }
      try await addServer("a", at: stub.start(), token: token("old", expiresIn: -10, legacy: "legacy"))
      let server = try #require(authentication.servers["a"])

      #expect(try await server.freshToken.bearer == "Bearer legacy")
      #expect(server.token.bearer == "Bearer legacy")
    }

    @Test func anUnreadableNewTokenIsNotSaved() async throws {
      defer { signOutEverywhere() }
      let stub = try StubServer { _ in Self.refreshed("not a token") }
      defer { stub.stop() }
      try await addServer("a", at: stub.start(), token: token("old", expiresIn: -10))
      let server = try #require(authentication.servers["a"])

      await #expect(throws: (any Error).self) { try await server.freshToken }

      #expect(server.token.refreshToken == "old-refresh")
    }

    /// The server can end an access token early. The request it refuses fails, and the next one
    /// refreshes first.
    @Test func aRefusedRequestMakesTheNextOneRefresh() async throws {
      defer { signOutEverywhere() }
      let access = jwt("access", "new")
      let stub = try StubServer { request in
        if request.path == "/auth/refresh" { return Self.refreshed(access) }
        return .init(status: request.headers["authorization"] == "Bearer \(access)" ? 200 : 401, body: authorized())
      }
      defer { stub.stop() }
      try await signIn("a", at: stub.start(), token: token("old", expiresIn: 3600))

      await #expect(throws: (any Error).self) { try await authentication.authorize() }
      #expect(authentication.server?.token.refreshToken == "old-refresh")
      _ = try await authentication.authorize()

      #expect(stub.requests.map(\.path) == ["/api/authorize", "/auth/refresh", "/api/authorize"])
      #expect(authentication.server?.status == .connected)
    }
  }
}
