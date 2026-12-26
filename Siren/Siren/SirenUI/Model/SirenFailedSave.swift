import Logging

/// Runs a database write its caller can go on without, such as one followed by a request that tells
/// the server the same thing, and logs the error if it fails.
@MainActor
@discardableResult
func logFailedSave<T>(to logger: Logger, in function: String = #function, _ write: () throws -> T) -> T? {
  do {
    return try write()
  } catch {
    logger.error("Failed to save to the database in \(function): \(error)")
    return nil
  }
}
