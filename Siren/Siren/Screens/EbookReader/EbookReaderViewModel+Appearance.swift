import Foundation
import Logging
import ReadiumNavigator
import ReadiumShared
import SwiftUI
import UIKit

extension EbookReaderViewModel {
  func applyPreferences(_ preferences: EbookReaderPreferences) {
    guard let epubNavigator = navigator as? EPUBNavigatorViewController else {
      AppLogger.viewModel.info("PDF navigator doesn't support preferences yet")
      return
    }

    epubNavigator.submitPreferences(epubPreferences(for: publication))
    backgroundColor = themeBackgroundColor
    textColor = themeTextColor
  }

  func epubPreferences(for publication: Publication?) -> EPUBPreferences {
    var prefs = preferences.toEPUBPreferences(colorScheme: systemColorScheme)
    if publication?.metadata.layout != .fixed {
      prefs.spread = .never
    }
    return prefs
  }

  private var systemColorScheme: ColorScheme {
    UITraitCollection.current.userInterfaceStyle == .dark ? .dark : .light
  }

  var themeBackgroundColor: SwiftUI.Color {
    guard let epubNavigator = navigator as? EPUBNavigatorViewController else { return .clear }
    return SwiftUI.Color(uiColor: epubNavigator.settings.effectiveBackgroundColor.uiColor)
  }

  var themeTextColor: SwiftUI.Color? {
    guard let epubNavigator = navigator as? EPUBNavigatorViewController else { return nil }
    let settings = epubNavigator.settings
    return SwiftUI.Color(uiColor: (settings.textColor ?? settings.theme.contentColor).uiColor)
  }

  func updateProgressHeaderInset() {
    let isVisible = chapterProgress != nil && preferences.showProgressHeader
    let bottomPadding = preferences.scroll ? 0 : ChapterProgressView.pagedBottomPadding
    let top = isVisible ? ChapterProgressView.topPadding + ChapterProgressView.height + bottomPadding : 0
    guard let readerViewController, readerViewController.additionalSafeAreaInsets.top != top else { return }
    readerViewController.additionalSafeAreaInsets.top = top
  }

  func updateMiniPlayerInset(hasPlayer: Bool = PlayerManager.shared.current != nil) {
    guard #available(iOS 26.0, *) else { return }
    let isVisible = hasPlayer && preferences.showMiniPlayer
    let bottom = isVisible ? EbookReaderView.miniPlayerHeight : 0
    guard let readerViewController, readerViewController.additionalSafeAreaInsets.bottom != bottom else { return }
    readerViewController.additionalSafeAreaInsets.bottom = bottom
  }
}
