import API
import Combine
import Models
import SwiftUI

extension BookDetailsView {
  @Observable
  class Model: ObservableObject {
    struct Flags: OptionSet {
      let rawValue: Int

      static let explicit = Flags(rawValue: 1 << 0)
      static let abridged = Flags(rawValue: 1 << 1)
    }

    struct Actions: OptionSet {
      let rawValue: Int

      static let addToCollection = Actions(rawValue: 1 << 0)
      static let viewBookmarks = Actions(rawValue: 1 << 1)
      static let addToQueue = Actions(rawValue: 1 << 2)
      static let removeFromQueue = Actions(rawValue: 1 << 3)
      static let markAsFinished = Actions(rawValue: 1 << 4)
      static let resetProgress = Actions(rawValue: 1 << 5)
      static let writeNFCTag = Actions(rawValue: 1 << 6)
      static let sendToEbook = Actions(rawValue: 1 << 8)
      static let downloadToWatch = Actions(rawValue: 1 << 9)
    }

    let bookID: String
    var libraryID: String?
    var title: String
    var subtitle: String?
    var authors: [Author]
    var narrators: [String]
    var series: [Series]
    var coverURL: URL?
    var progress: (audio: Double, ebook: Double)
    var downloadState: DownloadManager.DownloadState
    var isLoading: Bool
    var isPlaying: Bool
    var shareItems: [BookShareItem] = []
    var shareCoverImage: Image? { nil }
    var flags: Flags
    var error: String?
    var genres: [String]?
    var tags: [String]?
    var asin: String?  // SIREN: Audible ratings
    var description: String?
    var actions: Actions
    var bookmarks: BookmarkViewerSheet.Model?
    var ereaderDevices: [String]
    var ebookReader: EbookReaderView.Model?
    var isPreparingNarration = false

    var tabs: [ContentTab]
    var metadata: MetadataSection.Model
    var progressCard: ProgressCard.Model?

    func onAppear() {}
    func onPlayTapped() {}
    func onReadTapped() {}
    func onDownloadTapped() {}
    func onMarkFinishedTapped() {}
    func onResetProgressTapped() {}
    func onWriteTagTapped() {}
    func onSendToEbookTapped(_ device: String) {}
    func onAddToQueueTapped() {}
    func onRemoveFromQueueTapped() {}
    func onDownloadToWatchTapped() {}

    init(
      bookID: String,
      libraryID: String? = nil,
      title: String = "",
      subtitle: String? = nil,
      authors: [Author] = [],
      narrators: [String] = [],
      series: [Series] = [],
      coverURL: URL? = nil,
      progress: (audio: Double, ebook: Double) = (0, 0),
      downloadState: DownloadManager.DownloadState = .downloaded,
      isLoading: Bool = true,
      isCurrentlyPlaying: Bool = false,
      flags: Flags = [],
      error: String? = nil,
      genres: [String]? = nil,
      tags: [String]? = nil,
      description: String? = nil,
      actions: Actions = [],
      bookmarks: BookmarkViewerSheet.Model? = nil,
      ereaderDevices: [String] = [],
      ebookReader: EbookReaderView.Model? = nil,
      tabs: [ContentTab],
      metadata: MetadataSection.Model = .init(),
      progressCard: ProgressCard.Model? = nil
    ) {
      self.bookID = bookID
      self.libraryID = libraryID
      self.title = title
      self.subtitle = subtitle
      self.authors = authors
      self.narrators = narrators
      self.series = series
      self.coverURL = coverURL
      self.progress = progress
      self.downloadState = downloadState
      self.isLoading = isLoading
      self.isPlaying = isCurrentlyPlaying
      self.flags = flags
      self.error = error
      self.genres = genres
      self.tags = tags
      self.description = description
      self.actions = actions
      self.bookmarks = bookmarks
      self.ereaderDevices = ereaderDevices
      self.ebookReader = ebookReader
      self.tabs = tabs
      self.metadata = metadata
      self.progressCard = progressCard
    }
  }
}

extension BookDetailsView.Model {
  enum ContentTab {
    case chapters(ChaptersContent.Model)
    case tracks(TracksContent.Model)
    case ebooks(EbooksContent.Model)
    case sessions(SessionsContent.Model)

    var title: LocalizedStringResource {
      switch self {
      case .chapters: "Chapters"
      case .tracks: "Tracks"
      case .ebooks: "eBooks"
      case .sessions: "Sessions"
      }
    }
  }

  struct Author {
    let id: String
    let name: String
  }

  struct Series {
    let id: String
    let name: String
    let sequence: String
  }
}

extension BookDetailsView.Model {
  static var mock: BookDetailsView.Model {
    let chapters: [ChaptersContent.Chapter] = [
      .init(id: 1, start: 0, end: 1000, title: "001", status: .completed),
      .init(id: 2, start: 1001, end: 2000, title: "002", status: .completed),
      .init(id: 3, start: 2001, end: 3000, title: "003", status: .current),
      .init(id: 4, start: 3001, end: 4000, title: "004", status: .remaining),
      .init(id: 5, start: 4001, end: 5000, title: "005", status: .remaining),
      .init(id: 6, start: 5001, end: 6000, title: "006", status: .remaining),
    ]

    let tracks: [Track] = [
      .init(
        index: 1,
        startOffset: 0,
        duration: 45000,
        filename: "The Lord of the Rings.m4b",
        size: 552_003_086,
        bitRate: 128000,
        codec: "aac"
      )
    ]

    return BookDetailsView.Model(
      bookID: "mock-id",
      title: "The Lord of the Rings",
      authors: [
        Author(id: "author-1", name: "J.R.R. Tolkien")
      ],
      narrators: ["Rob Inglis"],
      series: [
        Series(id: "series-1", name: "The Lord of the Rings", sequence: "1")
      ],
      coverURL: URL(string: "https://m.media-amazon.com/images/I/51YHc7SK5HL._SL500_.jpg"),
      progress: (0.45, 0),
      downloadState: .downloaded,
      isLoading: false,
      flags: [.explicit],
      description:
        "As the Colony continues to develop and thrive, there's too much to do! Territory to seize, nests to build, Champions to train! Anthony will have his mandibles full trying to teach his new protege Brilliant while trying to keep a war from breaking out with the ka'armodo. However, when the Mother Tree comes looking for his help against a particular breed of monster, there is no way he can refuse. After all, no ant can resist a fight against their ancient nemesis... the Termite! Book 7 of the hit monster-evolution LitRPG series with nearly 30 Million views on Royal Road. Grab your copy today!",
      tabs: [
        .chapters(ChaptersContent.Model(chapters: chapters)),
        .tracks(TracksContent.Model(tracks: tracks)),
      ],
      metadata: .init(
        durationText: "12hr 30min",
        hasAudio: true
      ),
      progressCard: .init(
        progress: 0.45,
        timeRemaining: 24720,
        startedAt: Calendar.current.date(byAdding: .day, value: -10, to: Date())!
      )
    )
  }
}
