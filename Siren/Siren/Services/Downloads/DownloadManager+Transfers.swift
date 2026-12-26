import API
import Foundation
import Logging
import Models

extension DownloadManager {
  private static let maxRetryAttempts = 3

  func startTasks(for files: [DownloadFile], of download: ActiveDownload) {
    AppLogger.download.info("Starting \(files.count) download task(s) for book: \(download.itemID)")
    for file in files {
      let task = makeTask(for: file, priority: download.priority)
      download.files[file.relativePath]?.task = task
      task.resume()
    }
  }

  private func makeTask(
    for file: DownloadFile,
    priority: Float,
    resumeData: Data? = nil
  ) -> URLSessionDownloadTask {
    let task: URLSessionDownloadTask
    if let resumeData {
      task = session.downloadTask(withResumeData: resumeData)
    } else {
      task = session.downloadTask(with: file.request)
    }
    task.taskDescription = file.relativePath
    task.countOfBytesClientExpectsToReceive = file.expectedSize > 0 ? file.expectedSize : 500_000_000
    task.priority = priority
    return task
  }

  func progressed(relativePath: String, bytesWritten: Int64) {
    guard let download = active, download.files[relativePath] != nil else { return }
    download.bytesWritten[relativePath] = bytesWritten

    guard download.isForActiveProfile else { return }  // SIREN
    guard Date().timeIntervalSince(lastProgressPublish) >= 0.1 else { return }
    lastProgressPublish = Date()
    downloadStates[download.itemID] = .downloading(progress: download.progress)
  }

  func fileFinished(relativePath: String, task: URLSessionDownloadTask) {
    DownloadRecords.registerDownloadedFile(relativePath: relativePath)

    guard let download = active, let file = download.files[relativePath], file.task === task else {
      if let itemID = DownloadStorage.itemID(fromRelativePath: relativePath) {
        refreshStateIfIdle(for: itemID)
      }
      return
    }

    download.files.removeValue(forKey: relativePath)
    download.bytesWritten.removeValue(forKey: relativePath)
    download.bytesCompleted += DownloadStorage.diskSize(of: file.destination)

    guard download.files.isEmpty else {
      guard download.isForActiveProfile else { return }  // SIREN
      downloadStates[download.itemID] = .downloading(progress: download.progress)
      return
    }

    finish(itemID: download.itemID, kind: download.kind)
  }

  private func refreshStateIfIdle(for id: String) {
    DownloadRecords.reapRequestIfSatisfied(for: id)
    guard active?.itemID != id else { return }
    downloadStates[id] = DownloadRecords.persistedState(for: id)
  }

  func fileFailed(
    relativePath: String,
    task: URLSessionTask,
    error: Error,
    resumeData: Data?,
    retryable: Bool = true
  ) {
    guard let download = active, var file = download.files[relativePath], file.task === task else {
      if let itemID = DownloadStorage.itemID(fromRelativePath: relativePath) {
        releaseOrphanedDownload(itemID: itemID)
      }
      return
    }

    let wasCancelled = (error as? URLError)?.code == .cancelled || error is CancellationError
    file.attempt += 1

    guard
      retryable,
      !wasCancelled,
      file.attempt < Self.maxRetryAttempts,
      DownloadStorage.hasEnoughSpace(for: download.totalBytes - download.bytesCompleted)
    else {
      fail(itemID: download.itemID, error: error)
      return
    }

    download.files[relativePath] = file
    retry(file, of: download, resumeData: resumeData)
  }

  private func retry(_ file: DownloadFile, of download: ActiveDownload, resumeData: Data?) {
    let relativePath = file.relativePath
    let delay = pow(2.0, Double(file.attempt))
    AppLogger.download.info(
      "Retry \(file.attempt)/\(Self.maxRetryAttempts - 1) in \(delay)s for \(relativePath)"
    )

    Task {
      try? await Task.sleep(for: .seconds(delay))
      var file = file
      if resumeData == nil, active === download, let url = file.request.url,
        let server = Audiobookshelf.shared.authentication.server,
        relativePath.hasPrefix(server.id + "/"),
        let credentials = try? await server.freshToken,
        Audiobookshelf.shared.authentication.server === server
      {
        file.request = DownloadPlanner.authorizedRequest(
          url: url,
          credentials: credentials,
          customHeaders: server.customHeaders
        )
      }
      guard active === download, download.files[relativePath] != nil else { return }
      let task = makeTask(for: file, priority: download.priority, resumeData: resumeData)
      download.files[relativePath]?.request = file.request
      download.files[relativePath]?.task = task
      task.resume()
    }
  }

  private func releaseOrphanedDownload(itemID: String) {
    guard active?.itemID != itemID else { return }
    AppLogger.download.info("Releasing stalled download from a previous session: \(itemID)")
    downloadStates[itemID] = DownloadRecords.persistedState(for: itemID)
  }
}
