import SwiftUI

extension GeometryProxy {
  var leadingPanelWidth: CGFloat? {
    #if targetEnvironment(macCatalyst)
    return nil
    #else
    guard #available(iOS 27.1, *) else { return nil }
    // SIREN: the view must also reach past the fold. Beside it, a sheet's edge can overlap the region.
    let division = reservedRegions(kind: .division).first {
      $0.isActive && $0.frame.minX > 0 && $0.frame.maxX < size.width
    }
    return division?.frame.midX
    #endif
  }

  var topPanelHeight: CGFloat? {
    #if targetEnvironment(macCatalyst)
    return nil
    #else
    guard #available(iOS 27.1, *) else { return nil }
    // SIREN: as above.
    let division = reservedRegions(kind: .division).first {
      $0.isActive && $0.frame.minY > 0 && $0.frame.maxY < size.height
    }
    return division?.frame.minY
    #endif
  }
}
