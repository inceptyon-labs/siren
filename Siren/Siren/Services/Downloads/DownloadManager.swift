import API
import Combine
import Foundation
import Logging
import Models
import Network
import Pulse
import UIKit

/// Downloads the queued requests one item at a time, and publishes how each one stands.
final class DownloadManager: NSObject, ObservableObject {
  static let shared = DownloadManager()

  nonisolated static let sessionIdentifier = "com.inceptyon.siren.download"  // SIREN: Siren identifiers

  enum DownloadState: Equatable {
    case notDownloaded
    case downloading(progress: Double)
    case downloaded

    var progress: Double? {
      if case .downloading(let progress) = self { return progress }
      return nil
    }
  }

  private(set) var active: ActiveDownload?
  private var isPreparing = false
  var lastProgressPublish = Date.distantPast

  @Published var downloadStates: [String: DownloadState] = [:]

  private var backgroundCompletionHandler: (() -> Void)?
  private var cancellables: Set<AnyCancellable> = []

  private let sessionDelegate = DownloadSessionDelegate()

  lazy var session: URLSession = {
    let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
    config.timeoutIntervalForRequest = 300
    config.sessionSendsLaunchEvents = true
    config.isDiscretionary = false
    config.httpMaximumConnectionsPerHost = 4
    return URLSession(
      configuration: config,
      delegate: URLSessionProxyDelegate(delegate: sessionDelegate),
      delegateQueue: nil
    )
  }()

  func reattachInFlightDownloads() async {
    guard active == nil else { return }

    let tasks = await session.allTasks.compactMap { $0 as? URLSessionDownloadTask }

    guard active == nil, !isPreparing else { return }

    let candidates = groupByRequest(tasks)

    guard let candidate = candidates.min(by: { $0.request < $1.request }) else { return }

    for other in candidates where other.request.itemID != candidate.request.itemID {
      AppLogger.download.info("Cancelling untracked in-flight tasks for \(other.request.itemID)")
      for task in other.tasks {
        task.cancel()
      }
    }

    reattach(candidate.tasks, to: candidate.request)
  }

  /// Cancels the tasks whose request is gone.
  private func groupByRequest(
    _ tasks: [URLSessionDownloadTask]
  ) -> [(request: DownloadRequest, tasks: [URLSessionDownloadTask])] {
    var byItem: [String: [URLSessionDownloadTask]] = [:]
    for task in tasks {
      guard
        let path = task.taskDescription,
        let itemID = DownloadStorage.itemID(fromRelativePath: path)
      else { continue }
      byItem[itemID, default: []].append(task)
    }

    var candidates: [(request: DownloadRequest, tasks: [URLSessionDownloadTask])] = []
    for (itemID, itemTasks) in byItem {
      guard let request = try? DownloadRequest.fetch(itemID: itemID) else {
        AppLogger.download.info("Cancelling in-flight tasks with no request: \(itemID)")
        for task in itemTasks {
          task.cancel()
        }
        continue
      }
      candidates.append((request, itemTasks))
    }
    return candidates
  }

  private func reattach(_ tasks: [URLSessionDownloadTask], to request: DownloadRequest) {
    let itemID = request.itemID

    var files: [String: DownloadFile] = [:]
    var bytesWritten: [String: Int64] = [:]
    for task in tasks {
      guard let path = task.taskDescription, let originalRequest = task.originalRequest else { continue }
      files[path] = DownloadFile(
        request: originalRequest,
        expectedSize: task.countOfBytesExpectedToReceive,
        relativePath: path,
        destination: DownloadStorage.appGroupContainer.appendingPathComponent(path),
        task: task
      )
      bytesWritten[path] = task.countOfBytesReceived
    }

    guard !files.isEmpty else { return }

    let download = ActiveDownload(
      itemID: itemID,
      kind: request.kind,
      podcastID: request.podcastID,
      priority: URLSessionTask.defaultPriority,
      files: files,
      bytesCompleted: DownloadStorage.downloadedBytes(itemID: itemID, kind: request.kind, podcastID: request.podcastID),
      totalBytes: request.size
    )
    download.bytesWritten = bytesWritten
    active = download
    downloadStates[itemID] = .downloading(progress: download.progress)

    AppLogger.download.info("Reattached \(files.count) in-flight file(s) for \(itemID)")
  }

