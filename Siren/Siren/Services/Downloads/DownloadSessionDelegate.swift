import Foundation
import Logging

/// Hands the background session's events to `DownloadManager`, and stores each finished file.
final class DownloadSessionDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
  nonisolated func urlSession(
    _ session: URLSession,
    downloadTask: URLSessionDownloadTask,
    didWriteData bytesWritten: Int64,
    totalBytesWritten: Int64,
    totalBytesExpectedToWrite: Int64
  ) {
    guard let relativePath = downloadTask.taskDescription else { return }
    Task { @MainActor in
      DownloadManager.shared.progressed(
        relativePath: relativePath,
        bytesWritten: totalBytesWritten
      )
    }
  }

  nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    guard let error, let relativePath = task.taskDescription else { return }

    AppLogger.download.error("Download attempt failed: \(error.localizedDescription)")
    let resumeData = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data

    Task { @MainActor in
      DownloadManager.shared.fileFailed(
        relativePath: relativePath,
        task: task,
        error: error,
        resumeData: resumeData
      )
    }
  }

  nonisolated func urlSession(
    _ session: URLSession,
    downloadTask: URLSessionDownloadTask,
    didFinishDownloadingTo location: URL
  ) {
    guard let relativePath = downloadTask.taskDescription, !relativePath.contains("..") else {
      AppLogger.download.warning("Discarding download with no destination")
      try? FileManager.default.removeItem(at: location)
      return
    }

    if let httpResponse = downloadTask.response as? HTTPURLResponse,
      !(200...299).contains(httpResponse.statusCode) || httpResponse.mimeType?.lowercased() == "text/html"
    {
      try? FileManager.default.removeItem(at: location)

      let statusDescription =
        (200...299).contains(httpResponse.statusCode)
        ? String(localized: "Unexpected response from server")
        : HTTPURLResponse.localizedString(forStatusCode: httpResponse.statusCode).capitalized
      AppLogger.download.error("Download failed with HTTP \(httpResponse.statusCode): \(statusDescription)")

      let error = URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: statusDescription])
      let retryable = httpResponse.statusCode >= 500 || [401, 429].contains(httpResponse.statusCode)

      Task { @MainActor in
        DownloadManager.shared.fileFailed(
          relativePath: relativePath,
          task: downloadTask,
          error: error,
          resumeData: nil,
          retryable: retryable
        )
      }
      return
    }

    do {
      try store(location, at: relativePath)
    } catch {
      AppLogger.download.error("Failed to store \(relativePath): \(error.localizedDescription)")
      try? FileManager.default.removeItem(at: location)

      Task { @MainActor in
        DownloadManager.shared.fileFailed(
          relativePath: relativePath,
          task: downloadTask,
          error: error,
          resumeData: nil
        )
      }
      return
    }

    Task { @MainActor in
      DownloadManager.shared.fileFinished(relativePath: relativePath, task: downloadTask)
    }
  }

  private func store(_ location: URL, at relativePath: String) throws {
    let destination = DownloadStorage.appGroupContainer.appendingPathComponent(relativePath)

    try FileManager.default.createDirectory(
      at: destination.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    // SIREN: swap in one step, so a failed move leaves the old file
    if FileManager.default.fileExists(atPath: destination.path) {
      _ = try FileManager.default.replaceItemAt(destination, withItemAt: location)
    } else {
      try FileManager.default.moveItem(at: location, to: destination)
    }
  }

  nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
    Task { @MainActor in
      DownloadManager.shared.finishBackgroundEvents()
    }
  }
}
