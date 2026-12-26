import Foundation
import Logging
import ReadiumNavigator
import ReadiumShared

extension EbookReaderViewModel {
  func setupChapters() async {
    guard let publication = publication else { return }

    if let toc = try? await publication.tableOfContents().get(), !toc.isEmpty {
      let chapterItems = flattenTOC(toc)

      let chaptersModel = EbookChapterPickerViewModel(chapters: chapterItems)
      chaptersModel.onChapterSelected = { [weak self] chapter in
        self?.navigateToChapter(chapter)
      }

      self.chapters = chaptersModel
      updateCurrentChapterIndex()
    }
  }

  private func flattenTOC(
    _ links: [ReadiumShared.Link],
    level: Int = 0
  ) -> [EbookChapterPickerSheet.Model.Chapter] {
    links.flatMap { link in
      let id = link.url().string
      let chapter = EbookChapterPickerSheet.Model.Chapter(
        id: id,
        title: link.title ?? "Untitled",
        link: link,
        level: level,
        pageNumber: pageNumber(forChapterID: id),
        resourceIndex: publicationIndex.readingOrderIndex(of: link.url())
      )
      return [chapter] + flattenTOC(link.children, level: level + 1)
    }
  }

  private func pageNumber(forChapterID id: String) -> Int? {
    guard !id.contains("#") else { return nil }
    return publicationIndex.firstPosition(in: id)
  }

  func updateCurrentChapterIndex() {
    guard let chapters, let navigator else { return }
    guard let current = navigator.currentLocation?.href,
      let currentResourceIndex = publicationIndex.readingOrderIndex(of: current)
    else { return }

    let index =
      chapters.chapters.lastIndex(where: { chapter in
        guard let chapterResourceIndex = chapter.resourceIndex else { return false }
        return chapterResourceIndex <= currentResourceIndex
      }) ?? 0
    chapters.currentIndex = index
  }

  private func navigateToChapter(_ chapter: EbookChapterPickerSheet.Model.Chapter) {
    guard let navigator else {
      AppLogger.viewModel.error("Navigator or publication not available")
      return
    }

    Task {
      AppLogger.viewModel.info("Navigating to chapter: \(chapter.title) - \(chapter.link.href)")
      await navigator.go(to: chapter.link)
    }
  }
}
