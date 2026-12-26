import Foundation
import Models
import ReadiumNavigator
import ReadiumShared

extension EbookReaderViewModel {
  var editingActions: [EditingAction] {
    guard #available(iOS 26.0, *), let bookID,
      let localBook = try? LocalBook.fetch(bookID: bookID)
    else {
      return EditingAction.defaultActions
    }

    let context = BookSyncContext(localBook: localBook)
    guard context.isDownloaded, context.hasEbook else { return EditingAction.defaultActions }

    let playFromHere = EditingAction(
      title: String(localized: "Play From Here"),
      action: #selector(EPUBNavigatorViewController.playFromHere(_:))
    )
    return EditingAction.defaultActions + [playFromHere]
  }

  func playFromHere() {
    guard let selectable = navigator as? SelectableNavigator,
      let locator = selectable.currentSelection?.locator,
      let bookID,
      let localBook = try? LocalBook.fetch(bookID: bookID)
    else {
      return
    }

    selectable.clearSelection()

    let context = BookSyncContext(localBook: localBook, ebookLocation: try? locator.jsonString())
    let model = PositionSyncViewModel(context: context, playsFromHere: true)
    model.onFinished = { [weak self] in
      self?.positionSync = nil
    }
    positionSync = model
  }
}

extension EPUBNavigatorViewController {
  @objc func playFromHere(_ sender: Any?) {
    (delegate as? EbookReaderViewModel)?.playFromHere()
  }
}
