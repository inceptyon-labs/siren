import API
import Combine
import Foundation
import Logging  // SIREN
import SirenKit
import SwiftUI

class DeepLinkManager: ObservableObject {
  static let shared = DeepLinkManager()

  @Published var pendingExportConnection: ExportConnection?
  /// A link that signs in by itself, waiting for the person to say yes.
  @Published var pendingSignIn: ExportConnection?  // SIREN: confirm before a link signs in
  @Published private(set) var isImportingConnection = false

  private init() {}

  func handleDeepLink(_ url: URL) {
    guard
      url.scheme == "siren",  // SIREN: Siren identifiers
      let components = URLComponents(url: url, resolvingAgainstBaseURL: true)
    else { return }

    switch components.host {
    case "play":
      handlePlayDeepLink(components)
    case "open":
      handleOpenDeepLink(components)
    case "connection":
      handleConnectionDeepLink(url)
    default:
      break
    }
  }

  private func handlePlayDeepLink(_ components: URLComponents) {
    let bookID = String(components.path.dropFirst())
    guard bookID.isSafePathComponent else { return }  // SIREN: an id, not a path (`../`)
    let playerManager = PlayerManager.shared

    Task {
      await playerManager.play(bookID)
    }
  }

  private func handleOpenDeepLink(_ components: URLComponents) {
    let bookID = String(components.path.dropFirst())
    guard bookID.isSafePathComponent else { return }  // SIREN: an id, not a path (`../`)
    let playerManager = PlayerManager.shared

    Task {
      await playerManager.open(bookID)
    }
  }

  private func handleConnectionDeepLink(_ url: URL) {
    guard let exportConnection = Self.decodeConnectionDeepLink(url) else {
      Toast(error: "Invalid connection link").show()
      return
    }

    // SIREN: a kids profile can't add sign-ins, and a link that carries one waits for a yes
    if SirenProfiles.shared.isKidsActive {
      Toast(error: "Leave the kids profile to add a sign-in").show()
      return
    }
    if exportConnection.token != nil {
      pendingSignIn = exportConnection
      return
    }

    importConnection(exportConnection)
  }

  /// SIREN: the Athena a link would add: none when this phone has one already.
  static func newAthena(in connection: ExportConnection) -> URL? {
    guard Athena.saved == nil, let url = connection.athenaURL, url.scheme == "https" || url.scheme == "http"
    else { return nil }
    return url
  }

  /// The person said yes to a link that signs in.
  func confirmSignIn() {
    guard let exportConnection = pendingSignIn else { return }
    pendingSignIn = nil
    importConnection(exportConnection)
  }

  private func importConnection(_ exportConnection: ExportConnection) {
    Toast(message: "Testing shared connection...").show()
    isImportingConnection = true
    Task {
      await validateAndImportConnection(exportConnection)
      isImportingConnection = false
    }
  }

  private func validateAndImportConnection(_ exportConnection: ExportConnection) async {
    // SIREN: a link without a sign-in only fills in the server; the person adds any headers it
    // needs and signs in there
    guard exportConnection.token != nil else {
      pendingExportConnection = exportConnection
      return
    }

    // SIREN: the link can carry the home address and a public one; sign in on whichever answers
    // from here, and keep the other as the alternative
    let addresses = [exportConnection.url, exportConnection.alternativeURL].compactMap { $0 }
    var reachable: URL?
    for address in addresses {
      if (try? await Audiobookshelf.shared.networkDiscovery.fetchServerStatus(
        serverURL: address,
        headers: exportConnection.headers
      )) != nil {
        reachable = address
        break
      }
    }
    guard let serverURL = reachable else {
      Toast(error: "Could not reach server with the shared URL and headers").show()
      return
    }

    guard let token = exportConnection.token else {
      pendingExportConnection = exportConnection
      return
    }

    do {
      let connectionID = try await Audiobookshelf.shared.authentication.loginWithJWT(
        serverURL: serverURL,
        token: token,
        customHeaders: exportConnection.headers,
        alias: exportConnection.alias
      )
      if let alternative = addresses.first(where: { $0 != serverURL }) {
        Audiobookshelf.shared.authentication.updateAlternativeURL(connectionID, url: alternative)
      }
      // SIREN: an invite brings the household's Athena along, unless this phone has one already
      if let athena = Self.newAthena(in: exportConnection) { Athena.save(athena) }
      // SIREN: and Book Requests, with the ReadMeABook account the admin made for them
      var savedRequests = true
      if let requests = exportConnection.requests, requests.url.scheme == "https" || requests.url.scheme == "http" {
        let account = RequestsAccount(
          url: requests.url,
          token: requests.token,
          headers: requests.headers ?? exportConnection.headers
        )
        do {
          try account.save(profileID: connectionID)
        } catch {
          savedRequests = false
          AppLogger.authentication.error("Couldn't save the Book Requests account: \(error.localizedDescription)")
        }
      }
      try? await Audiobookshelf.shared.switchToServer(connectionID)
      if savedRequests {
        Toast(success: "Connection imported successfully").show()
      } else {
        Toast(error: "Connection imported, but Book Requests couldn't be set up").show()  // SIREN
      }
    } catch {
      Toast(error: "Server reachable, but Audiobookshelf credentials failed").show()
      pendingExportConnection = exportConnection
    }
  }

