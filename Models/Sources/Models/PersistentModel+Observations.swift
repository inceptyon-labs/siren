import CoreData
import Logging
import SwiftData

// SIREN: each model spells out its own predicate, because one built from a generic key path can't be
// turned into a query
extension MediaProgress {
  public static func observe(bookID: String) -> AsyncStream<MediaProgress?> {
    observe(where: #Predicate<MediaProgress> { $0.bookID == bookID })
  }
}

extension LocalBook {
  public static func observe(bookID: String) -> AsyncStream<LocalBook?> {
    observe(where: #Predicate<LocalBook> { $0.bookID == bookID })
  }
}

extension LocalEpisode {
  public static func observe(episodeID: String) -> AsyncStream<LocalEpisode?> {
    observe(where: #Predicate<LocalEpisode> { $0.episodeID == episodeID })
  }
}

extension PersistentModel {
  // SIREN: takes a predicate, so the first read loads one row instead of the whole table
  fileprivate static func observe(where predicate: Predicate<Self>) -> AsyncStream<Self?> {
    let entityName = String(describing: Self.self)
    return AsyncStream { continuation in
      let task = Task { @MainActor in
        let ctx = ModelContextProvider.shared.context
        var descriptor = FetchDescriptor<Self>(predicate: predicate)  // SIREN
        descriptor.fetchLimit = 1  // SIREN
        var targetID: PersistentIdentifier?

        do {
          if let model = try ctx.fetch(descriptor).first {  // SIREN
            targetID = model.persistentModelID
            nonisolated(unsafe) let model: Self? = model
            continuation.yield(model)
          }
        } catch {
          AppLogger.persistence.error("Failed to fetch \(entityName) for observation: \(error)")
        }

        for await notification in NotificationCenter.default.notifications(
          named: ModelContext.didSave
        ) {
          guard
            let modelContext = notification.object as? ModelContext,
            let userInfo = notification.userInfo
          else { continue }

          let inserts = (userInfo[NSInsertedObjectsKey] as? [PersistentIdentifier]) ?? []
          let updates = (userInfo[NSUpdatedObjectsKey] as? [PersistentIdentifier]) ?? []
          let deletes = (userInfo[NSDeletedObjectsKey] as? [PersistentIdentifier]) ?? []

          if let identifier = targetID, deletes.contains(identifier) {
            targetID = nil
            continuation.yield(nil)
          }

          if let identifier = targetID {
            guard
              inserts.contains(identifier) || updates.contains(identifier),
              let matched = modelContext.model(for: identifier) as? Self,
              !matched.isDeleted
            else { continue }

            nonisolated(unsafe) let model: Self? = matched
            continuation.yield(model)
          } else {
            for identifier in inserts where identifier.entityName == entityName {
              guard
                let matched = modelContext.model(for: identifier) as? Self,
                !matched.isDeleted,
                (try? predicate.evaluate(matched)) == true  // SIREN
              else { continue }

              targetID = identifier
              nonisolated(unsafe) let model: Self? = matched
              continuation.yield(model)
              break
            }
          }
        }
      }

      continuation.onTermination = { _ in
        task.cancel()
      }
    }
  }

  public static func observeAll() -> AsyncStream<[Self]> {
    AsyncStream { continuation in
      let task = Task { @MainActor in
        let ctx = ModelContextProvider.shared.context
        let descriptor = FetchDescriptor<Self>()
        let entityName = String(describing: Self.self)

        let fetchData = { @MainActor in
          do {
            let items = try ctx.fetch(descriptor)
            nonisolated(unsafe) let result = items
            continuation.yield(result)
          } catch {
            continuation.yield([])
          }
        }

        fetchData()

        for await notification in NotificationCenter.default.notifications(
          named: ModelContext.didSave
        ) {
          guard let userInfo = notification.userInfo else { continue }

          let inserts = (userInfo[NSInsertedObjectsKey] as? [PersistentIdentifier]) ?? []
          let updates = (userInfo[NSUpdatedObjectsKey] as? [PersistentIdentifier]) ?? []
          let deletes = (userInfo[NSDeletedObjectsKey] as? [PersistentIdentifier]) ?? []

          let allChanges = inserts + updates + deletes
          let hasRelevantChanges = allChanges.contains { identifier in
            identifier.entityName == entityName
          }

          if hasRelevantChanges {
            fetchData()
          }
        }
      }

      continuation.onTermination = { _ in
        task.cancel()
      }
    }
  }
}
