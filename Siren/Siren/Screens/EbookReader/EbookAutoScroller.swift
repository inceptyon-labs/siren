import UIKit
import WebKit

/// Scrolls the web view on screen at the speed set in the reader's preferences.
final class EbookAutoScroller {
  var isPaused = false
  private(set) weak var currentScrollView: UIScrollView?
  private var task: Task<Void, Never>?

  func start(in view: UIView, preferences: EbookReaderPreferences) {
    stop()
    updateCurrentScrollView(in: view)
    task = Task { [weak self] in
      while !Task.isCancelled {
        guard let self else { return }
        let speed = preferences.autoScrollSpeed
        let targetDelta = CGFloat(speed * 20) * 0.016
        let delta = max(targetDelta, 0.25)
        let sleepMs = Int(delta / max(CGFloat(speed * 20), 0.001) * 1000)
        try? await Task.sleep(for: .milliseconds(max(sleepMs, 16)))
        if Task.isCancelled { break }
        if let scrollView = currentScrollView {
          let maxOffset = scrollView.contentSize.height - scrollView.frame.size.height + scrollView.contentInset.bottom
          guard scrollView.contentOffset.y < maxOffset else { continue }
          scrollView.contentOffset.y = min(
            scrollView.contentOffset.y + delta,
            maxOffset
          )
        }
      }
    }
  }

  func stop() {
    task?.cancel()
    task = nil
  }

  func updateCurrentScrollView(in view: UIView) {
    var best: (WKWebView, CGFloat)?
    let mid = view.window?.bounds.midX ?? 0
    findWebViews(in: view) { wv in
      let dist = abs(wv.convert(wv.bounds, to: wv.window).midX - mid)
      if best == nil || dist < best!.1 { best = (wv, dist) }
    }
    currentScrollView = best?.0.scrollView
  }

  private func findWebViews(in view: UIView, _ collect: (WKWebView) -> Void) {
    if let wv = view as? WKWebView { collect(wv) }
    for sub in view.subviews { findWebViews(in: sub, collect) }
  }
}
