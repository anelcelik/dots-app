// Port of bot.test.js -- same hand-built fixtures, same expectations, so
// the Swift bot is held to exactly what the browser bot does. Plus a
// sweep of full bot-vs-bot games as a legality/termination check.

import Testing
@testable import DotsCore

// Plays setup edges letting the engine's own turn tracking decide who
// plays each one -- none of these should complete a box unless allowed,
// so who plays which is irrelevant to the resulting board shape.
private func setup(_ state: GameState, _ edges: [Edge], allowCompletions: Bool = false) -> GameState {
  var s = state
  for edge in edges {
    guard case .success(let r) = DotsEngine.applyMove(s, edge: edge, by: s.currentPlayer) else {
      Issue.record("setup move \(edge) should be legal")
      return s
    }
    if !allowCompletions && !r.boxesCompleted.isEmpty {
      Issue.record("setup move \(edge) should not complete a box")
    }
    s = r.state
  }
  return s
}

private func newGame(_ rows: Int, _ columns: Int, players: Int = 2) -> GameState {
  guard case .success(let state) = DotsEngine.createGame(rows: rows, columns: columns, players: players) else {
    fatalError("fixture board should be valid")
  }
  return state
}

// 2x2 board, boxes (0,0)/(0,1) form a "domino": box(0,0) already has 3
// edges claimed (missing only the shared edge V(0,1)); box(0,1) has 2
// (missing the shared edge V(0,1) and its own outer edge V(0,2)). Boxes
// (1,0)/(1,1) only have their shared-with-row-0 top edge claimed -- plenty
// of game left after the domino, so it is NOT the last chain.
private func dominoNotLastChain() -> GameState {
  setup(newGame(2, 2), [.h(0, 0), .h(1, 0), .v(0, 0), .h(0, 1), .h(1, 1)])
}

// Same top-row domino, but boxes (1,0)/(1,1) get completed during setup
// -- by the time the domino is resolved the board is done. This IS the
// last chain.
private func dominoIsLastChain() -> GameState {
  setup(dominoNotLastChain(), [.h(2, 0), .v(1, 0), .v(1, 1), .h(2, 1), .v(1, 2)], allowCompletions: true)
}

@Test func hardBotDoubleCrossesADominoWhenMoreChainIsLeft() {
  let state = dominoNotLastChain()
  let move = Bot.chooseMove(state, difficulty: .hard)
  // The declining move is the domino's *outer* edge, not the free one.
  #expect(move == .v(0, 2))

  guard let move, case .success(let result) = DotsEngine.applyMove(state, edge: move, by: state.currentPlayer) else {
    Issue.record("decline move should be legal")
    return
  }
  #expect(result.boxesCompleted.isEmpty, "the decline move completes no box")
  #expect(!result.extraTurn, "turn passes to the opponent")

  // Both domino boxes now hang off the one shared edge -- whoever moves
  // next captures both at once.
  guard case .success(let finish) = DotsEngine.applyMove(result.state, edge: .v(0, 1), by: result.state.currentPlayer) else {
    Issue.record("shared edge should be legal")
    return
  }
  #expect(finish.boxesCompleted.count == 2)
}

@Test func hardBotTakesTheDominoWhenItIsTheLastChain() {
  let state = dominoIsLastChain()
  let move = Bot.chooseMove(state, difficulty: .hard)
  #expect(move == .v(0, 1))

  guard let move, case .success(let result) = DotsEngine.applyMove(state, edge: move, by: state.currentPlayer) else {
    Issue.record("capture should be legal")
    return
  }
  #expect(result.boxesCompleted.count == 1)
  #expect(result.extraTurn, "capturing keeps the turn, since declining would gain nothing here")
}

@Test func easyAndMediumNeverDeclineAFreeBox() {
  let state = dominoNotLastChain()
  #expect(Bot.chooseMove(state, difficulty: .easy) == .v(0, 1))
  #expect(Bot.chooseMove(state, difficulty: .medium) == .v(0, 1))
}

@Test func mediumPrefersASafeMoveWhenNoFreeBoxExists() {
  // box(0,0) has 2 claimed edges -- V(0,0) or V(0,1) would give it a 3rd.
  let state = setup(newGame(2, 2), [.h(0, 0), .h(1, 0)])
  for _ in 0..<25 {
    let move = Bot.chooseMove(state, difficulty: .medium)
    let unsafe = move?.orient == .v && move?.r == 0 && (move?.c == 0 || move?.c == 1)
    #expect(!unsafe, "medium should avoid handing box(0,0) its 3rd edge, got \(String(describing: move))")
  }
}

@Test func chooseMoveReturnsNilOnAFinishedBoard() {
  let state = dominoIsLastChain()
  guard case .success(let first) = DotsEngine.applyMove(state, edge: .v(0, 1), by: state.currentPlayer) else {
    Issue.record("first domino edge should be legal")
    return
  }
  #expect(!first.gameOver, "one edge of the domino still remains")
  guard case .success(let second) = DotsEngine.applyMove(first.state, edge: .v(0, 2), by: first.state.currentPlayer) else {
    Issue.record("second domino edge should be legal")
    return
  }
  #expect(second.gameOver)
  #expect(Bot.chooseMove(second.state, difficulty: .hard) == nil)
}

@Test(arguments: [
  (4, 4, 2), (6, 6, 2), (2, 7, 3), (5, 3, 4), (10, 10, 2), (15, 15, 4),
])
func botsAlwaysPlayLegalMovesToTheEnd(rows: Int, columns: Int, players: Int) {
  for difficulty in BotDifficulty.allCases {
    var state = newGame(rows, columns, players: players)
    var moves = 0
    while !state.gameOver {
      guard let edge = Bot.chooseMove(state, difficulty: difficulty),
            case .success(let r) = DotsEngine.applyMove(state, edge: edge, by: state.currentPlayer) else {
        Issue.record("\(difficulty) produced no legal move at \(moves) moves on \(rows)x\(columns)")
        return
      }
      state = r.state
      moves += 1
    }
    #expect(moves == DotsEngine.totalEdges(state.config))
    #expect(state.scores.reduce(0, +) == rows * columns)
  }
}
