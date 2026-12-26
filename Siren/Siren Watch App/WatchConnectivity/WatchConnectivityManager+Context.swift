import API
import Foundation
import Nuke
import WatchConnectivity

/// Takes in what the iPhone says: its server connection, positions, lists and what it's playing.
extension WatchConnectivityManager {
  func handleContext(_ context: [String: Any]) {
    pruneSyncedLocalSessions(context)
    handleConnection(context["connection"] as? Data)  // SIREN: first, so the positions below are its own

    hasCurrentBook = context["hasCurrentBook"] as? Bool ?? false
    playbackRate = context["playbackRate"] as? Float ?? 1.0
    complication.chapterProgress = context["chapterProgress"] as? Double
    complication.updateCurrentBook(context["currentBook"] as? [String: Any])
    complication.updatePhonePlayback(context["nowPlaying"] as? [String: Any])

    let continueListeningData = context["continueListening"] as? [[String: Any]] ?? []
    handleContinueListening(continueListeningData)

    let progressData = context["progress"] as? [String: Double] ?? [:]
    let updatedAtData = context["progressUpdatedAt"] as? [String: Double] ?? [:]
    handleProgress(progressData, updatedAt: updatedAtData)

    let homeSectionsData = context["homeSections"] as? [[String: Any]] ?? []
    homeSections = homeSectionsData.compactMap { dict in
      guard let id = dict["id"] as? String,
        let name = dict["name"] as? String,
        let count = dict["count"] as? Int
      else { return nil }
      return WatchHomeSection(id: id, name: name, count: count)
    }

    if let forward = context["skipForwardInterval"] as? Double {
      skipForwardInterval = forward
    }

    if let backward = context["skipBackwardInterval"] as? Double {
      skipBackwardInterval = backward
    }
  }

  private func handleConnection(_ data: Data?) {
    let authentication = Audiobookshelf.shared.authentication

    guard let data, let connection = try? JSONDecoder().decode(Connection.self, from: data) else {
      connectionData = nil
      if let serverID = authentication.server?.id {
        authentication.removeServer(serverID)
        ImagePipeline.shared = .watch(customHeaders: nil)
      }
      return
    }

    guard data != connectionData else { return }
    connectionData = data
    if let current = authentication.server, current.id != connection.id {
      authentication.removeServer(current.id)
    }
    authentication.restoreConnection(connection)
    ImagePipeline.shared = .watch(
      customHeaders: connection.customHeaders,
      hosts: ServerScopedDataLoader.hosts(of: [connection.serverURL, connection.alternativeURL])
    )
    positions.rememberAddresses()  // SIREN
    switchSignIn(to: connection.id)  // SIREN
  }

  private func handleContinueListening(_ data: [[String: Any]]) {
    let books = data.compactMap { dict -> WatchBook? in
      let currentTime = positions.progress[dict["id"] as? String ?? ""] ?? 0
      return WatchBook(dictionary: dict, currentTime: currentTime)
    }

    continueListeningBooks = books
    persistBooks(books)
    updateComplication()
  }

  private func handleProgress(_ data: [String: Double], updatedAt: [String: Double]) {
    var updatedBooks = continueListeningBooks

    for (bookID, currentTime) in data {
      guard positions.accept(currentTime, updatedAt: updatedAt[bookID], for: bookID) else { continue }

      if let index = updatedBooks.firstIndex(where: { $0.id == bookID }) {
        updatedBooks[index].currentTime = currentTime
      }

      LocalBookStorage.shared.updateProgress(for: bookID, currentTime: currentTime)
    }

    continueListeningBooks = updatedBooks
    persistBooks(continueListeningBooks)
    updateComplication()
  }

  func handleComplicationUpdate(_ userInfo: [String: Any]) {
    // SIREN: sent before a profile switch and delivered after it
    guard WatchListening.belongs(userInfo["serverID"] as? String, to: positions.signInID) else { return }

    if let rate = userInfo["playbackRate"] as? Float {
      playbackRate = rate
    }
    if complication.updatePhonePlayback(userInfo["nowPlaying"] as? [String: Any]) {
      complication.updateCurrentBook(userInfo["currentBook"] as? [String: Any])
    }
    handleProgress(
      userInfo["progress"] as? [String: Double] ?? [:],
      updatedAt: userInfo["progressUpdatedAt"] as? [String: Double] ?? [:]
    )
  }

  private func switchSignIn(to serverID: String) {
    guard positions.switchSignIn(to: serverID) else { return }

    // A paused player is at the previous profile's place. One that's playing goes on for that profile.
    if !PlayerManager.shared.isPlayingOnWatch {
      PlayerManager.shared.clearCurrent()
    }

    // The iPhone turned this profile's listening away while another was active.
    flushLocalSessions()
  }
}
