import Foundation
import Logging
import ReadiumNavigator
import ReadiumShared
import UIKit

extension EbookReaderViewModel {
  func openSearch() {
    guard let publication else { return }

    let searchViewModel = EbookSearchViewModel(publication: publication)

    searchViewModel.onResultSelected = { [weak self] locator, index in
      self?.navigateToSearchResult(locator: locator)
      self?.highlightSearchResult(locator: locator)
      self?.search = nil
    }

    searchViewModel.onDismissed = { [weak self] in
      self?.clearSearchHighlights()
      self?.search = nil
    }

    search = searchViewModel
  }

  private func navigateToSearchResult(locator: Locator) {
    guard let navigator else { return }

    Task {
      await navigator.go(to: locator, options: NavigatorGoOptions(animated: true))
      AppLogger.viewModel.info("Navigated to search result")
    }
  }

  private func highlightSearchResult(locator: Locator) {
    guard let decorableNavigator = navigator as? DecorableNavigator else {
      return
    }

    let decoration = Decoration(
      id: "selectedSearchResult",
      locator: locator,
      style: .highlight(tint: .yellow, isActive: false)
    )

    decorableNavigator.apply(decorations: [decoration], in: "search")
    AppLogger.viewModel.info("Applied search result highlight")
  }

  private func clearSearchHighlights() {
    guard let decorableNavigator = navigator as? DecorableNavigator else {
      return
    }

    decorableNavigator.apply(decorations: [], in: "search")
    AppLogger.viewModel.info("Cleared search highlights")
  }
}
