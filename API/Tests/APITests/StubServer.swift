import Foundation
import Network

/// A tiny HTTP server on this machine, so tests go through the real networking code.
final class StubServer: @unchecked Sendable {
  struct Request {
    let method: String
    let path: String
    let query: [String: String]
    /// Names are lowercased.
    let headers: [String: String]
    let body: Data
  }

  struct Reply {
    var status = 200
    var headers: [String: String] = [:]
    var body = "{}"
  }

  private let listener: NWListener
  private let queue = DispatchQueue(label: "StubServer")
  private let reply: @Sendable (Request) -> Reply
  private var received: [Request] = []

  /// Every request so far, oldest first.
  var requests: [Request] { queue.sync { received } }

  init(reply: @escaping @Sendable (Request) -> Reply) throws {
    self.reply = reply
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    listener = try NWListener(using: parameters)
  }

  /// Starts listening and returns the address to use as an Audiobookshelf server.
  func start() async throws -> URL {
    listener.newConnectionHandler = { [weak self] in self?.receive(on: $0, buffer: Data()) }
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      listener.stateUpdateHandler = { [listener] state in
        switch state {
        case .ready:
          listener.stateUpdateHandler = nil
          continuation.resume()
        case .failed(let error):
          listener.stateUpdateHandler = nil
          continuation.resume(throwing: error)
        default: break
        }
      }
      listener.start(queue: queue)
    }
    return URL(string: "http://127.0.0.1:\(listener.port!.rawValue)")!
  }

  func stop() { listener.cancel() }

  private func receive(on connection: NWConnection, buffer: Data) {
    if buffer.isEmpty { connection.start(queue: queue) }
    connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
      guard let self else { return }
      let received = buffer + (data ?? Data())
      guard let request = Self.parse(received) else {
        if isComplete || error != nil { return connection.cancel() }
        return self.receive(on: connection, buffer: received)
      }
      self.received.append(request)
      let answer = self.reply(request)
      let headers = answer.headers.map { "\($0.key): \($0.value)\r\n" }.joined()
      let response =
        "HTTP/1.1 \(answer.status) Stub\r\nContent-Type: application/json\r\n\(headers)"
        + "Content-Length: \(answer.body.utf8.count)\r\nConnection: close\r\n\r\n\(answer.body)"
      connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }
  }

  /// The request, once its headers and whole body have arrived.
  private static func parse(_ data: Data) -> Request? {
    guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
    let lines = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
    var headers: [String: String] = [:]
    for line in lines.dropFirst() {
      guard let colon = line.firstIndex(of: ":") else { continue }
      headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
    }
    let body = data[end.upperBound...]
    guard body.count >= headers["content-length"].flatMap({ Int($0) }) ?? 0 else { return nil }

    let target = lines[0].split(separator: " ")
    let components = URLComponents(string: String(target[1]))
    let query = (components?.queryItems ?? []).map { ($0.name, $0.value ?? "") }
    return Request(
      method: String(target[0]),
      path: components?.path ?? "",
      query: Dictionary(query, uniquingKeysWith: { $1 }),
      headers: headers,
      body: Data(body)
    )
  }
}
