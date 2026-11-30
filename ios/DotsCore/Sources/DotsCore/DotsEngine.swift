// Dots & Boxes — config-driven, pure game engine. Swift port of
// dots-engine.js at the repo root.
//
// That file is already mirrored by hand between dots-relay and dots-app;
// this is a third copy of the same rules, kept in sync the same way. Any
// rule change in dots-engine.js must be ported here too. The relay is
// authoritative for online games and this client replays every
// move_applied through applyMove() below, so a drift between the two
// shows up as an online board that disagrees with the server.
//
// Same board model and H(r,c)/V(r,c) edge addressing as the JS -- see the
// long comment at the top of dots-engine.js. GameState is Codable with
// the exact JSON field names the relay sends in game_started/resynced, so
// a server state decodes straight into it.
//
// Foundation-only on purpose (no UIKit/SwiftUI): the whole DotsCore
// package builds and tests on Linux with plain `swift test`.

import Foundation

public struct GameConfig: Codable, Hashable, Sendable {
  public var rows: Int
  public var columns: Int
  public var players: Int

  public init(rows: Int, columns: Int, players: Int) {
    self.rows = rows
    self.columns = columns
    self.players = players
  }
}

public enum EdgeOrient: String, Codable, Hashable, Sendable {
  case h = "H"
  case v = "V"
}

public struct Edge: Codable, Hashable, Sendable {
  public var orient: EdgeOrient
  public var r: Int
  public var c: Int

  public init(orient: EdgeOrient, r: Int, c: Int) {
    self.orient = orient
    self.r = r
    self.c = c
  }

  public static func h(_ r: Int, _ c: Int) -> Edge { Edge(orient: .h, r: r, c: c) }
  public static func v(_ r: Int, _ c: Int) -> Edge { Edge(orient: .v, r: r, c: c) }
}

public struct BoxCoord: Hashable, Sendable {
  public var r: Int
  public var c: Int
}

public struct GameResult: Codable, Equatable, Sendable {
  public var winner: Int?
  public var tied: [Int]
  public var scores: [Int]
}

public struct GameState: Codable, Equatable, Sendable {
  public var config: GameConfig
  // hEdges[r][c] for 0<=r<=rows, 0<=c<columns -- owner index or -1.
  public var hEdges: [[Int]]
  // vEdges[r][c] for 0<=r<rows, 0<=c<=columns -- owner index or -1.
  public var vEdges: [[Int]]
  public var boxes: [Int]
  public var scores: [Int]
  public var currentPlayer: Int
  public var edgesClaimed: Int
  public var gameOver: Bool

  /// Owner seat of an edge, or -1. Only call with an edge that passed
  /// `DotsEngine.isValidEdge` -- unlike JS, an out-of-range index here
  /// traps instead of quietly reading `undefined`.
  public func owner(of edge: Edge) -> Int {
    edge.orient == .h ? hEdges[edge.r][edge.c] : vEdges[edge.r][edge.c]
  }

  public func isClaimed(_ edge: Edge) -> Bool { owner(of: edge) != -1 }

  /// True when every array has the dimensions its config promises. A
  /// state that came over the wire is checked with this before it's ever
  /// indexed into, since a malformed one would otherwise crash the app
  /// rather than just render wrong the way it would in the browser.
  public var isWellFormed: Bool {
    let rows = config.rows, columns = config.columns, players = config.players
    guard (DotsEngine.minRows...DotsEngine.maxRows).contains(rows),
          (DotsEngine.minColumns...DotsEngine.maxColumns).contains(columns),
          (DotsEngine.minPlayers...DotsEngine.maxPlayers).contains(players) else { return false }
    guard hEdges.count == rows + 1, hEdges.allSatisfy({ $0.count == columns }) else { return false }
    guard vEdges.count == rows, vEdges.allSatisfy({ $0.count == columns + 1 }) else { return false }
    guard boxes.count == rows * columns, scores.count == players else { return false }
    guard (0..<players).contains(currentPlayer) else { return false }
    let validOwner = { (o: Int) in o >= -1 && o < players }
    return hEdges.allSatisfy { $0.allSatisfy(validOwner) }
      && vEdges.allSatisfy { $0.allSatisfy(validOwner) }
      && boxes.allSatisfy(validOwner)
  }
}

public enum DotsEngine {
  public static let minRows = 2
  public static let minColumns = 2
  public static let maxRows = 15
  public static let maxColumns = 15
  public static let minPlayers = 2
  public static let maxPlayers = 4

  // Raw values match the JS engine's `reason` strings.
  public enum CreateError: String, Error, Sendable {
    case badRows = "bad_rows"
    case badColumns = "bad_columns"
    case badPlayers = "bad_players"
  }

  public enum MoveError: String, Error, Sendable {
    case gameOver = "game_over"
    case notYourTurn = "not_your_turn"
    case invalidEdge = "invalid_edge"
    case edgeTaken = "edge_taken"
  }

  public struct MoveResult: Sendable {
    public var state: GameState
    public var boxesCompleted: [Int]
    public var extraTurn: Bool
    public var gameOver: Bool
    public var result: GameResult?
  }

  // ---- Construction ----

