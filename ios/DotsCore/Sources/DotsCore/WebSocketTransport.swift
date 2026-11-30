// The real RelayTransport: URLSessionWebSocketTask to dots-relay.
//
// Relay address is hardcoded, same as ws-client.js's RELAY_URL. Port
// :8444 because dots-relay is grey-clouded (DNS-only, not Cloudflare-
// proxied) -- see dots-relay/README.md. The relay doesn't check the
// Origin header, so the app connects exactly like the browser does.
//
// Every task callback is tagged with the task's identifier and dropped
// if it doesn't belong to the current connection, so a late event from a
// socket we already replaced can never flip the status of the new one.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@MainActor
final class WebSocketTransport: RelayTransport {
  nonisolated static let relayURL = URL(string: "wss://dots-relay.celikovic.xyz:8444")!

  var onText: (@MainActor (String) -> Void)?
  var onStatusChange: (@MainActor (RelayStatus) -> Void)?

  private let url: URL
  private let session: URLSession
  private let delegate: SocketDelegate
  private var task: URLSessionWebSocketTask?
  private var isOpen = false
  private var watchdog: Task<Void, Never>?
  private var heartbeat: Task<Void, Never>?

  // Some networks (school/office/hotel wifi, some carriers) silently drop
  // traffic to the relay's non-standard port, so the handshake would
  // otherwise hang for URLSession's full 60s default before failing.
  private let handshakeTimeout: Duration = .seconds(10)
  // Keeps NAT/carrier middleboxes from reaping an idle socket mid-game,
  // and surfaces a dead one even when no move is being sent.
  private let pingInterval: Duration = .seconds(20)

  init(url: URL = WebSocketTransport.relayURL) {
    self.url = url
    let delegate = SocketDelegate()
    self.delegate = delegate
    self.session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
    delegate.owner = self
  }

  func connect() {
    closeCurrent()
    let t = session.webSocketTask(with: url)
    let id = t.taskIdentifier
    task = t
    onStatusChange?(.connecting)
    t.resume()
    listen(t)
    watchdog = Task { [weak self, handshakeTimeout] in
      try? await Task.sleep(for: handshakeTimeout)
      guard !Task.isCancelled, let self, !self.isOpen else { return }
      self.ended(id)
    }
  }

  func disconnect() {
    closeCurrent()
  }

  func send(text: String) {
    guard let task, isOpen else { return }
    let id = task.taskIdentifier
    task.send(.string(text)) { [weak self] error in
      guard error != nil else { return }
      Task { @MainActor in self?.ended(id) }
    }
  }

  // ---- Event handling (all on the main actor) ----

  fileprivate func opened(_ id: Int) {
    guard let task, task.taskIdentifier == id, !isOpen else { return }
    isOpen = true
    watchdog?.cancel()
    startHeartbeat(id)
    onStatusChange?(.connected)
  }

  fileprivate func ended(_ id: Int) {
    guard let task, task.taskIdentifier == id else { return }
    closeCurrent()
    onStatusChange?(.disconnected)
  }

  private func listen(_ t: URLSessionWebSocketTask) {
    let id = t.taskIdentifier
    t.receive { [weak self] result in
      // Flatten to Sendable values before hopping actors.
      var text: String?
      var failed = false
      switch result {
      case .success(let message):
        switch message {
        case .string(let s): text = s
        case .data(let d): text = String(data: d, encoding: .utf8)
        @unknown default: break
        }
      case .failure:
        failed = true
      }
      Task { @MainActor [text, failed] in self?.received(text, failed: failed, id: id) }
    }
  }

  private func received(_ text: String?, failed: Bool, id: Int) {
    guard let task, task.taskIdentifier == id else { return }
    if failed {
      ended(id)
      return
    }
    if let text { onText?(text) }
    listen(task)
  }

  private func startHeartbeat(_ id: Int) {
    heartbeat?.cancel()
    heartbeat = Task { [weak self, pingInterval] in
      while !Task.isCancelled {
        try? await Task.sleep(for: pingInterval)
        guard !Task.isCancelled, let self else { return }
        self.ping(id)
      }
    }
  }

  private func ping(_ id: Int) {
    guard let task, task.taskIdentifier == id, isOpen else { return }
    task.sendPing { [weak self] error in
      guard error != nil else { return }
      Task { @MainActor in self?.ended(id) }
    }
  }

  private func closeCurrent() {
    watchdog?.cancel()
    watchdog = nil
    heartbeat?.cancel()
    heartbeat = nil
    task?.cancel(with: .normalClosure, reason: nil)
    task = nil
    isOpen = false
  }
}

/// URLSession delegate bridge. URLSession retains its delegate strongly,
/// so this holds the transport weakly and forwards events to the main
/// actor tagged with the task they came from.
private final class SocketDelegate: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
  weak var owner: WebSocketTransport?

  func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
    let id = webSocketTask.taskIdentifier
    let owner = self.owner
    Task { @MainActor in owner?.opened(id) }
  }

  func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
    let id = webSocketTask.taskIdentifier
    let owner = self.owner
    Task { @MainActor in owner?.ended(id) }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    let id = task.taskIdentifier
    let owner = self.owner
    Task { @MainActor in owner?.ended(id) }
  }
}
