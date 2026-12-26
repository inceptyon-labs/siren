import API
import SwiftUI

// MARK: - Episode

extension PodcastDetailsView.Model {
  struct Episode: Identifiable {
    let id: String
    let title: String
    let season: String?
    let episode: String?
    let publishedAt: Date?
    let duration: Double?
    let size: Int64?
    let description: String?
    var summary: String? = nil
    var isCompleted: Bool
    var progress: Double
    let chapters: [Chapter]
    var downloadState: DownloadManager.DownloadState
    var contextMenu: PodcastEpisodeContextMenu.Model?
    var apiEpisode: PodcastEpisode?

    var durationText: String? {
      guard let duration, duration > 0 else { return nil }
      return Duration.seconds(duration).formatted(
        .units(
          allowed: [.hours, .minutes],
          width: .narrow
        )
      )
    }
  }

  struct Chapter: Identifiable {
    let id: Int
    let start: Double
    let end: Double
    let title: String

    var durationText: String {
      Duration.seconds(end - start).formatted(
        .units(
          allowed: [.hours, .minutes, .seconds],
          width: .narrow
        )
      )
    }

    var startText: String {
      Duration.seconds(start).formatted(
        .units(
          allowed: [.hours, .minutes, .seconds],
          width: .narrow
        )
      )
    }
  }
}

// MARK: - Enums

extension PodcastDetailsView.Model {
  enum EpisodeFilter: String, CaseIterable {
    case all, incomplete, complete, inProgress

    var title: LocalizedStringResource {
      switch self {
      case .all: "All"
      case .incomplete: "Incomplete"
      case .complete: "Complete"
      case .inProgress: "In Progress"
      }
    }
  }

  enum EpisodeSort: String, CaseIterable {
    case pubDate, title, season, episode

    var title: LocalizedStringResource {
      switch self {
      case .pubDate: "Pub Date"
      case .title: "Title"
      case .season: "Season"
      case .episode: "Episode"
      }
    }

    func areInOrder(_ a: some EpisodeSortable, _ b: some EpisodeSortable, ascending: Bool) -> Bool {
      switch self {
      case .pubDate:
        let d0 = a.publishedAtDate ?? .distantPast
        let d1 = b.publishedAtDate ?? .distantPast
        return ascending ? d0 < d1 : d0 > d1
      case .title:
        let order = a.title.localizedCaseInsensitiveCompare(b.title)
        return ascending ? order == .orderedAscending : order == .orderedDescending
      case .season:
        let s0 = Int(a.season ?? "") ?? 0
        let s1 = Int(b.season ?? "") ?? 0
        if s0 != s1 { return ascending ? s0 < s1 : s0 > s1 }
        let e0 = Int(a.episode ?? "") ?? 0
        let e1 = Int(b.episode ?? "") ?? 0
        return ascending ? e0 < e1 : e0 > e1
      case .episode:
        let e0 = Int(a.episode ?? "") ?? 0
        let e1 = Int(b.episode ?? "") ?? 0
        return ascending ? e0 < e1 : e0 > e1
      }
    }
  }
}

protocol EpisodeSortable {
  var title: String { get }
  var season: String? { get }
  var episode: String? { get }
  var publishedAtDate: Date? { get }
}

extension PodcastDetailsView.Model.Episode: EpisodeSortable {
  var publishedAtDate: Date? { publishedAt }
}

extension PodcastEpisode: EpisodeSortable {
  var publishedAtDate: Date? {
    guard let publishedAt else { return nil }
    return Date(timeIntervalSince1970: TimeInterval(publishedAt) / 1000)
  }
}
