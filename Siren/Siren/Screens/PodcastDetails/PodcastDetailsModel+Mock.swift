import Foundation

extension PodcastDetailsView.Model {
  static var mock: PodcastDetailsView.Model {
    PodcastDetailsView.Model(
      podcastID: "mock-podcast",
      title: "The Daily",
      author: "The New York Times",
      coverURL: URL(string: "https://m.media-amazon.com/images/I/51YHc7SK5HL._SL500_.jpg"),
      description:
        "This is what the news should sound like. The biggest stories of our time, told by the best journalists in the world.",
      genres: ["News", "Daily News"],
      tags: ["news", "daily"],
      isLoading: false,
      isExplicit: false,
      language: "English",
      podcastType: "episodic",
      durationText: "48hr 30min",
      episodeCount: 3,
      episodes: [
        Episode(
          id: "ep1",
          title: "The Sunday Read: 'The Untold Story'",
          season: "1",
          episode: "1",
          publishedAt: Date(),
          duration: 1800,
          size: nil,
          description: "A deep dive into an untold story.",
          isCompleted: true,
          progress: 1.0,
          chapters: [
            Chapter(id: 0, start: 0, end: 600, title: "Introduction"),
            Chapter(id: 1, start: 600, end: 1200, title: "The Discovery"),
            Chapter(id: 2, start: 1200, end: 1800, title: "Conclusion"),
          ],
          downloadState: .notDownloaded
        ),
        Episode(
          id: "ep2",
          title: "Breaking Down the Headlines",
          season: "1",
          episode: "2",
          publishedAt: Calendar.current.date(byAdding: .day, value: -1, to: Date()),
          duration: 2400,
          size: nil,
          description: "Today's top headlines explained.",
          isCompleted: false,
          progress: 0.45,
          chapters: [],
          downloadState: .downloading(progress: 0.45)
        ),
        Episode(
          id: "ep3",
          title: "A New Chapter",
          season: "1",
          episode: "3",
          publishedAt: Calendar.current.date(byAdding: .day, value: -2, to: Date()),
          duration: 3600,
          size: nil,
          description: nil,
          isCompleted: false,
          progress: 0,
          chapters: [],
          downloadState: .downloaded
        ),
      ]
    )
  }
}
