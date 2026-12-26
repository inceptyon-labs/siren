import Foundation
import Testing

@testable import API

extension SharedClientTests {
  /// Playback is closed by `onServerWillSwitch`, so it has to run while the old sign-in is active.
  @MainActor
  final class SwitchServerTests {
    private var client: Audiobookshelf { .shared }
    private let url = URL(string: "http://127.0.0.1:9")!
    private let apiKey = jwt("api")
    /// The active sign-in each time the hook ran.
    private var activeWhenCalled: [String?] = []

    init() throws {
      try signIn("first", at: url)
      addServer("second", at: url)
      client.onServerWillSwitch = { [unowned self] in activeWhenCalled.append(client.authentication.server?.id) }
    }

    private func cleanUp() {
      client.onServerWillSwitch = nil
      for id in client.authentication.servers.keys { signOut(id) }
    }

    @Test func closesPlaybackBeforeTheSwitch() async throws {
      defer { cleanUp() }

      try await client.switchToServer("second")

      #expect(activeWhenCalled == ["first"])
      #expect(client.authentication.server?.id == "second")
    }

    @Test func leavesPlaybackAloneWhenNothingChanges() async throws {
      defer { cleanUp() }

      try await client.switchToServer("first")
      await #expect(throws: (any Error).self) { try await self.client.switchToServer("unknown") }

      #expect(activeWhenCalled.isEmpty)
      #expect(client.authentication.server?.id == "first")
    }

    @Test func closesPlaybackBeforeAnInviteSignsIn() async throws {
      defer { cleanUp() }
      let stub = try StubServer { _ in .init(body: authorized()) }
      defer { stub.stop() }

      let id = try await client.authentication.loginWithJWT(serverURL: stub.start(), token: apiKey)

      #expect(activeWhenCalled == ["first"])
      #expect(client.authentication.server?.id == id)
    }

    @Test func leavesPlaybackAloneWhenAnInviteIsRefused() async throws {
      defer { cleanUp() }
      let stub = try StubServer { _ in .init(status: 401) }
      defer { stub.stop() }
      let address = try await stub.start()

      await #expect(throws: (any Error).self) {
        try await self.client.authentication.loginWithJWT(serverURL: address, token: apiKey)
      }

      #expect(activeWhenCalled.isEmpty)
      #expect(client.authentication.server?.id == "first")
    }
  }
}
