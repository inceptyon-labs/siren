import Foundation
import Testing

@testable import API
@testable import SirenKit

extension SharedClientTests {
  /// Nothing goes to Athena without the profile's permission.
  @MainActor
  struct AthenaTests {
    private let profile = "athena-\(UUID().uuidString)"
    private let body = Athena.Request(
      count: 3,
      books: [Athena.BookLine(id: "book", title: "Dune")],
      taste: .init(liked: ["book"], finished: [], listening: []),
      suggest: 2
    )

    @Test func aProfileIsUnansweredUntilItAnswers() {
      defer { Athena.save(nil) }
      let athena = Athena(url: URL(string: "http://athena.invalid:8800")!)

      #expect(athena.sharing(for: profile) == nil)
      athena.saveSharing(false, provider: "openai", for: profile)

      #expect(athena.sharing(for: profile)?.isAllowed == false)
      #expect(athena.sharing(for: profile)?.provider == "openai")
      #expect(athena.sharing(for: "\(profile)-other") == nil)
    }

    @Test func anAnswerDoesNotCoverAnotherAddress() {
      defer { Athena.save(nil) }
      let first = URL(string: "http://athena.invalid:8800")!
      let second = URL(string: "http://elsewhere.invalid:8800")!
      Athena.save(first)
      Athena(url: first).saveSharing(true, provider: "openai", for: profile)

      // Saving the same address again keeps the answer.
      Athena.save(first)
      #expect(Athena(url: first).sharing(for: profile)?.isAllowed == true)
      #expect(Athena(url: second).sharing(for: profile) == nil)

      // Changing the address and back asks again.
      Athena.save(second)
      Athena.save(first)
      #expect(Athena.saved?.url == first)
      #expect(Athena(url: first).sharing(for: profile) == nil)
    }

    @Test func sendsTheLibraryOnceAllowed() async throws {
      let stubs = try await Stubs(provider: "openai")
      defer { stubs.stop(profile) }
      try signIn(profile, at: stubs.audiobookshelfURL)
      stubs.athena.saveSharing(true, provider: "openai", for: profile)

      let answer = try await stubs.athena.books(body, for: profile, maySend: { true })

      #expect(answer.picks.map(\.id) == ["book"])
      #expect(answer.suggestions.map(\.title) == ["Hyperion"])
      let sent = try #require(stubs.sent.first)
      #expect(sent.method == "POST")
      #expect(sent.headers["x-audiobookshelf-token"] == profile)
      let json = try #require(try JSONSerialization.jsonObject(with: sent.body) as? [String: Any])
      #expect((json["books"] as? [[String: Any]])?.first?["title"] as? String == "Dune")
      #expect(json["count"] as? Int == 3)
    }

    /// Unanswered, refused, and allowed for another AI service.
    @Test(arguments: [nil, (false, "openai"), (true, "anthropic")] as [(Bool, String)?])
    func sendsNothingWithoutPermission(answer: (Bool, String)?) async throws {
      let stubs = try await Stubs(provider: "openai")
      defer { stubs.stop(profile) }
      try signIn(profile, at: stubs.audiobookshelfURL)
      if let answer { stubs.athena.saveSharing(answer.0, provider: answer.1, for: profile) }

      await #expect(throws: Athena.PermissionNeeded.self) {
        try await stubs.athena.books(body, for: profile, maySend: { true })
      }

      #expect(stubs.sent.isEmpty)
    }

    @Test func forgetsAYesGivenForAnotherAIService() async throws {
      let stubs = try await Stubs(provider: "openai")
      defer { stubs.stop(profile) }
      stubs.athena.saveSharing(true, provider: "anthropic", for: profile)

      _ = try? await stubs.athena.books(body, for: profile, maySend: { true })

      #expect(stubs.athena.sharing(for: profile) == nil)
    }

    /// The app answers false for a kids profile, or once the screen's profile has changed.
    @Test func sendsNothingWhenTheCallerNoLongerAllowsIt() async throws {
      let stubs = try await Stubs(provider: "openai")
      defer { stubs.stop(profile) }
      try signIn(profile, at: stubs.audiobookshelfURL)
      stubs.athena.saveSharing(true, provider: "openai", for: profile)

      await #expect(throws: Athena.PermissionNeeded.self) {
        try await stubs.athena.books(body, for: profile, maySend: { false })
      }

