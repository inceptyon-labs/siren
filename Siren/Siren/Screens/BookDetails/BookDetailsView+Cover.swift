import NukeUI
import SwiftUI

extension BookDetailsView {
  func cover(offset: CGFloat) -> some View {
    ParallaxHeader(coordinateSpace: CoordinateSpaces.scrollView) {
      Cover(
        model: Cover.Model(
          url: model.coverURL,
          title: model.title,
          author: model.authors.map(\.name).joined(separator: ", "),
          progress: model.progress.audio > 0 ? model.progress.audio : model.progress.ebook,
          downloadProgress: coverDownloadProgress
        ),
        style: .plain
      )
      .zoomTransitionSource(id: "cover", in: coverNamespace)
      .shadow(radius: 4)
      .frame(width: 250, height: 250)
      .offset(y: offset / 2 - 8)
      .onTapGesture {
        guard model.coverURL != nil else { return }
        isShowingFullScreenCover = true
      }
      .accessibilityElement(children: .ignore)  // SIREN
      .accessibilityLabel("Cover")  // SIREN
      .accessibilityAddTraits(model.coverURL != nil ? .isButton : [])  // SIREN
      .accessibilityAction { isShowingFullScreenCover = model.coverURL != nil }  // SIREN
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background {
        LazyImage(url: model.coverURL) { state in
          state.image?
            .resizable()
            .aspectRatio(contentMode: .fill)
            .blur(radius: 5)
            .opacity(0.3)
        }
      }
    }
  }

  func simpleCover(width: CGFloat, showsActionButtons: Bool) -> some View {
    VStack {
      Cover(
        model: Cover.Model(
          url: model.coverURL,
          title: model.title,
          author: model.authors.map(\.name).joined(separator: ", "),
          progress: model.progress.audio > 0 ? model.progress.audio : model.progress.ebook,
          downloadProgress: coverDownloadProgress
        ),
        style: .plain
      )
      .zoomTransitionSource(id: "cover", in: coverNamespace)
      .aspectRatio(1, contentMode: .fit)
      .frame(maxWidth: width * 2 / 3, maxHeight: width * 2 / 3)
      .shadow(radius: 4)
      .padding()
      .onTapGesture {
        guard model.coverURL != nil else { return }
        isShowingFullScreenCover = true
      }
      .accessibilityElement(children: .ignore)  // SIREN
      .accessibilityLabel("Cover")  // SIREN
      .accessibilityAddTraits(model.coverURL != nil ? .isButton : [])  // SIREN
      .accessibilityAction { isShowingFullScreenCover = model.coverURL != nil }  // SIREN

      if showsActionButtons {
        actionButtons
          .buttonStyle(.borderless)
          .frame(maxWidth: width * 2 / 3)
          .padding([.horizontal, .bottom])
      }
    }
    .frame(width: width)
    .frame(maxHeight: .infinity)
    .background {
      LazyImage(url: model.coverURL) { state in
        state.image?
          .resizable()
          .scaledToFill()
          .blur(radius: 5)
          .opacity(0.3)
      }
    }
    .ignoresSafeArea(edges: .vertical)
  }

  var coverDownloadProgress: Double? {
    if case .downloading(let progress) = model.downloadState {
      return progress
    }
    return nil
  }
}
