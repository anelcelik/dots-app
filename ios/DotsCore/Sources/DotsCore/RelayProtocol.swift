// Wire format for the dots-relay WebSocket protocol -- the same JSON
// messages ws-client.js and app.js exchange with the relay, so the app
// and the browser can sit in the same room.

import Foundation

public struct RoomConfig: Codable, Equatable, Sendable {
  public var rows: Int
  public var columns: Int
  public var players: Int
  public var turnTimerSec: Int?

  public init(rows: Int, columns: Int, players: Int, turnTimerSec: Int?) {
    self.rows = rows
    self.columns = columns
    self.players = players
    self.turnTimerSec = turnTimerSec
  }
}

public struct Player: Codable, Equatable, Identifiable, Sendable {
  public var seat: Int
  public var name: String
  public var connected: Bool?

  public init(seat: Int, name: String, connected: Bool? = true) {
    self.seat = seat
    self.name = name
    self.connected = connected
  }

  public var id: Int { seat }
  public var isConnected: Bool { connected != false }
}

/// Everything the relay sends, as one flat optional-field struct keyed by
/// `type` -- deliberately mirroring how app.js reads `msg.whatever`
/// rather than one strict struct per message. Each field decodes
/// leniently, so one unexpected field shape (or a field a future relay
/// version adds or drops) only loses that field instead of the whole
/// message.
struct ServerMessage: Decodable, Sendable {
  var type: String
  var code: String?
  var seat: Int?
  var seatToken: String?
  var config: RoomConfig?
  var players: [Player]?
  var hostSeat: Int?
  var state: GameState?
  var edge: Edge?
  var by: Int?
  var boxesCompleted: [Int]?
  var scores: [Int]?
  var nextPlayer: Int?
  var gameOver: Bool?
  var result: GameResult?
  var reason: String?

  private enum CodingKeys: String, CodingKey {
    case type, code, seat, seatToken, config, players, hostSeat, state, edge, by
    case boxesCompleted, scores, nextPlayer, gameOver, result, reason
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    type = try c.decode(String.self, forKey: .type)
    code = c.lenient(.code)
    seat = c.lenient(.seat)
    seatToken = c.lenient(.seatToken)
    config = c.lenient(.config)
    players = c.lenient(.players)
    hostSeat = c.lenient(.hostSeat)
    state = c.lenient(.state)
    edge = c.lenient(.edge)
    by = c.lenient(.by)
    boxesCompleted = c.lenient(.boxesCompleted)
    scores = c.lenient(.scores)
    nextPlayer = c.lenient(.nextPlayer)
    gameOver = c.lenient(.gameOver)
    result = c.lenient(.result)
    reason = c.lenient(.reason)
  }

  static func decode(_ text: String) -> ServerMessage? {
    guard let data = text.data(using: .utf8) else { return nil }
    return try? JSONDecoder().decode(ServerMessage.self, from: data)
  }
}

private extension KeyedDecodingContainer {
  func lenient<T: Decodable>(_ key: Key) -> T? {
    (try? decodeIfPresent(T.self, forKey: key)) ?? nil
  }
}

/// Everything the client sends -- one case per ws-client.js send helper.
enum ClientMessage: Encodable, Equatable, Sendable {
  case queueRandom(name: String)
  case createRoom(RoomConfig, name: String)
  case joinRoom(code: String, name: String)
  case startGame
  case move(Edge)
  case leave
  case rejoin(code: String, token: String)

  private enum CodingKeys: String, CodingKey {
    case type, name, rows, columns, players, turnTimerSec, code, edge, token
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .queueRandom(let name):
      try c.encode("queue_random", forKey: .type)
      try c.encode(name, forKey: .name)
    case .createRoom(let config, let name):
      try c.encode("create_room", forKey: .type)
      try c.encode(config.rows, forKey: .rows)
      try c.encode(config.columns, forKey: .columns)
      try c.encode(config.players, forKey: .players)
      try c.encode(config.turnTimerSec ?? 0, forKey: .turnTimerSec)
      try c.encode(name, forKey: .name)
    case .joinRoom(let code, let name):
      try c.encode("join_room", forKey: .type)
      try c.encode(code, forKey: .code)
      try c.encode(name, forKey: .name)
    case .startGame:
      try c.encode("start_game", forKey: .type)
    case .move(let edge):
      try c.encode("move", forKey: .type)
      try c.encode(edge, forKey: .edge)
    case .leave:
      try c.encode("leave", forKey: .type)
    case .rejoin(let code, let token):
      try c.encode("rejoin", forKey: .type)
      try c.encode(code, forKey: .code)
      try c.encode(token, forKey: .token)
    }
  }

  var json: String {
    guard let data = try? JSONEncoder().encode(self) else { return "{}" }
    return String(decoding: data, as: UTF8.self)
  }
}
