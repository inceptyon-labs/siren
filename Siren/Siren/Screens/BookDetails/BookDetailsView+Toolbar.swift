import API
import SwiftUI

extension BookDetailsView {
  @ToolbarContentBuilder
  var toolbarItems: some ToolbarContent {
    if model.downloadState != .downloaded {
      ToolbarItem(placement: .topBarTrailing) {
        downloadButton
      }

      if #available(iOS 26.0, *) {
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
      }
    }

    ToolbarItem(placement: .topBarTrailing) {
      Menu {
        listActions
        downloadActions
        queueActions
        progressActions
        shareActions
        ereaderDevices
        nfcAction
      } label: {
        Label("More", systemImage: "ellipsis")
      }
      .tint(.primary)
    }
  }

  private var downloadButton: some View {
    Button {
      model.onDownloadTapped()
    } label: {
      switch model.downloadState {
      case .notDownloaded:
        Label("Download", systemImage: "arrow.down.circle")
      case .downloading:
        Label("Cancel", systemImage: "stop.circle")
      case .downloaded:
        EmptyView()
      }
    }
    .tint(.primary)
  }

  @ViewBuilder
  private var listActions: some View {
    if model.actions.contains(.addToCollection) {
      Button {
        collectionSelector = .collections
      } label: {
        Label("Add to Collection", systemImage: "square.stack.3d.up.fill")
      }
    }

    Button {
      collectionSelector = .playlists
    } label: {
      Label("Add to Playlist", systemImage: "text.badge.plus")
    }

    if model.actions.contains(.viewBookmarks) {
      Button {
        model.bookmarks?.isPresented = true
      } label: {
        Label("Your Bookmarks", systemImage: "bookmark.fill")
      }
    }
  }

  @ViewBuilder
  private var downloadActions: some View {
    if Audiobookshelf.shared.authentication.server?.permissions?.download == true {
      Button {
        model.onDownloadTapped()
      } label: {
        switch model.downloadState {
        case .downloading:
          Label("Cancel", systemImage: "stop.circle")
        case .downloaded:
          Label("Remove Download", systemImage: "trash")
        case .notDownloaded:
          Label("Download", systemImage: "arrow.down.circle")
        }
      }
    }

    if model.actions.contains(.downloadToWatch) {
      Button(action: model.onDownloadToWatchTapped) {
        Label("Download to Apple Watch", systemImage: "applewatch")
      }
    }
  }

  @ViewBuilder
  private var queueActions: some View {
    if model.actions.contains(.addToQueue) {
      Button(action: model.onAddToQueueTapped) {
        Label("Add to Queue", systemImage: "text.badge.plus")
      }
    } else if model.actions.contains(.removeFromQueue) {
      Button(action: model.onRemoveFromQueueTapped) {
        Label("Remove from Queue", systemImage: "text.badge.minus")
      }
    }
  }

  @ViewBuilder
  private var progressActions: some View {
    if model.actions.contains(.markAsFinished) {
      Button(action: model.onMarkFinishedTapped) {
        Label("Mark as Finished", systemImage: "checkmark.shield")
      }
    }

    if model.actions.contains(.resetProgress) {
      Button(action: model.onResetProgressTapped) {
        Label("Reset Progress", systemImage: "arrow.counterclockwise")
      }
    }
  }

  @ViewBuilder
  private var shareActions: some View {
    if model.shareItems.count == 1, let item = model.shareItems.first {
      Divider()

      ShareLink(item: item, preview: sharePreview) {
        Label("Open Book in…", systemImage: "square.and.arrow.up")
      }
    } else if !model.shareItems.isEmpty {
      Divider()

      Menu {
        ForEach(model.shareItems) { item in
          ShareLink(item: item, preview: sharePreview) {
            Label(item.label, systemImage: item.icon)
          }
        }
      } label: {
        Label("Open Book in…", systemImage: "square.and.arrow.up")
      }
    }
  }

  private var sharePreview: SharePreview<Image, Never> {
    SharePreview(model.title, image: model.shareCoverImage ?? Image(systemName: "book.closed"))
  }

  @ViewBuilder
  private var ereaderDevices: some View {
    if model.actions.contains(.sendToEbook) {
      Divider()

      Menu {
        ForEach(model.ereaderDevices, id: \.self) { device in
          Button(device) {
            model.onSendToEbookTapped(device)
          }
        }
      } label: {
        Label("Send Ebook to", systemImage: "paperplane")
      }
    }
  }

  @ViewBuilder
  private var nfcAction: some View {
    if model.actions.contains(.writeNFCTag) {
      Divider()

      Button(action: model.onWriteTagTapped) {
        Label("Write NFC tag", systemImage: "sensor.tag.radiowaves.forward")
      }
    }
  }
}