      #expect(stubs.sent.isEmpty)
    }

    @Test func sendsNothingForAProfileThatIsNotSignedIn() async throws {
      let stubs = try await Stubs(provider: "openai")
      defer { stubs.stop(profile) }
      try signIn(profile, at: stubs.audiobookshelfURL)
      stubs.athena.saveSharing(true, provider: "openai", for: "\(profile)-other")

      await #expect(throws: Athena.Failure.self) {
        try await stubs.athena.books(body, for: "\(profile)-other", maySend: { true })
      }

      #expect(stubs.sent.isEmpty)
    }

    enum Change: CaseIterable {
      case answerWithdrawn, providerChanged, profileSwitched
    }

    /// Getting a fresh token takes a while; these happen during it.
    @Test(arguments: Change.allCases)
    func sendsNothingWhenPermissionChangesWhileGettingReady(change: Change) async throws {
      let profile = profile
      let other = "\(profile)-other"
      let stubs = try await Stubs(provider: "openai") { athena in
        switch change {
        case .answerWithdrawn: athena.saveSharing(false, provider: "openai", for: profile)
        case .providerChanged: athena.saveSharing(true, provider: "anthropic", for: profile)
        case .profileSwitched:
          DispatchQueue.main.sync {
            MainActor.assumeIsolated { try? Audiobookshelf.shared.authentication.switchToServer(other) }
          }
        }
      }
      defer {
        stubs.stop(profile)
        signOut(other)
      }
      try signIn(other, at: stubs.audiobookshelfURL)
      try signIn(
        profile,
        at: stubs.audiobookshelfURL,
        token: .bearer(accessToken: "old", refreshToken: "refresh", expiresAt: 0, legacyToken: nil)
      )
      stubs.athena.saveSharing(true, provider: "openai", for: profile)

      await #expect(throws: Athena.PermissionNeeded.self) {
        try await stubs.athena.books(body, for: profile, maySend: { true })
      }

      #expect(stubs.sent.isEmpty)
    }

    @Test func reportsAthenasErrorMessage() async throws {
      let stubs = try await Stubs(provider: "openai", status: 503)
      defer { stubs.stop(profile) }
      try signIn(profile, at: stubs.audiobookshelfURL)
      stubs.athena.saveSharing(true, provider: "openai", for: profile)

      let failure = await #expect(throws: Athena.Failure.self) {
        try await stubs.athena.books(body, for: profile, maySend: { true })
      }

      #expect(failure?.status == 503)
      #expect(failure?.errorDescription == "No AI key")
    }

    /// An Athena and the Audiobookshelf it checks tokens against.
    @MainActor
    private struct Stubs {
      let athena: Athena
      let audiobookshelfURL: URL
      private let athenaServer: StubServer
      private let audiobookshelfServer: StubServer

      /// The books sent to Athena.
      var sent: [StubServer.Request] { athenaServer.requests.filter { $0.path == "/v1/books" } }

      init(
        provider: String,
        status: Int = 200,
        whileRefreshing: @escaping @Sendable (Athena) -> Void = { _ in }
      ) async throws {
        athenaServer = try StubServer { request in
          if request.path == "/healthz" { return .init(body: #"{"books": true, "provider": "\#(provider)"}"#) }
          guard status == 200 else { return .init(status: status, body: #"{"error": "No AI key"}"#) }
          return .init(
            body: """
              {"picks": [{"id": "book", "reason": "r"}],
               "suggestions": [{"title": "Hyperion", "author": "Dan Simmons", "reason": "r"}]}
              """
          )
        }
        let athena = Athena(url: try await athenaServer.start())
        self.athena = athena
        audiobookshelfServer = try StubServer { _ in
          whileRefreshing(athena)
          let payload = Data(#"{"type":"access","exp":4000000000}"#.utf8).base64EncodedString()
            .replacingOccurrences(of: "=", with: "")
          return .init(body: #"{"user": {"accessToken": "h.\#(payload).s", "refreshToken": "next"}}"#)
        }
        audiobookshelfURL = try await audiobookshelfServer.start()
      }

      func stop(_ profile: String) {
        athenaServer.stop()
        audiobookshelfServer.stop()
        signOut(profile)
        Athena.save(nil)
      }
    }
  }
}
