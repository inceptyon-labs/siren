import Foundation
import Testing

@testable import API

extension SharedClientTests {
  /// An answer that arrives after a switch to another profile belongs to the profile that asked.
  @MainActor
  struct LateAnswerTests {
    private var client: Audiobookshelf { .shared }

    /// Sends a request as "first" and switches to "second" before `reply` is sent.
    private func switchWhileWaiting<Value: Sendable>(
      token: Credentials = .apiKey(key: "first"),
      reply: String,
      for request: @escaping @MainActor () async throws -> Value
    ) async throws -> Value {
      let (arrivals, arrival) = AsyncStream<Void>.makeStream()
      let switched = DispatchSemaphore(value: 0)
      let stub = try StubServer { _ in
        arrival.yield()
        switched.wait()
        return .init(body: reply)
      }
      defer { stub.stop() }
      let url = try await stub.start()
      try signIn("first", at: url, token: token)
      addServer("second", at: url)

      let answer = Task { try await request() }
      for await _ in arrivals { break }
      try client.authentication.switchToServer("second")
      switched.signal()
      return try await answer.value
    }

    @Test func accountDetailsGoToTheProfileThatAsked() async throws {
      defer { signOutEverywhere() }
      let expiresAt = Date().timeIntervalSince1970 + 3600
      let token = Credentials.bearer(accessToken: "a", refreshToken: "r", expiresAt: expiresAt, legacyToken: nil)

      _ = try await switchWhileWaiting(token: token, reply: authorized(["token": "legacy"])) {
        try await Audiobookshelf.shared.authentication.authorize()
      }

      let first = try #require(client.authentication.servers["first"])
      let second = try #require(client.authentication.servers["second"])
      #expect(first.username == "guest")
      #expect(first.token.legacyToken == "legacy")
      #expect(second.username == nil)
      #expect(second.token.bearer == "Bearer second")
    }

    @Test func librariesStayWithTheProfileThatAsked() async throws {
      defer { signOutEverywhere() }

      let fetched = try await switchWhileWaiting(reply: #"{"libraries": [{"id": "l", "name": "Books"}]}"#) {
        try await Audiobookshelf.shared.libraries.fetch()
      }

      #expect(fetched.map(\.serverID) == ["first"])
      #expect(client.libraries.libraries.isEmpty)
    }
  }
}

extension Credentials {
  fileprivate var legacyToken: String? {
    if case .bearer(_, _, _, let legacyToken) = self { legacyToken } else { nil }
  }
}
