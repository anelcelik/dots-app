import Foundation
import Testing
@testable import DotsCore

// 4x4 board with 50pt cells and a 10pt margin: dot (r, c) sits at
// (10 + 50c, 10 + 50r).
private let geo = BoardGeometry(rows: 4, columns: 4, cell: 50, pad: 10)

private func board(claiming edges: [Edge] = []) -> GameState {
  guard case .success(var state) = DotsEngine.createGame(rows: 4, columns: 4, players: 2) else { fatalError() }
  for edge in edges {
    if edge.orient == .h { state.hEdges[edge.r][edge.c] = 0 } else { state.vEdges[edge.r][edge.c] = 0 }
  }
  return state
}

@Test func fillsTheAreaByStretchingCellsUpToTheCap() {
  // Tall portrait area: full width, cells stretched up to 1.2x tall.
  let portrait = BoardGeometry(fitting: CGSize(width: 390, height: 700), rows: 6, columns: 6)
  #expect(portrait.cellWidth == 61)
  #expect(portrait.cellHeight == 73)
  #expect(portrait.size.width <= 390 && portrait.size.height <= 700)

  // Slightly tall area: stretches only as far as the space goes.
  let snug = BoardGeometry(fitting: CGSize(width: 390, height: 450), rows: 6, columns: 6)
  #expect(snug.cellWidth == 61)
  #expect(snug.cellHeight == 71)

  // Landscape: cells stretch sideways instead.
  let landscape = BoardGeometry(fitting: CGSize(width: 800, height: 300), rows: 6, columns: 6)
  #expect(landscape.cellHeight == 46)
  #expect(landscape.cellWidth == 55)
  #expect(landscape.cell == 46, "lines and touch reach follow the shorter side")
}

@Test func stretchedCellsStillResolveTheRightLine() {
  // 50 wide x 75 tall cells: H lines every 75pt, V lines every 50pt.
  let tall = BoardGeometry(rows: 4, columns: 4, cellWidth: 50, cellHeight: 75, pad: 10)
  #expect(tall.point(1, 1) == CGPoint(x: 60, y: 85))
  #expect(tall.resolve(CGPoint(x: 85, y: 88), in: board()) == .h(1, 1))
  #expect(tall.resolve(CGPoint(x: 62, y: 120), in: board()) == .v(1, 1))
  // Mid-box the side lines (25pt) are much closer than the top/bottom
  // ones (37pt), so a vertical line is picked, never a horizontal one.
  #expect(tall.resolve(CGPoint(x: 85, y: 122), in: board())?.orient == .v)
}

@Test func aTouchOnAFreeLinePicksIt() {
  #expect(geo.resolve(CGPoint(x: 35, y: 12), in: board()) == .h(0, 0))
  #expect(geo.resolve(CGPoint(x: 62, y: 85), in: board()) == .v(1, 1))
}

@Test func aTouchOnAClaimedLineDoesNotGrabANeighbor() {
  // Right on the claimed top edge of box (0,0); the free left/right and
  // lower edges are all well within reach, but the player aimed at the
  // taken line.
  let state = board(claiming: [.h(0, 0)])
  #expect(geo.resolve(CGPoint(x: 35, y: 13), in: state) == nil)
}

@Test func aTouchAtADotStillReachesTheFreeLineThere() {
  // Dot (1,1) at (60,60): V(0,1) above it is claimed, H(1,1) to its
  // right is free. Just above-right of the dot the claimed line is a
  // hair closer (1pt vs 3pt) -- a near-tie, so the free line wins.
  let state = board(claiming: [.v(0, 1)])
  #expect(geo.resolve(CGPoint(x: 61, y: 57), in: state) == .h(1, 1))
}

@Test func outerEdgesWorkFromTheMargin() {
  #expect(geo.resolve(CGPoint(x: 35, y: 2), in: board()) == .h(0, 0))
  #expect(geo.resolve(CGPoint(x: 2, y: 140), in: board()) == .v(2, 0))
}

@Test func nothingOutOfReach() {
  let state = board(claiming: [.h(1, 1), .h(2, 1), .v(1, 1), .v(1, 2)])
  // Center of a fully fenced box: the nearest free line is a full cell away.
  #expect(geo.resolve(CGPoint(x: 85, y: 85), in: state) == nil)
}

@Test func thePickIsStickyUntilAnotherLineIsClearlyCloser() {
  let state = board()
  // Inside box (1,1) near its top-left corner: top H(1,1) at y=60, left
  // V(1,1) at x=60. Slightly closer to the left line...
  let p = CGPoint(x: 70, y: 72)
  #expect(geo.resolve(p, in: state) == .v(1, 1))
  // ...but a finger that started on the top line keeps it.
  #expect(geo.resolve(p, in: state, keeping: .h(1, 1)) == .h(1, 1))
  // Slide clearly toward the left line and it takes over.
  #expect(geo.resolve(CGPoint(x: 63, y: 80), in: state, keeping: .h(1, 1)) == .v(1, 1))
  // A sticky pick that got claimed meanwhile is dropped.
  #expect(geo.resolve(p, in: board(claiming: [.h(1, 1)]), keeping: .h(1, 1)) == .v(1, 1))
}
