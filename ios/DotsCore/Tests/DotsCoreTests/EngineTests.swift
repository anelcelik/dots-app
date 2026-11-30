import Testing
@testable import DotsCore

private func newGame(_ rows: Int, _ columns: Int, players: Int = 2) -> GameState {
  guard case .success(let state) = DotsEngine.createGame(rows: rows, columns: columns, players: players) else {
    fatalError("fixture board should be valid")
  }
  return state
}

private func play(_ state: GameState, _ edge: Edge) -> DotsEngine.MoveResult {
  guard case .success(let result) = DotsEngine.applyMove(state, edge: edge, by: state.currentPlayer) else {
    fatalError("fixture move \(edge) should be legal")
  }
  return result
}

@Test func createGameRejectsOutOfRangeConfigs() {
  #expect(throws: DotsEngine.CreateError.badRows) { try DotsEngine.createGame(rows: 1, columns: 4, players: 2).get() }
  #expect(throws: DotsEngine.CreateError.badColumns) { try DotsEngine.createGame(rows: 4, columns: 16, players: 2).get() }
  #expect(throws: DotsEngine.CreateError.badPlayers) { try DotsEngine.createGame(rows: 4, columns: 4, players: 5).get() }
}

@Test func freshBoardHasEveryEdgeLegal() {
  let state = newGame(3, 5)
  #expect(DotsEngine.totalEdges(state.config) == 2 * 3 * 5 + 3 + 5)
  #expect(DotsEngine.legalMoves(state).count == DotsEngine.totalEdges(state.config))
  #expect(state.isWellFormed)
}

@Test func moveValidationMatchesTheJSReasons() {
  let state = newGame(2, 2)
  #expect(throws: DotsEngine.MoveError.notYourTurn) { try DotsEngine.applyMove(state, edge: .h(0, 0), by: 1).get() }
  #expect(throws: DotsEngine.MoveError.invalidEdge) { try DotsEngine.applyMove(state, edge: .h(0, 2), by: 0).get() }
  #expect(throws: DotsEngine.MoveError.invalidEdge) { try DotsEngine.applyMove(state, edge: .v(2, 0), by: 0).get() }
  let after = play(state, .h(0, 0)).state
  #expect(throws: DotsEngine.MoveError.edgeTaken) { try DotsEngine.applyMove(after, edge: .h(0, 0), by: after.currentPlayer).get() }
}

@Test func completingABoxScoresAndKeepsTheTurn() {
  var state = newGame(2, 2)
  for edge in [Edge.h(0, 0), .h(1, 0), .v(0, 0)] { state = play(state, edge).state }
  let mover = state.currentPlayer
  let result = play(state, .v(0, 1))
  #expect(result.boxesCompleted == [0])
  #expect(result.extraTurn)
  #expect(result.state.currentPlayer == mover)
  #expect(result.state.scores[mover] == 1)
  #expect(result.state.boxes[0] == mover)
}

@Test func oneEdgeCanCompleteTwoBoxes() {
  // Top-row boxes (0,0)/(0,1) fully fenced except their shared V(0,1).
  var state = newGame(2, 2)
  for edge in [Edge.h(0, 0), .h(1, 0), .v(0, 0), .h(0, 1), .h(1, 1), .v(0, 2)] { state = play(state, edge).state }
  let mover = state.currentPlayer
  let result = play(state, .v(0, 1))
  #expect(result.boxesCompleted.sorted() == [0, 1])
  #expect(result.state.scores[mover] == 2)
  #expect(!result.gameOver)
}

@Test func lastEdgeEndsTheGameWithAWinner() {
  var state = newGame(2, 2)
  let all = DotsEngine.legalMoves(state)
  for edge in all.dropLast() { state = play(state, edge).state }
  let result = play(state, all.last!)
  #expect(result.gameOver)
  #expect(result.state.scores.reduce(0, +) == 4)
  #expect(result.result == DotsEngine.computeResult(result.state))
}

@Test func nonScoringMovesRotateThroughAllPlayers() {
  var state = newGame(3, 3, players: 4)
  var seen: [Int] = []
  for edge in [Edge.h(0, 0), .h(3, 2), .v(1, 0), .v(2, 3)] {
    seen.append(state.currentPlayer)
    state = play(state, edge).state
  }
  #expect(seen == [0, 1, 2, 3])
  #expect(state.currentPlayer == 0)
}

@Test func tieHasNoWinner() {
  var state = newGame(2, 2)
  state.scores = [2, 2]
  let result = DotsEngine.computeResult(state)
  #expect(result.winner == nil)
  #expect(result.tied == [0, 1])
}

@Test func malformedServerStatesAreRejected() {
  var state = newGame(4, 4)
  state.hEdges.removeLast()
  #expect(!state.isWellFormed)
  state = newGame(4, 4)
  state.currentPlayer = 7
  #expect(!state.isWellFormed)
  state = newGame(4, 4)
  state.boxes[3] = 9
  #expect(!state.isWellFormed)
}
