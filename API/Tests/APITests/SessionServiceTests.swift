import Foundation
import Testing

@testable import API

extension SharedClientTests {
  @MainActor
  struct SessionServiceTests {
    /// The app sends a closed session's time another way when the server answers 404, and moves on
    /// to the next session for other codes. It needs the status code to do either.
    @Test(arguments: [404, 500])
    func syncKeepsTheStatusCode(status: Int) async throws {
      let stub = try StubServer { _ in .init(status: status, body: "Not Found") }
      defer { stub.stop() }
      try signIn("listener", at: await stub.start())
      defer { signOut("listener") }

      do {
        try await Audiobookshelf.shared.sessions.sync("closed", timeListened: 12, currentTime: 340)
        Issue.record("sync should have thrown")
      } catch NetworkError.httpError(let statusCode, _) {
        #expect(statusCode == status)
      }
    }
  }
}
