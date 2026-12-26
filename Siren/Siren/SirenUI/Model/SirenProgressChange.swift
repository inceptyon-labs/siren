import Foundation

/// Marking books as finished or resetting their progress, from one book's menu or for a whole list.
enum SirenProgressChange {
  case finish
  case reset

  /// Sends one request per book, then shows a single message if any of them failed.
  func apply(to menus: [BookCardContextMenu.Model]) async {
    let requests = menus.map { menu in
      Task { await menu.apply(self) }
    }
    var failed = 0
    for request in requests {
      if await !request.value { failed += 1 }
    }
    guard failed > 0 else { return }
    Toast(error: message(failed: failed, total: menus.count)).show()
  }

  /// A finished mark stays on the device and is sent later; a failed reset changes nothing.
  private func message(failed: Int, total: Int) -> LocalizedStringResource {
    switch self {
    case .finish where total == 1:
      "Marked as finished on this device. Siren couldn't update the server and will try again later."
    case .finish:
      "Marked as finished on this device. Siren couldn't update the server for \(failed) of \(total) books and will try again later."
    case .reset where total == 1:
      "Couldn't reset the book's progress."
    case .reset:
      "Couldn't reset progress for \(failed) of \(total) books."
    }
  }
}
