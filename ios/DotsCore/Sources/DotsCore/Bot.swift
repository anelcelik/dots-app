// Offline heuristic bot for Dots & Boxes. Swift port of bot.js at the
// repo root -- same three tiers, same decisions, so "Hard" plays the same
// way in the app as it does in the browser:
//   easy   — near-random, only guarantees taking free boxes when available.
//   medium — always prefers a safe move (one that doesn't hand the
//            opponent a free box) when one exists. No chain awareness.
//   hard   — adds the classic double-cross strategy: decline the last two
//            boxes of a chain (when it isn't the board's last chain) to
//            keep control and force the opponent to open the next one.
//
// Uses only DotsEngine -- no UI, no networking -- so it runs fully
// on-device with no connection.

import Foundation

public enum BotDifficulty: String, CaseIterable, Codable, Hashable, Sendable {
  case easy, medium, hard

  public var label: String {
    switch self {
    case .easy: "Easy"
    case .medium: "Medium"
    case .hard: "Hard"
    }
  }
}

enum Bot {
  /// The edge to play for the current player at `state`. Callers apply
  /// exactly one move per call -- when that move earns an extra turn,
  /// call chooseMove again against the resulting state, same as a human
  /// chaining captures.
  static func chooseMove(_ state: GameState, difficulty: BotDifficulty) -> Edge? {
    var rng = SystemRandomNumberGenerator()
    return chooseMove(state, difficulty: difficulty, using: &rng)
  }

  static func chooseMove<R: RandomNumberGenerator>(_ state: GameState, difficulty: BotDifficulty, using rng: inout R) -> Edge? {
    let legal = DotsEngine.legalMoves(state)
    if legal.isEmpty { return nil }

    let freeEdge = findFreeBoxEdge(state)

    switch difficulty {
    case .easy:
      return freeEdge ?? legal.randomElement(using: &rng)

    case .medium:
      if let freeEdge { return freeEdge }
      let safe = legal.filter { isSafeEdge(state, $0) }
      return (safe.isEmpty ? legal : safe).randomElement(using: &rng)

    case .hard:
      if let freeEdge {
        let chain = simulateChain(state, from: freeEdge, player: state.currentPlayer)
        // Exactly two captures left in this chain, and taking it wouldn't
        // end the game -- decline instead of finishing it. Playing the
        // *second* simulated edge first completes nothing (it only brings
        // the far box to 3-claimed) and leaves both boxes hanging off
        // their one shared edge, which whoever moves next can take in a
        // single move -- see BotTests for the worked-out fixture.
        if chain.edgesPlayed.count == 2 && !chain.finalState.gameOver { return chain.edgesPlayed[1] }
        return chain.edgesPlayed.first ?? freeEdge // otherwise take the first capture, re-evaluate next call
      }

      let safe = legal.filter { isSafeEdge(state, $0) }
      if !safe.isEmpty { return safe.randomElement(using: &rng) }

      // Every legal move opens some chain for the opponent -- minimize
      // the damage by picking whichever hands them the shortest one.
      var best: Edge?
      var bestLen = Int.max
      let opponent = (state.currentPlayer + 1) % state.config.players
      for edge in legal {
        guard case .success(let probe) = DotsEngine.applyMove(state, edge: edge, by: state.currentPlayer) else { continue }
        let len = findFreeBoxEdge(probe.state).map {
          simulateChain(probe.state, from: $0, player: opponent).edgesPlayed.count
        } ?? 0
        if len < bestLen {
          bestLen = len
          best = edge
        }
      }
      return best ?? legal.randomElement(using: &rng)
    }
  }

  // ---- Helpers ----

  private static func claimedCount(_ state: GameState, _ r: Int, _ c: Int) -> Int {
    DotsEngine.edgesOfBox(r, c).filter { state.isClaimed($0) }.count
  }

  // The edge that would complete a box right now, if any -- the box with
  // exactly 3 of its 4 edges already claimed, missing exactly one.
  static func findFreeBoxEdge(_ state: GameState) -> Edge? {
    let rows = state.config.rows, columns = state.config.columns
    for r in 0..<rows {
      for c in 0..<columns {
        if state.boxes[r * columns + c] != -1 { continue }
        if claimedCount(state, r, c) == 3 {
          if let missing = DotsEngine.edgesOfBox(r, c).first(where: { !state.isClaimed($0) }) { return missing }
        }
      }
    }
    return nil
  }

  // Claiming this edge would NOT bring any adjacent box to 3 claimed
  // edges (i.e. doesn't hand the opponent a free capture next turn).
  static func isSafeEdge(_ state: GameState, _ edge: Edge) -> Bool {
    for box in DotsEngine.boxesTouching(edge, in: state.config) {
      if state.boxes[box.r * state.config.columns + box.c] != -1 { continue }
      if claimedCount(state, box.r, box.c) == 2 { return false }
    }
    return true
  }

  // Greedily walk the chain of forced captures starting at `start`: keep
  // taking whatever free box appears next, as far as it goes. Used both
  // to measure a chain's length (for the double-cross decision) and, for
  // the "forced to open a chain" case, to estimate how much the opponent
  // would gain from a given opening move.
  static func simulateChain(_ state: GameState, from start: Edge, player: Int) -> (edgesPlayed: [Edge], finalState: GameState) {
    var s = state
    var edgesPlayed: [Edge] = []
    var edge: Edge? = start
    while let current = edge {
      guard case .success(let result) = DotsEngine.applyMove(s, edge: current, by: player) else { break }
      edgesPlayed.append(current)
      s = result.state
      if result.boxesCompleted.isEmpty || result.gameOver { break }
      edge = findFreeBoxEdge(s)
    }
    return (edgesPlayed, s)
  }
}