  static func createConnectionDeepLink(
    from connection: Connection,
    includeToken: Bool = false,
    athenaURL: URL? = nil,
    requests: ExportConnection.RequestsInvite? = nil
  ) -> URL? {
    let encoder = JSONEncoder()
    guard
      var connection = ExportConnection(connection, includeToken: includeToken)
    else {
      return nil
    }
    connection.athenaURL = athenaURL
    connection.requests = requests
    guard
      let data = try? encoder.encode(connection),
      let base64 = data.base64EncodedString()
        .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
    else {
      return nil
    }

    return URL(string: "siren://connection/\(base64)")  // SIREN: Siren identifiers
  }

  static func decodeConnectionDeepLink(_ url: URL) -> ExportConnection? {
    guard url.scheme == "siren",  // SIREN: Siren identifiers
      let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
      components.host == "connection",
      let data = Data(base64Encoded: String(components.path.dropFirst()))
    else {
      return nil
    }

    return try? JSONDecoder().decode(ExportConnection.self, from: data)
  }
}

extension DeepLinkManager {
  public struct ExportConnection: Codable, Sendable, Equatable, Identifiable {
    public let url: URL
    /// The server's other address (home or public), so the link works in and out of the house.
    public let alternativeURL: URL?  // SIREN
    /// The household's Athena, for Picks for You; only invites carry it.
    public var athenaURL: URL?  // SIREN
    /// A ReadMeABook account made for this person, for Book Requests; only invites carry it.
    public var requests: RequestsInvite?  // SIREN

    public struct RequestsInvite: Codable, Sendable, Equatable {
      public let url: URL
      public let token: String
      /// Nil when they're the server's headers, which the invite carries already.
      public let headers: [String: String]?
    }
    public let token: String?
    public let headers: [String: String]
    public let alias: String?

    public var id: URL { url }

    init?(_ connection: Connection, includeToken: Bool = false) {
      url = connection.serverURL
      alternativeURL = connection.alternativeURL
      // SIREN: custom headers are often proxy secrets, so they travel only with the credentials
      headers = includeToken ? connection.customHeaders : [:]
      alias = connection.alias

      if includeToken {
        switch connection.token {
        case .bearer(_, let refreshToken, _, _):
          token = refreshToken
        case .apiKey(let key):
          token = key
        case .legacy:
          return nil
        }
      } else {
        token = nil
      }
    }
  }
}

struct DeepLinkHandlerModifier: ViewModifier {
  @ObservedObject private var deepLinkManager = DeepLinkManager.shared

  func body(content: Content) -> some View {
    content
      .onOpenURL { url in
        DeepLinkManager.shared.handleDeepLink(url)
      }
      .sheet(item: $deepLinkManager.pendingExportConnection) { exportConnection in
        ServerListPage(model: ServerListModel(pendingExportConnection: exportConnection))
      }
      // SIREN: confirm before a link signs in
      .alert(
        "Sign In from This Link?",
        isPresented: Binding(
          get: { deepLinkManager.pendingSignIn != nil },
          set: { if !$0 { deepLinkManager.pendingSignIn = nil } }
        ),
        presenting: deepLinkManager.pendingSignIn
      ) { _ in
        Button("Sign In") { deepLinkManager.confirmSignIn() }
        Button("Cancel", role: .cancel) { deepLinkManager.pendingSignIn = nil }
      } message: { connection in
        let server = connection.url.host() ?? connection.url.absoluteString
        if let athena = DeepLinkManager.newAthena(in: connection) {
          Text(
            "This link signs Siren in to \(server) and switches to that sign-in. It also adds Athena at \(athena.host() ?? athena.absoluteString) for book picks. Siren asks before it shares anything with Athena. Only continue if you know who sent it."
          )
        } else {
          Text(
            "This link signs Siren in to \(server) and switches to that sign-in. Only continue if you know who sent it."
          )
        }
      }
  }
}

extension View {
  func handleDeepLinks() -> some View {
    modifier(DeepLinkHandlerModifier())
  }
}
