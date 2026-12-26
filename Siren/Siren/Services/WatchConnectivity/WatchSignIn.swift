import API
import Foundation
import Models

/// The sign-in that everything the Watch sends or asks for is checked against.
enum WatchSignIn {
  // SIREN: nil while the database isn't this sign-in's, as in the middle of a switch
  static var activeServerID: String? {
    let serverID = Audiobookshelf.shared.authentication.server?.id
    return serverID == ModelContextProvider.shared.activeServerID ? serverID : nil
  }

  // SIREN: Watch listening is saved only for the sign-in it belongs to. What isn't saved stays
  // unconfirmed, so the Watch keeps it and sends it again.
  static func belongsToActive(_ message: [String: Any]) -> Bool {
    WatchListening.belongs(message["serverID"] as? String, to: activeServerID)
  }
}