  override init() {
    super.init()
    updateDownloadStates()

    NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
      .sink { [weak self] _ in self?.resumeOutstandingRequests() }
      .store(in: &cancellables)

    NotificationCenter.default.publisher(for: NetworkMonitor.didChange)
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in self?.resumeOutstandingRequests() }
      .store(in: &cancellables)
  }

  func resumeOutstandingRequests() {
    guard Audiobookshelf.shared.libraries.current != nil else { return }
    guard let interfaceType = NetworkMonitor.shared.interfaceType,
      [.wifi, .wiredEthernet].contains(interfaceType)
    else { return }
    startNextIfIdle()
  }

  func updateDownloadStates() {
    guard Audiobookshelf.shared.libraries.current != nil else { return }

    // SIREN: reads each table once and publishes once, only when something changed
    let queued = Set(((try? DownloadRequest.fetchAll()) ?? []).filter { !$0.hasFailed }.map(\.itemID))
    let books = ((try? LocalBook.fetchAll()) ?? []).map { ($0.bookID, $0.isDownloaded) }
    let episodes = ((try? LocalEpisode.fetchAll()) ?? []).map { ($0.episodeID, $0.isDownloaded) }

    var states = downloadStates
    for (id, isDownloaded) in books + episodes {
      if case .downloading = states[id] { continue }
      states[id] = isDownloaded ? .downloaded : queued.contains(id) ? .downloading(progress: 0) : .notDownloaded
    }
    // A queued item has no book or episode row until its turn comes.
    for id in queued where states[id] == nil {
      states[id] = .downloading(progress: 0)
    }

    if states != downloadStates { downloadStates = states }
  }

  // SIREN: downloads belong to one profile, but item ids are the same for every profile on a server
  func reloadStatesAfterSwitch() {
    downloadStates = [:]
    updateDownloadStates()
    resumeOutstandingRequests()
  }

  func isDownloading(for bookID: String) -> Bool {
    active?.itemID == bookID && active?.isForActiveProfile == true  // SIREN
  }

  func startDownload(_ book: Book, kind: DownloadRequest.Kind = .book) {
    enqueue(
      itemID: book.id,
      kind: kind,
      title: book.title,
      coverURL: book.coverURL(),
      duration: book.duration,
      size: book.size ?? 0
    )
  }

  func startDownload(_ book: LocalBook, kind: DownloadRequest.Kind = .book) {
    enqueue(
      itemID: book.bookID,
      kind: kind,
      title: book.title,
      coverURL: book.coverURL(),
      duration: book.duration,
      size: book.tracks.reduce(0) { $0 + ($1.size ?? 0) }
    )
  }

  func startDownload(_ episode: PodcastEpisode, podcastID: String, coverURL: URL?) {
    enqueue(
      itemID: episode.id,
      kind: .episode,
      podcastID: podcastID,
      title: episode.title,
      coverURL: coverURL,
      duration: episode.duration ?? 0,
      size: episode.size ?? 0
    )
  }

  func startDownload(_ episode: LocalEpisode) {
    guard let podcastID = episode.podcast?.podcastID else { return }
    enqueue(
      itemID: episode.episodeID,
      kind: .episode,
      podcastID: podcastID,
      title: episode.title,
      coverURL: episode.coverURL(),
      duration: episode.duration,
      size: episode.track?.size ?? 0
    )
  }

  func resumeDownload(_ request: DownloadRequest) {
    enqueue(
      itemID: request.itemID,
      kind: request.kind,
      podcastID: request.podcastID,
      title: request.title,
      coverURL: request.coverURL,
      duration: request.duration,
      size: request.size
    )
  }

  private func enqueue(
    itemID: String,
    kind: DownloadRequest.Kind,
    podcastID: String? = nil,
    title: String,
    coverURL: URL?,
    duration: TimeInterval,
    size: Int64
  ) {
    if kind == .episode, podcastID == nil { return }

    // SIREN: an id that isn't a plain name (a slash, `..`) can only come from a broken or hostile
    // server; its files would never land where the app looks for them.
    guard itemID.isSafePathComponent, podcastID?.isSafePathComponent ?? true else {
      AppLogger.download.error("Refusing download with an unusable item id")
      Toast(error: "This item can't be downloaded").show()
      return
    }

    var kind = kind
    if let existing = try? DownloadRequest.fetch(itemID: itemID), existing.kind != kind {
      kind = .book
      existing.kind = .book
      logFailedSave(to: AppLogger.download) { try existing.save() }  // SIREN
    }

    guard !isDownloading(for: itemID) else { return }  // SIREN: another profile's download doesn't count

    if kind != .ebook, downloadStates[itemID] == .downloaded {
      DownloadRecords.reapRequestIfSatisfied(for: itemID)
      return
    }

    if kind != .ebook, !DownloadStorage.hasEnoughSpace(for: size) {
      AppLogger.download.error("Not enough storage for book: \(itemID)")
      Toast(error: "Not enough storage on device").show()
      return
    }

    AppLogger.download.info("Queueing \(kind.rawValue) download for book: \(itemID)")

    let newRequest = DownloadRequest(  // SIREN: named, so a failed save is logged
      itemID: itemID,
      kind: kind,
      podcastID: podcastID,
      title: title,
      coverURL: coverURL,
      duration: duration,
      size: size
    )
    logFailedSave(to: AppLogger.download) { try newRequest.save() }

    if let request = try? DownloadRequest.fetch(itemID: itemID), request.hasFailed {
      request.failureCount = 0
      try? request.save()
    }

    downloadStates[itemID] = .downloading(progress: 0)

    startNextIfIdle()
  }

  private func startNextIfIdle() {
    guard active == nil, !isPreparing else { return }

    let requests = (try? DownloadRequest.fetchAll()) ?? []
    let outstanding =
      requests
      .filter { !$0.hasFailed }
      .sorted()

    guard let request = outstanding.first else { return }

    let itemID = request.itemID
    let kind = request.kind
    let podcastID = request.podcastID

    isPreparing = true
    downloadStates[itemID] = .downloading(progress: 0)

    let serverID = Audiobookshelf.shared.authentication.server?.id  // SIREN
    Task {
      do {
        let started = try await prepare(itemID: itemID, kind: kind, podcastID: podcastID)
        if !started {
          finish(itemID: itemID, kind: kind)
        }
      } catch {
        isPreparing = false
        // SIREN: the profile changed meanwhile, so its request waits until it's back
        guard Audiobookshelf.shared.authentication.server?.id == serverID else { return startNextIfIdle() }
        AppLogger.download.error("Download failed for \(itemID): \(error.localizedDescription)")
        fail(itemID: itemID, error: error)
      }
    }
  }

  private func prepare(
    itemID: String,
    kind: DownloadRequest.Kind,
    podcastID: String?
  ) async throws -> Bool {
    let serverID = Audiobookshelf.shared.authentication.server?.id  // SIREN
    let plan: (files: [DownloadFile], totalBytes: Int64)
    switch kind {
    case .book, .ebook:
      plan = try await DownloadPlanner.planBook(itemID: itemID, kind: kind)
    case .episode:
      guard let podcastID else { throw URLError(.badURL) }
      plan = try await DownloadPlanner.planEpisode(episodeID: itemID, podcastID: podcastID)
    }

    guard await StorageManager.shared.canDownload(additionalBytes: plan.totalBytes) else {
      AppLogger.download.error("Storage limit reached for book: \(itemID)")
      Toast(error: "Storage limit reached").show()
      throw CancellationError()
    }
    try DownloadPlanner.checkActiveProfile(is: serverID)  // SIREN

    let request = try? DownloadRequest.fetch(itemID: itemID)

    guard request != nil else {
      AppLogger.download.info("Download cancelled while preparing: \(itemID)")
      throw CancellationError()
    }

    let (pending, bytesCompleted) = registerFilesAlreadyPresent(in: plan.files)

    guard !pending.isEmpty else {
      AppLogger.download.info("All files already present for book: \(itemID)")
      isPreparing = false
      return false
    }

    guard DownloadStorage.hasEnoughSpace(for: plan.totalBytes - bytesCompleted) else {
      AppLogger.download.error("Not enough storage for book: \(itemID)")
      Toast(error: "Not enough storage on device").show()
      request?.failureCount = DownloadRequest.maxFailures
      try? request?.save()
      throw CancellationError()
    }

    let isStreaming =
      PlayerManager.shared.current?.isPlaying == true
      && PlayerManager.shared.current?.downloadState == .notDownloaded
    let priority = isStreaming ? URLSessionTask.lowPriority : URLSessionTask.defaultPriority

    let download = ActiveDownload(
      itemID: itemID,
      kind: kind,
      podcastID: podcastID,
      priority: priority,
      files: Dictionary(pending.map { ($0.relativePath, $0) }, uniquingKeysWith: { first, _ in first }),
      bytesCompleted: bytesCompleted,
      totalBytes: plan.totalBytes
    )
    active = download
    isPreparing = false

    startTasks(for: pending, of: download)
    return true
  }

  private func registerFilesAlreadyPresent(
    in files: [DownloadFile]
  ) -> (pending: [DownloadFile], bytesCompleted: Int64) {
    var pending: [DownloadFile] = []
    var bytesCompleted: Int64 = 0
    for file in files {
      if file.expectedSize > 0, DownloadStorage.diskSize(of: file.destination) == file.expectedSize {
        DownloadRecords.registerDownloadedFile(relativePath: file.relativePath)
        bytesCompleted += file.expectedSize
      } else {
        pending.append(file)
      }
    }
    return (pending, bytesCompleted)
  }

  func finish(itemID: String, kind: DownloadRequest.Kind) {
    // SIREN: the files of a profile that's no longer active are picked up when it's back
    let isForActiveProfile = active?.isForActiveProfile ?? true
    active = nil
    guard isForActiveProfile else {
      startNextIfIdle()
      return
    }

    let request = try? DownloadRequest.fetch(itemID: itemID)
    let currentKind = request?.kind ?? kind

    if DownloadRecords.isRequestSatisfied(itemID: itemID, kind: currentKind) {
      DownloadRecords.stampDownloadDate(for: itemID)
      DownloadCovers.storeCover(itemID: itemID, fallbackURL: request?.coverURL)
      DownloadRecords.deleteRequest(for: itemID)
      Toast(success: "Download completed").show()
      AppLogger.download.info("Download completed for book: \(itemID)")

      NarrationImporter.shared.importIfNeeded(bookID: itemID)
    } else if let request, currentKind == kind {
      request.failureCount += 1
      try? request.save()
      AppLogger.download.error("Download incomplete for book: \(itemID)")
    }

    downloadStates[itemID] = DownloadRecords.persistedState(for: itemID)
    startNextIfIdle()
  }

  func fail(itemID: String, error: Error) {
    cancelActiveTasks(for: itemID)
    let isForActiveProfile = active?.isForActiveProfile ?? true  // SIREN
    active = nil

    let isOffline = !NetworkMonitor.shared.isConnected
    let wasCancelled = (error as? URLError)?.code == .cancelled || error is CancellationError

    if !isOffline {
      if isForActiveProfile, let request = try? DownloadRequest.fetch(itemID: itemID) {  // SIREN
        request.failureCount += 1
        try? request.save()
      }

      if !wasCancelled {
        Toast(error: "Download failed: \(error.localizedDescription)").show()
      }
    }

    downloadStates[itemID] = DownloadRecords.persistedState(for: itemID)

    guard !isOffline else {
      AppLogger.download.info("Offline, holding queue until connectivity returns")
      return
    }

    startNextIfIdle()
  }

  private func cancelActiveTasks(for itemID: String) {
    guard let download = active, download.itemID == itemID else { return }
    for file in download.files.values {
      file.task?.cancel()
    }
  }

  /// Stops the download that's running, whichever profile it's for.
  func stopActiveDownload() {
    guard let itemID = active?.itemID else { return }
    cancelActiveTasks(for: itemID)
    active = nil
  }

  /// Cancels the active profile's download. Another profile's download of the same item goes on.
  func cancelDownload(for bookID: String) {
    let request = try? DownloadRequest.fetch(itemID: bookID)
    let isActive = isDownloading(for: bookID)

    guard request != nil || isActive else { return }

    AppLogger.download.info("Cancelling download for book: \(bookID)")

    let kind = isActive ? active?.kind : request?.kind
    let podcastID = isActive ? active?.podcastID : request?.podcastID

    if isActive {
      stopActiveDownload()
    }

    DownloadRecords.deleteRequest(for: bookID)
    cancelSessionTasks(for: bookID)

    if let kind {
      cleanupPartialDownload(itemID: bookID, kind: kind, podcastID: podcastID)
    }

    downloadStates[bookID] = DownloadRecords.persistedState(for: bookID)
    startNextIfIdle()
  }

  private func cancelSessionTasks(for itemID: String) {
    guard let serverID = Audiobookshelf.shared.authentication.server?.id else { return }
    Task {
      for task in await session.allTasks {
        guard let path = task.taskDescription, path.hasPrefix(serverID + "/"),
          DownloadStorage.itemID(fromRelativePath: path) == itemID
        else { continue }
        task.cancel()
      }
    }
  }

  func handleBackgroundSessionEvents(identifier: String, completionHandler: @escaping () -> Void) {
    guard identifier == Self.sessionIdentifier else {
      completionHandler()
      return
    }

    backgroundCompletionHandler = completionHandler
    _ = session

    Task { await reattachInFlightDownloads() }
  }

  func finishBackgroundEvents() {
    backgroundCompletionHandler?()
    backgroundCompletionHandler = nil
  }
}
