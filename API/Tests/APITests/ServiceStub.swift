import Foundation
import Testing

@testable import API

/// A signed-in server with a library selected.
@MainActor
struct ServiceStub {
  private let server: StubServer

  var requests: [StubServer.Request] { server.requests }

  init(reply: @escaping @Sendable (StubServer.Request) -> StubServer.Reply) async throws {
    server = try StubServer(reply: reply)
    try signIn("services", at: await server.start())
    let json = Data(#"{"id": "lib", "name": "Books"}"#.utf8)
    Audiobookshelf.shared.libraries.current = try JSONDecoder().decode(Library.self, from: json)
  }

  init(status: Int = 200, body: String = "{}") async throws {
    try await self.init { _ in .init(status: status, body: body) }
  }

  func stop() {
    server.stop()
    signOut("services")
  }

  /// The last request's JSON body.
  func sent() throws -> [String: Any] {
    let body = try #require(requests.last?.body)
    return try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
  }

  /// "METHOD /path" of each request.
  var calls: [String] { requests.map { "\($0.method) \($0.path)" } }

  nonisolated static func book(_ id: String) -> String {
    """
    {"id": "\(id)", "libraryId": "lib", "addedAt": 5000, "updatedAt": 5000,
     "media": {"duration": 60, "metadata": {"title": "\(id)"}}}
    """
  }

  nonisolated static let playlist = """
    {"id": "p", "name": "Road trip", "libraryId": "lib", "userId": "u", "lastUpdate": 2000, "createdAt": 1000,
     "items": [{"libraryItemId": "a", "libraryItem": \(book("a"))}]}
    """

  nonisolated static let collection = """
    {"id": "c", "name": "Classics", "libraryId": "lib", "lastUpdate": 2000, "createdAt": 1000,
     "books": [\(book("a"))]}
    """
}
