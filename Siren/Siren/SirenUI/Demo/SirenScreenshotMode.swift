#if DEBUG
import API
import Logging
import SirenKit
import SwiftUI

/// DEBUG-only screenshot mode for the App Store set, run against the App Review demo server.
///
/// Driven by launch arguments, which land in UserDefaults' argument domain and are never stored:
///
/// | Argument | Effect |
/// | --- | --- |
/// | `-SirenScreenshotServer <url>` `-SirenScreenshotKey <api key>` | Signs in to that server with an Audiobookshelf API key, unless already signed in to it, and marks the tour seen |
/// | `-SirenScreenshotPro YES` | Siren Pro unlocked for this launch (not stored) |
/// | `-SirenScreenshotTab home\|library\|search` | Opens on that tab |
/// | `-SirenScreenshotBook <item id>` | Pushes that book's page onto the tab |
/// | `-SirenScreenshotPlayer <item id>` | Opens that book in the full player, paused where it was left |
/// | `-SirenScreenshotArt cover\|map\|voice` | Sets Settings › Progress Art › Player first (this one is stored) |
/// | `-SirenScreenshotSheet send\|car` | `send`: the book page raises its Send sheet; `car`: Car Mode over the player |
/// | `-SirenScreenshotSendTo <usernames>` | Comma-separated recipients to preselect in the Send sheet |
///
/// Nothing here exists in Release builds.
@MainActor
enum SirenScreenshotMode {
  private enum Key {
    static let server = "SirenScreenshotServer"
    static let apiKey = "SirenScreenshotKey"
    static let pro = "SirenScreenshotPro"
    static let tab = "SirenScreenshotTab"
    static let book = "SirenScreenshotBook"
    static let player = "SirenScreenshotPlayer"
    static let art = "SirenScreenshotArt"
    static let sheet = "SirenScreenshotSheet"
    static let sendTo = "SirenScreenshotSendTo"
  }

  enum Sheet: String { case send, car }

  private static var defaults: UserDefaults { .standard }

  private static func string(_ key: String) -> String? {
    defaults.string(forKey: key).flatMap { $0.isEmpty ? nil : $0 }
  }

  static let serverURL = string(Key.server).flatMap(URL.init(string:))
  static var isActive: Bool { serverURL != nil }

  static var unlocksPro: Bool { defaults.bool(forKey: Key.pro) }

  private static var tab: SirenTab? {
    switch string(Key.tab) {
    case "home": .home
    case "library": .library
    case "search": .search
    default: nil
    }
  }

  private static var bookID: String? { string(Key.book) }
  private static var playerID: String? { string(Key.player) }
  private static var sheet: Sheet? { string(Key.sheet).flatMap(Sheet.init(rawValue:)) }

  private static var art: PlayerArt? {
    switch string(Key.art) {
    case "cover": .cover
    case "map": .map
    case "voice": .voice
    default: nil
    }
  }

  private static var hasRouted = false
  private static var hasRaisedSend = false

  /// Signs in to the demo server and picks its library, before the app's own startup checks run.
  static func prepare() async {
    guard let serverURL, let apiKey = string(Key.apiKey) else { return }
    defaults.set(true, forKey: SirenSettings.tourSeen)
    if let art { defaults.set(art.rawValue, forKey: SirenSettings.playerArt) }

    let authentication = Audiobookshelf.shared.authentication
    if let existing = authentication.servers.values.first(where: { matches($0.baseURL, serverURL) }) {
      if authentication.server?.id != existing.id {
        try? await Audiobookshelf.shared.switchToServer(existing.id)
      }
    } else {
      do {
        let id = try await authentication.loginWithJWT(serverURL: serverURL, token: apiKey)
        try await Audiobookshelf.shared.switchToServer(id)
      } catch {
        AppLogger.general.error("Screenshot sign-in failed: \(error.localizedDescription)")
      }
    }
    await SirenProfiles.ensureLibrary()
  }

  /// Opens the requested tab, book and player once the app's root is on screen.
  static func route() async {
    guard isActive, !hasRouted else { return }
    hasRouted = true
    let router = SirenRouter.shared
    if let tab { router.tab = tab }
    if let bookID { router.push(NavigationDestination.book(id: bookID)) }
    if let playerID {
      await PlayerManager.shared.open(playerID)
      if sheet == .car, PlayerManager.shared.current != nil {
        SirenCarMode.shared.isPresented = true
      }
    }
  }

  /// True once, for the book page `-SirenScreenshotBook` opened, when `-SirenScreenshotSheet send`.
  static func raisesSend(bookID: String) -> Bool {
    guard sheet == .send, bookID == self.bookID, !hasRaisedSend else { return false }
    hasRaisedSend = true
    return true
  }

  /// The members `-SirenScreenshotSendTo` names, by ID.
  static func sendSelection(_ members: [HouseholdAdmin.Member]) -> Set<String> {
    let names = Set((string(Key.sendTo) ?? "").split(separator: ",").map(String.init))
    return Set(members.filter { names.contains($0.username) }.map(\.id))
  }

  private static func matches(_ a: URL, _ b: URL) -> Bool {
    a.host == b.host && a.port == b.port && a.scheme == b.scheme
  }
}

/// Holds the app's root back until the screenshot sign-in is done, then routes.
struct SirenScreenshotGate: ViewModifier {
  @State private var isReady = !SirenScreenshotMode.isActive

  func body(content: Content) -> some View {
    if isReady {
      content.task { await SirenScreenshotMode.route() }
    } else {
      SirenTheme.ground
        .ignoresSafeArea()
        .task {
          await SirenScreenshotMode.prepare()
          isReady = true
        }
    }
  }
}
#endif
