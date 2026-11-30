import Foundation

/// The App Store screenshots: fixed, good-looking scenes the app opens
/// straight into when launched with `-storeScene <name>` (see
/// .github/workflows/store-shots.yml). The player is "PixelFox", nothing is
/// saved and the network is never used. A normal launch never gets here.
public enum StoreScene: String, CaseIterable, Sendable {
  /// 6×6 against the Hard bot, mid-game, your turn.
  case botGame = "bot-game"
  /// Pass & Play, 4 players on 8×8.
  case partyGame = "party-game"
  /// The result sheet after you beat the bot.
  case win
  /// The mode menu.
  case menu
  /// Play With Friends.
  case friends
  /// How to Play.
  case howTo = "how-to"

  /// [scene] from the launch arguments (`-storeScene bot-game`), if any.
  public static func fromLaunchArguments(_ args: [String] = ProcessInfo.processInfo.arguments) -> StoreScene? {
    guard let i = args.firstIndex(of: "-storeScene"), i + 1 < args.count else { return nil }
    return StoreScene(rawValue: args[i + 1])
  }

  static let you = "PixelFox"

  /// The game on the board for the game scenes; nil for the others.
  func match() -> Match? {
    switch self {
    case .botGame:
      return Self.offlineMatch(rows: 6, columns: 6, names: [Self.you, "Bot"], bots: true, plan: .botGame)
    case .partyGame:
      return Self.offlineMatch(rows: 8, columns: 8, names: [Self.you, "Ada", "Leo", "Mia"], bots: false, plan: .partyGame)
    case .win:
      return Self.offlineMatch(rows: 6, columns: 6, names: [Self.you, "Bot"], bots: true, plan: .win)
    case .menu, .friends, .howTo:
      return nil
    }
  }

  private static func offlineMatch(rows: Int, columns: Int, names: [String], bots: Bool, plan: Plan) -> Match {
    let seats: [SeatController] = names.indices.map { $0 == 0 || !bots ? .human : .bot(.hard) }
    let players = names.enumerated().map { Player(seat: $0.offset, name: $0.element, connected: true) }
    let (state, last) = position(rows: rows, columns: columns, players: names.count, plan: plan)
    var m = Match(mode: .offline(seats: seats, turnTimerSec: 0), players: players, state: state)
    if let last {
      m.lastMove = LastMove(edge: last.edge, boxes: last.boxes, by: last.by, at: .distantPast, serial: 1)
      m.highlightEdge = last.by == 0 && bots ? nil : last.edge
      m.moveSerial = 1
    }
    return m
  }

  // MARK: - Positions

  /// How a scene's position is played out: a fixed seed, and where to stop.
  struct Plan: Sendable {
    var seed: UInt64
    /// Stop after this many moves (nil: play to the end).
    var moves: Int?

    // Picked by trying seeds and looking at the boards (StoreSceneTests
    // keeps them true): a level game with boxes taken, all four colours
    // on the party board, a clear but not crushing win.
    static let botGame = Plan(seed: 12, moves: 58)     // 7–7, your turn
    static let partyGame = Plan(seed: 1, moves: 108)   // 6, 10, 10, 6
    static let win = Plan(seed: 3, moves: nil)         // you win 21–15
  }

  /// Plays a game out move by move, each player like a decent human: take
  /// a box when you can, otherwise a line that gives nothing away, and
  /// only open a chain when there's nothing else left.
  static func position(rows: Int, columns: Int, players: Int, plan: Plan) -> (GameState, (edge: Edge, boxes: [Int], by: Int)?) {
    guard case .success(var state) = DotsEngine.createGame(rows: rows, columns: columns, players: players) else {
      preconditionFailure("store scene board")
    }
    var rng = plan.seed
    var last: (edge: Edge, boxes: [Int], by: Int)?
    var played = 0
    while !state.gameOver, plan.moves.map({ played < $0 }) ?? true {
      let legal = DotsEngine.legalMoves(state)
      let taking = legal.filter { sidesAfter($0, in: state).contains(4) }
      let safe = legal.filter { !sidesAfter($0, in: state).contains(3) }
      let pool = !taking.isEmpty ? taking : !safe.isEmpty ? safe : legal
      let edge = pool[next(&rng, pool.count)]
      let by = state.currentPlayer
      guard case .success(let r) = DotsEngine.applyMove(state, edge: edge, by: by) else { break }
      state = r.state
      last = (edge, r.boxesCompleted, by)
      played += 1
    }
    return (state, last)
  }

  /// Side counts of the (one or two) boxes next to [edge] once it's drawn.
  private static func sidesAfter(_ edge: Edge, in state: GameState) -> [Int] {
    let rows = state.config.rows, columns = state.config.columns
    var boxes: [(Int, Int)] = []
    switch edge.orient {
    case .h:
      if edge.r > 0 { boxes.append((edge.r - 1, edge.c)) }
      if edge.r < rows { boxes.append((edge.r, edge.c)) }
    case .v:
      if edge.c > 0 { boxes.append((edge.r, edge.c - 1)) }
      if edge.c < columns { boxes.append((edge.r, edge.c)) }
    }
    return boxes.map { r, c in
      let sides = [Edge.h(r, c), .h(r + 1, c), .v(r, c), .v(r, c + 1)]
      return sides.filter { $0 == edge || state.isClaimed($0) }.count
    }
  }

  private static func next(_ state: inout UInt64, _ n: Int) -> Int {
    state = state &* 6364136223846793005 &+ 1442695040888963407
    return Int((state >> 33) % UInt64(n))
  }
}

/// Never connects: the screenshot scenes stay offline.
@MainActor
final class OfflineTransport: RelayTransport {
  var onText: (@MainActor (String) -> Void)?
  var onStatusChange: (@MainActor (RelayStatus) -> Void)?
  func connect() {}
  func disconnect() {}
  func send(text: String) {}
}
