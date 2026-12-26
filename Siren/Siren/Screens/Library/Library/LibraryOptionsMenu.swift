import API
import SwiftUI

/// LibraryPage's "…" menu: the layout and sort order, and for books the selection, queue and progress actions.
struct LibraryOptionsMenu: View {
  @ObservedObject var model: LibraryPage.Model
  @ObservedObject private var preferences = UserPreferences.shared

  var body: some View {
    Menu {
      displayModeToggles
      sortMenu

      if let books = model.books {
        if books.isSelecting {
          selectionActions(books)
        } else {
          selectAndCollapse(books)
        }
        playbackAndProgressActions(books)
      }
    } label: {
      Image(systemName: "ellipsis")
        .accessibilityLabel("Library options")  // SIREN
    }
    .queueChoiceDialog($model.queueChoice, onSelect: { model.books?.onQueueChoiceSelected($0, scope: $1) })
    .tint(.primary)
  }

  @ViewBuilder
  private var displayModeToggles: some View {
    Toggle(
      isOn: Binding(
        get: { preferences.libraryDisplayMode == .card },
        set: { isOn in
          if isOn && preferences.libraryDisplayMode != .card {
            model.onDisplayModeTapped()
          }
        }
      )
    ) {
      Label("Grid View", systemImage: "square.grid.2x2")
    }

    Toggle(
      isOn: Binding(
        get: { preferences.libraryDisplayMode == .row },
        set: { isOn in
          if isOn && preferences.libraryDisplayMode != .row {
            model.onDisplayModeTapped()
          }
        }
      )
    ) {
      Label("List View", systemImage: "rectangle.grid.1x2")
    }
  }

  @ViewBuilder
  private var sortMenu: some View {
    if !model.sortOptions.isEmpty {
      Divider()

      Menu("Sort By") {
        ForEach(model.sortOptions, id: \.self) { sortBy in
          if model.currentSort == sortBy {
            Button(
              sortBy.displayTitle,
              systemImage: model.ascending ? "chevron.up" : "chevron.down",
              action: { model.onSortOptionTapped(sortBy) }
            )
          } else {
            Button(sortBy.displayTitle, action: { model.onSortOptionTapped(sortBy) })
          }
        }
      }
    }
  }

  @ViewBuilder
  private func selectionActions(_ books: LibraryPageModel) -> some View {
    Divider()

    Button(action: books.onSelectAllTapped) {
      Label(
        books.selectedIDs.count == books.selectableCount ? "Unselect All" : "Select All",
        systemImage: books.selectedIDs.count == books.selectableCount
          ? "circle" : "checkmark.circle"
      )
    }

    if !books.selectedIDs.isEmpty {
      Divider()

      if books.actions.contains(.addToCollection) {
        Button {
          books.onAddSelectionTapped(mode: .collections)
        } label: {
          Label("Add to Collection", systemImage: "square.stack.3d.up")
        }
      }

      if books.actions.contains(.addToPlaylist) {
        Button {
          books.onAddSelectionTapped(mode: .playlists)
        } label: {
          Label("Add to Playlist", systemImage: "music.note.list")
        }
      }
    }
  }

  @ViewBuilder
  private func selectAndCollapse(_ books: LibraryPageModel) -> some View {
    if books.actions.contains(.addToPlaylist),
      !(books.isRoot && preferences.collapseSeriesInLibrary)
    {
      Divider()

      Button {
        books.onSelectTapped()
      } label: {
        Label("Select", systemImage: "checkmark.circle")
      }
    }

    if books.showCollapseSeries {
      Divider()

      Toggle(isOn: $preferences.collapseSeriesInLibrary) {
        Label("Collapse Series", systemImage: "rectangle.stack")
      }
      .onChange(of: preferences.collapseSeriesInLibrary) { _, _ in
        books.onCollapseSeriesToggled()
      }
    }
  }

  @ViewBuilder
  private func playbackAndProgressActions(_ books: LibraryPageModel) -> some View {
    let hasSelection = books.isSelecting && !books.selectedIDs.isEmpty
    let showsPlayAction =
      hasSelection || (books.actions.contains(.playAll) && !books.isSelecting && !books.items.isEmpty)

    if showsPlayAction || books.actions.contains(.resetProgress) || books.actions.contains(.markAsFinished) {
      Divider()
    }

    if showsPlayAction {
      Button(action: hasSelection ? books.onPlaySelectedTapped : books.onPlayAllTapped) {
        Label(hasSelection ? "Play Selected" : "Play All", systemImage: "play.fill")
      }

      Button(action: books.onAddToQueueTapped) {
        Label(
          hasSelection ? "Queue Selected" : "Queue All",
          systemImage: "text.badge.plus"
        )
      }
    }

    if books.actions.contains(.resetProgress) {
      Button(action: books.onResetAllProgressTapped) {
        Label(
          hasSelection ? "Reset Selected Progress" : "Reset All Progress",
          systemImage: "arrow.counterclockwise"
        )
      }
    }

    if books.actions.contains(.markAsFinished) {
      Button(action: books.onMarkAllFinishedTapped) {
        Label(
          hasSelection ? "Mark Selected as Finished" : "Mark All as Finished",
          systemImage: "checkmark.shield"
        )
      }
    }
  }
}
