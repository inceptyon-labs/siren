import SwiftUI

extension PodcastDetailsView {
  var autoQueueMenu: some View {
    Menu {
      Section("Auto-Add New Episodes") {
        Button {
          model.onAutoQueueChanged(.off, model.autoQueueLimit)
        } label: {
          if model.autoQueuePosition == .off {
            Label("Off", systemImage: "checkmark")
          } else {
            Text("Off")
          }
        }

        autoQueuePositionMenu(.top)
        autoQueuePositionMenu(.bottom)
      }
    } label: {
      Label("Auto-Add New Episodes", systemImage: "text.badge.plus")
    }
    .tint(.primary)
  }

  private func autoQueuePositionMenu(_ position: PodcastAutoQueueSettings.Position) -> some View {
    Menu {
      ForEach(PodcastAutoQueueLimit.allCases) { limit in
        Button {
          model.onAutoQueueChanged(position, limit)
        } label: {
          if model.autoQueuePosition == position && model.autoQueueLimit == limit {
            Label {
              Text(limit.title)
            } icon: {
              Image(systemName: "checkmark")
            }
          } else {
            Text(limit.title)
          }
        }
      }
    } label: {
      if model.autoQueuePosition == position {
        Label {
          Text(position.title)
        } icon: {
          Image(systemName: "checkmark")
        }
        Text(model.autoQueueLimit.title)
      } else {
        Text(position.title)
      }
    }
  }
}
