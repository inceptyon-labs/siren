import Foundation
import Testing

@testable import SirenKit

struct ReadMeABookTests {
  @Test func searchesWithTheTokenAndTheProxyHeaders() async throws {
    let (stub, client) = try await client(headers: ["CF-Access-Client-Id": "proxy", "Authorization": "nope"]) { _ in
      .init(
        body: """
          {"page": 2, "hasMore": true, "results": [{"asin": "A1", "title": "Dune", "author": "Frank Herbert",
           "coverArtUrl": "https://example.invalid/c.jpg", "isAvailable": false, "isRequested": true}]}
          """
      )
    }
    defer { stub.stop() }

    let page = try await client.search("dune & sons", page: 2)

    #expect(page.hasMore)
    #expect(page.results.first?.isRequested == true)
    #expect(page.results.first?.coverURL?.lastPathComponent == "c.jpg")
    let request = try #require(stub.requests.first)
    #expect(request.method == "GET" && request.path == "/api/audiobooks/search")
    #expect(request.query == ["q": "dune & sons", "page": "2"])
    #expect(request.headers["authorization"] == "Bearer token")
    #expect(request.headers["cf-access-client-id"] == "proxy")
  }

  @Test func requestsABookAndCancelsARequest() async throws {
    let (stub, client) = try await client { request in
      guard request.method == "GET" else { return .init() }
      return .init(body: #"{"requests": [\#(Self.request("r1", "pending"))]}"#)
    }
    defer { stub.stop() }

    try await client.request(asin: "A1", title: "Dune", author: "Frank Herbert", narrator: nil, coverArtUrl: nil)
    let existing = try #require(try await client.myRequests(status: "active", limit: 5).first)
    try await client.cancel(existing)

    let requests = stub.requests
    #expect(requests.map(\.path) == ["/api/requests", "/api/requests", "/api/requests/r1/cancel"])
    #expect(requests.map(\.method) == ["POST", "GET", "POST"])
    let body = try JSONDecoder().decode([String: [String: String]].self, from: requests[0].body)
    #expect(body == ["audiobook": ["asin": "A1", "title": "Dune", "author": "Frank Herbert"]])
    #expect(requests[1].query == ["myOnly": "true", "type": "audiobook", "status": "active", "take": "5"])
  }

  /// Declined requests show; ones the listener cancelled don't.
  @Test func listsOutstandingAndRecentRequestsNewestFirst() async throws {
    let (stub, client) = try await client { request in
      let rows: [String] =
        switch request.query["status"] {
        case "active": [Self.request("downloading", "downloading", updated: "2026-01-02")]
        case "completed": [Self.request("ready", "available", updated: "2026-01-03")]
        case "cancelled":
          [
            Self.request("declined", "denied", updated: "2026-01-01"),
            Self.request("withdrawn", "cancelled", updated: "2026-01-04"),
          ]
        default: []
        }
      return .init(body: #"{"requests": [\#(rows.joined(separator: ","))]}"#)
    }
    defer { stub.stop() }

    let requests = try await client.myRequests()

    #expect(requests.map(\.id) == ["ready", "downloading", "declined"])
  }

  @Test(
    arguments: [
      (409, #"{"error": "AlreadyRequested", "message": "Already requested"}"#, "Already requested"),
      (401, "", "ReadMeABook didn't accept the token."),
      (403, "{}", "This token isn't allowed to do that."),
      (500, "oops", "ReadMeABook returned an error (500)."),
    ]
  )
  func saysWhyACallFailed(status: Int, body: String, message: String) async throws {
    let (stub, client) = try await client { _ in .init(status: status, body: body) }
    defer { stub.stop() }

    let failure = await #expect(throws: ReadMeABook.Failure.self) { try await client.me() }

    #expect(failure?.status == status)
    #expect(failure?.errorDescription == message)
  }

  @Test(
    arguments: [
      ("awaiting_approval", ReadMeABook.Status.waitingForApproval, true, true, false),
      ("awaiting_search", .searching, true, true, false),
      ("downloading", .downloading, true, true, false),
      ("awaiting_import", .adding, true, false, false),
      ("awaiting_release", .awaitingRelease, true, true, false),
      ("completed", .available, false, false, false),
      ("warn", .failed, false, false, true),
      ("denied", .declined, false, false, false),
      ("cancelled", .cancelled, false, false, true),
      ("something_new", .other("something_new"), false, false, false),
    ]
  )
  func groupsStatusesAsAListenerSeesThem(
    raw: String,
    status: ReadMeABook.Status,
    active: Bool,
    canCancel: Bool,
    canRequestAgain: Bool
  ) throws {
    let decoded = try JSONDecoder().decode(ReadMeABook.Status.self, from: Data("\"\(raw)\"".utf8))

    #expect(decoded == status)
    #expect(decoded.isActive == active)
    #expect(decoded.canCancel == canCancel)
    #expect(decoded.canRequestAgain == canRequestAgain)
  }

  /// The admin's password signs in once; the other calls use that session, not the API token.
  @Test(arguments: [true, false])
  func makesATokenForSomeoneElse(hasAccount: Bool) async throws {
    let (stub, client) = try await client { request in
      switch (request.method, request.path) {
      case ("POST", "/api/auth/admin/login"): .init(body: #"{"accessToken": "session"}"#)
      case ("GET", "/api/admin/users"):
        .init(body: #"{"users": [\#(hasAccount ? #"{"id": "u1", "plexUsername": "Sam"}"# : "")]}"#)
      case ("POST", "/api/admin/users"): .init(body: #"{"user": {"id": "u2"}}"#)
      default: .init(body: #"{"fullToken": "rmab_new"}"#)
      }
    }
    defer { stub.stop() }

    let token = try await client.makeToken(for: "sam", tokenName: "Siren", adminUsername: "admin", adminPassword: "pw")

    #expect(token == "rmab_new")
    let requests = stub.requests
    #expect(requests.first?.headers["authorization"] == nil)
    #expect(requests.dropFirst().allSatisfy { $0.headers["authorization"] == "Bearer session" })
    #expect(requests.filter { $0.path == "/api/admin/users" && $0.method == "POST" }.count == (hasAccount ? 0 : 1))
    let made = try JSONDecoder().decode([String: String].self, from: #require(requests.last).body)
    #expect(made == ["name": "Siren", "userId": hasAccount ? "u1" : "u2"])
  }

  @Test func suggestsTheDefaultPortOnTheServersHost() {
    let server = URL(string: "https://books.example.invalid:13378/abs?x=1")!

    #expect(ReadMeABook.suggestedURL(near: server)?.absoluteString == "https://books.example.invalid:3030")
    #expect(Athena.suggestedURL(near: server)?.absoluteString == "https://books.example.invalid:8800")
  }

  private func client(
    headers: [String: String] = [:],
    reply: @escaping @Sendable (StubServer.Request) -> StubServer.Reply
  ) async throws -> (StubServer, ReadMeABook) {
    let stub = try StubServer(reply: reply)
    let account = RequestsAccount(url: try await stub.start(), token: "token", headers: headers)
    return (stub, ReadMeABook(account: account))
  }

  private static func request(_ id: String, _ status: String, updated: String = "2026-01-01") -> String {
    """
    {"id": "\(id)", "status": "\(status)", "progress": 0, "updatedAt": "\(updated)",
     "audiobook": {"title": "Dune", "author": "Frank Herbert"}}
    """
  }
}
