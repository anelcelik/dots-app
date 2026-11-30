// Protocol layer over the dots-relay WebSocket -- the Swift counterpart
// of ws-client.js. Owns the reconnect backoff and the rejoin-token
// bookkeeping; AppModel owns what to actually DO with each message.
//
// Split from the socket itself (RelayTransport) so tests can drive the
// whole online flow with scripted relay JSON instead of a live server.

import Foundation

public enum RelayStatus: Equatable, Sendable {
  case idle, connecting, connected, disconnected
}

/// A raw text-frame pipe to the relay. WebSocketTransport is the real one.
@MainActor
protocol RelayTransport: AnyObject {
  var onText: (@MainActor (String) -> Void)? { get set }
  var onStatusChange: (@MainActor (RelayStatus) -> Void)? { get set }
  func connect()
  /// Drops the connection without reporting a status change -- the
  /// caller asked for it, so it already knows.
  func disconnect()
  func send(text: String)
}

/// Which seat to reclaim after a dropped socket or an app relaunch --
/// ws-client.js keeps the same thing in sessionStorage.
struct ActiveSeat: Codable, Equatable, Sendable {
  var code: String
  var seat: Int
  var token: String
}

@MainActor
final class SeatStore {
  private let defaults: UserDefaults
  private let key = "dots_active_seat"

  init(defaults: UserDefaults) {
    self.defaults = defaults
  }

  var active: ActiveSeat? {
    get {
      guard let data = defaults.data(forKey: key) else { return nil }
      return try? JSONDecoder().decode(ActiveSeat.self, from: data)
    }
    set {
      if let newValue, let data = try? JSONEncoder().encode(newValue) {
        defaults.set(data, forKey: key)
      } else {
        defaults.removeObject(forKey: key)
      }
    }
  }
}

@MainActor
final class RelayClient {
  var onMessage: (@MainActor (ServerMessage) -> Void)?
  var onStatusChange: (@MainActor (RelayStatus) -> Void)?
  private(set) var status: RelayStatus = .idle

  private let transport: RelayTransport
  private let seats: SeatStore
  private let backoff: @Sendable (Int) -> Duration
  private var reconnectAttempt = 0
  private var reconnectTask: Task<Void, Never>?
  private var explicitlyClosed = false

  // Same schedule as ws-client.js: 1s, 2s, 4s, 8s, then every 10s.
  nonisolated static let defaultBackoff: @Sendable (Int) -> Duration = { attempt in
    .milliseconds(min(1000 << min(attempt, 4), 10_000))
  }

  init(transport: RelayTransport, seats: SeatStore, backoff: @escaping @Sendable (Int) -> Duration = RelayClient.defaultBackoff) {
    self.transport = transport
    self.seats = seats
    self.backoff = backoff
    transport.onStatusChange = { [weak self] status in self?.transportStatusChanged(status) }
    transport.onText = { [weak self] text in self?.received(text) }
  }

  var isConnected: Bool { status == .connected }
  var needsConnect: Bool { status == .idle || status == .disconnected }
  var hasActiveMatch: Bool { seats.active != nil }
  var activeMatchCode: String? { seats.active?.code }

  func connect() {
    explicitlyClosed = false
    reconnectTask?.cancel()
    reconnectTask = nil
    transport.connect()
  }

  func close() {
    explicitlyClosed = true
    reconnectTask?.cancel()
    reconnectTask = nil
    transport.disconnect()
    status = .idle
  }

  func forgetActiveMatch() {
    seats.active = nil
  }

  func queueRandom(name: String) { send(.queueRandom(name: name)) }
  func createRoom(_ config: RoomConfig, name: String) { send(.createRoom(config, name: name)) }
  func joinRoom(code: String, name: String) { send(.joinRoom(code: code, name: name)) }
  func startGame() { send(.startGame) }
  func move(_ edge: Edge) { send(.move(edge)) }

  func leave() {
    send(.leave)
    seats.active = nil
  }

  private func send(_ message: ClientMessage) {
    guard status == .connected else { return }
    transport.send(text: message.json)
  }

  private func transportStatusChanged(_ newStatus: RelayStatus) {
    status = newStatus
    switch newStatus {
    case .connected:
      reconnectAttempt = 0
      // Reclaim the seat before anyone queued behind the connection gets
      // to send -- so a queued action never races ahead of the rejoin.
      if let active = seats.active { send(.rejoin(code: active.code, token: active.token)) }
    case .disconnected:
      // Only keep trying to get back into a live match automatically --
      // sitting at the menu, a retry is the player's call, not a silent
      // background loop.
      if seats.active != nil { scheduleReconnect() }
    case .idle, .connecting:
      break
    }
    onStatusChange?(newStatus)
  }

  private func scheduleReconnect() {
    guard !explicitlyClosed, reconnectTask == nil else { return }
    let delay = backoff(reconnectAttempt)
    reconnectAttempt += 1
    reconnectTask = Task { [weak self] in
      try? await Task.sleep(for: delay)
      guard !Task.isCancelled, let self else { return }
      self.reconnectTask = nil
      self.transport.connect()
    }
  }

  private func received(_ text: String) {
    guard let message = ServerMessage.decode(text) else { return }
    bookkeeping(message)
    onMessage?(message)
  }

  // Persist/clear the rejoin pointer based on what the server tells us,
  // so a future relaunch or socket drop knows what to try resuming.
  private func bookkeeping(_ msg: ServerMessage) {
    switch msg.type {
    case "room_created", "room_joined", "matched":
      if let code = msg.code, let seat = msg.seat, let token = msg.seatToken {
        seats.active = ActiveSeat(code: code, seat: seat, token: token)
      }
    case "rejoin_failed", "room_closed":
      seats.active = nil
    case "player_left", "move_applied", "turn_timeout":
      // Game over (finished, or force-ended by abandonment) -- nothing
      // left to rejoin.
      if msg.gameOver == true { seats.active = nil }
    default:
      break
    }
  }
}