  public static func createGame(rows: Int, columns: Int, players: Int) -> Result<GameState, CreateError> {
    guard (minRows...maxRows).contains(rows) else { return .failure(.badRows) }
    guard (minColumns...maxColumns).contains(columns) else { return .failure(.badColumns) }
    guard (minPlayers...maxPlayers).contains(players) else { return .failure(.badPlayers) }
    return .success(GameState(
      config: GameConfig(rows: rows, columns: columns, players: players),
      hEdges: Array(repeating: Array(repeating: -1, count: columns), count: rows + 1),
      vEdges: Array(repeating: Array(repeating: -1, count: columns + 1), count: rows),
      boxes: Array(repeating: -1, count: rows * columns),
      scores: Array(repeating: 0, count: players),
      currentPlayer: 0,
      edgesClaimed: 0,
      gameOver: false
    ))
  }

  // ---- Geometry / indexing helpers ----

  public static func totalEdges(_ config: GameConfig) -> Int {
    2 * config.rows * config.columns + config.rows + config.columns
  }

  static func boxIndex(_ config: GameConfig, _ r: Int, _ c: Int) -> Int {
    r * config.columns + c
  }

  // The 1-2 boxes adjacent to a given edge (an edge on the board's outer
  // border only touches one box).
  static func boxesTouching(_ edge: Edge, in config: GameConfig) -> [BoxCoord] {
    var boxes: [BoxCoord] = []
    if edge.orient == .h {
      // H(r,c) is the bottom of box (r-1,c) and the top of box (r,c).
      if edge.r > 0 { boxes.append(BoxCoord(r: edge.r - 1, c: edge.c)) }
      if edge.r < config.rows { boxes.append(BoxCoord(r: edge.r, c: edge.c)) }
    } else {
      // V(r,c) is the right of box (r,c-1) and the left of box (r,c).
      if edge.c > 0 { boxes.append(BoxCoord(r: edge.r, c: edge.c - 1)) }
      if edge.c < config.columns { boxes.append(BoxCoord(r: edge.r, c: edge.c)) }
    }
    return boxes
  }

  // The 4 edges bounding a given box: top, bottom, left, right.
  static func edgesOfBox(_ r: Int, _ c: Int) -> [Edge] {
    [.h(r, c), .h(r + 1, c), .v(r, c), .v(r, c + 1)]
  }

  public static func isValidEdge(_ edge: Edge, in config: GameConfig) -> Bool {
    if edge.orient == .h {
      return edge.r >= 0 && edge.r <= config.rows && edge.c >= 0 && edge.c < config.columns
    }
    return edge.r >= 0 && edge.r < config.rows && edge.c >= 0 && edge.c <= config.columns
  }

  public static func legalMoves(_ state: GameState) -> [Edge] {
    let rows = state.config.rows, columns = state.config.columns
    var moves: [Edge] = []
    moves.reserveCapacity(max(0, totalEdges(state.config) - state.edgesClaimed))
    for r in 0...rows {
      for c in 0..<columns where state.hEdges[r][c] == -1 { moves.append(.h(r, c)) }
    }
    for r in 0..<rows {
      for c in 0...columns where state.vEdges[r][c] == -1 { moves.append(.v(r, c)) }
    }
    return moves
  }

  // ---- Moves ----

  // GameState is a value type, so `var next = state` is the JS engine's
  // cloneState() -- the caller's state is never touched.
  public static func applyMove(_ state: GameState, edge: Edge, by player: Int) -> Result<MoveResult, MoveError> {
    if state.gameOver { return .failure(.gameOver) }
    if player != state.currentPlayer { return .failure(.notYourTurn) }
    if !isValidEdge(edge, in: state.config) { return .failure(.invalidEdge) }
    if state.isClaimed(edge) { return .failure(.edgeTaken) }

    var next = state
    if edge.orient == .h { next.hEdges[edge.r][edge.c] = player } else { next.vEdges[edge.r][edge.c] = player }
    next.edgesClaimed += 1

    var boxesCompleted: [Int] = []
    for box in boxesTouching(edge, in: next.config) {
      let idx = boxIndex(next.config, box.r, box.c)
      if next.boxes[idx] != -1 { continue } // already owned
      if edgesOfBox(box.r, box.c).allSatisfy({ next.isClaimed($0) }) {
        next.boxes[idx] = player
        next.scores[player] += 1
        boxesCompleted.append(idx)
      }
    }

    let extraTurn = !boxesCompleted.isEmpty
    if !extraTurn {
      next.currentPlayer = (next.currentPlayer + 1) % next.config.players
    }

    let gameOver = next.edgesClaimed >= totalEdges(next.config)
    next.gameOver = gameOver

    return .success(MoveResult(
      state: next,
      boxesCompleted: boxesCompleted,
      extraTurn: extraTurn,
      gameOver: gameOver,
      result: gameOver ? computeResult(next) : nil
    ))
  }

  // ---- Result ----

  public static func computeResult(_ state: GameState) -> GameResult {
    let best = state.scores.max() ?? 0
    let tied = state.scores.indices.filter { state.scores[$0] == best }
    return GameResult(winner: tied.count == 1 ? tied[0] : nil, tied: tied, scores: state.scores)
  }
}
