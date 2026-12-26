import Foundation
import Testing

@testable import API

/// Tests that use `Audiobookshelf.shared` or Athena's saved answers, which are shared. They run one
/// at a time.
@Suite(.serialized)
struct SharedClientTests {}

@MainActor
func signIn(_ id: String, at url: URL, token: Credentials? = nil) throws {
  let connection = Connection(id: id, serverURL: url, token: token ?? .apiKey(key: id))
  Audiobookshelf.shared.authentication.servers[id] = Server(connection: connection)
  try Audiobookshelf.shared.authentication.switchToServer(id)
}

@MainActor
func signOut(_ id: String) {
  Audiobookshelf.shared.authentication.removeServer(id)
}

/// A library of the signed-in server, selected.
@MainActor
func selectLibrary(_ id: String) throws {
  let json = Data(#"{"id": "\#(id)", "name": "Books"}"#.utf8)
  Audiobookshelf.shared.libraries.current = try JSONDecoder().decode(Library.self, from: json)
}
