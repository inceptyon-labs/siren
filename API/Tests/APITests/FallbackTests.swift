import Foundation
import Testing

@testable import API

extension SharedClientTests {
  /// What happens when the main address can't be reached and the server has an alternative one.
  @MainActor
  struct FallbackTests {
    private var authentication: AuthenticationService { Audiobookshelf.shared.authentication }
    /// Nothing listens here, so the connection is refused at once.
    private let secure = URL(string: "https://127.0.0.1:9")!
    private let plain = URL(string: "http://127.0.0.1:9")!

    private func connect(main: URL, alternative: URL, token: Credentials? = nil) throws -> Server {
      try signIn("a", at: main, token: token)
      authentication.updateAlternativeURL("a", url: alternative)
      return try #require(authentication.server)
    }

    /// Neither the sign-in nor the refresh token may reach an HTTP address on its own.
    @Test(arguments: [3600.0, -10])
    func neverSwitchesFromHTTPSToHTTPUnasked(expiresIn: TimeInterval) async throws {
      defer { signOutEverywhere() }
      let stub = try StubServer { _ in .init(body: authorized()) }
      defer { stub.stop() }
      let expiry = Date().timeIntervalSince1970 + expiresIn
      let token = Credentials.bearer(accessToken: "a", refreshToken: "r", expiresAt: expiry, legacyToken: nil)
      let server = try await connect(main: secure, alternative: stub.start(), token: token)

      await #expect(throws: (any Error).self) { try await authentication.authorize() }

      #expect(stub.requests.isEmpty)
      #expect(server.urlMode == .primary)
    }

    @Test func switchesToHTTPOnceAllowedAndBackWhenTurnedOff() async throws {
      defer { signOutEverywhere() }
      let stub = try StubServer { _ in .init(body: authorized()) }
      defer { stub.stop() }
      let server = try await connect(main: secure, alternative: stub.start())

      authentication.setAllowsHTTPFallback("a", allows: true)
      _ = try await authentication.authorize()
      #expect(stub.requests.map(\.path) == ["/api/authorize"])
      #expect(server.urlMode == .fallback)

      authentication.setAllowsHTTPFallback("a", allows: false)
      #expect(server.urlMode == .primary)
    }

    /// An HTTP main address, and an HTTP alternative the person chose, work without the setting.
    @Test(arguments: [false, true])
    func httpStillWorksWhenChosen(choosesAlternative: Bool) async throws {
      defer { signOutEverywhere() }
      let stub = try StubServer { _ in .init(body: authorized()) }
      defer { stub.stop() }
      _ = try await connect(main: choosesAlternative ? secure : plain, alternative: stub.start())
      if choosesAlternative { authentication.setUsingAlternativeURL("a", isUsing: true) }

      _ = try await authentication.authorize()

      #expect(stub.requests.map(\.path) == ["/api/authorize"])
    }

    /// The setting is saved with the sign-in, is off for sign-ins saved before it existed, and goes
    /// away with the address.
    @Test func theSettingIsSavedWithTheSignIn() throws {
      defer { signOutEverywhere() }
      let server = try connect(main: secure, alternative: plain)
      authentication.setAllowsHTTPFallback("a", allows: true)

      let saved = try JSONEncoder().encode(Connection(server))
      #expect(try JSONDecoder().decode(Connection.self, from: saved).allowsHTTPFallback)

      var old = try #require(JSONSerialization.jsonObject(with: saved) as? [String: Any])
      old["allowsHTTPFallback"] = nil
      let oldData = try JSONSerialization.data(withJSONObject: old)
      #expect(try !JSONDecoder().decode(Connection.self, from: oldData).allowsHTTPFallback)

      authentication.updateAlternativeURL("a", url: nil)
      #expect(!server.allowsHTTPFallback)
    }
  }
}
