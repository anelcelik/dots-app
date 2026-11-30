// Board geometry in points: where every dot, edge and box sits for a
// given drawing area, and which edge a touch means. Pure math, kept here
// rather than in the SwiftUI layer so the touch rules are unit-tested.
//
// Touch resolution is nearest-edge-by-distance, as in board.js, with
// three rules on top that matter on a small phone board:
//   - A touch that is closest to an already-claimed line means nothing.
//     (Picking the nearest *free* line instead -- what board.js does --
//     turns a tap on a taken line into a claim of some neighbor the
//     player never aimed at.) The exception is a near-tie, which is what
//     a touch right at a dot looks like, so corners stay easy.
//   - While a finger is down the current pick is sticky: it only moves
//     to another edge once that edge is clearly closer, so the line
//     doesn't flicker between neighbors under a resting finger.
//   - Nothing beyond `reach` counts.

import Foundation
#if canImport(CoreGraphics)
import CoreGraphics // CGRect/CGPoint initializers on Apple platforms; Linux Foundation has them built in
#endif

public struct BoardGeometry: Equatable, Sendable {
  public let rows: Int
  public let columns: Int
  /// Spacing between dots. Cells may be rectangles: on a tall phone a
  /// square board would leave the screen half empty, so boxes stretch
  /// up to `maxStretch` taller than wide (or wider than tall in
  /// landscape) to fill it -- the game itself doesn't change.
  public let cellWidth: CGFloat
  public let cellHeight: CGFloat
  /// Margin between the outer grid lines and the board's frame, so outer
  /// lines and corner dots aren't clipped and outer edges stay hittable.
  public let pad: CGFloat
  public let lineWidth: CGFloat
  public let dotRadius: CGFloat
  /// Max touch-to-edge distance that still counts.
  public let reach: CGFloat

  public static let maxStretch: CGFloat = 1.2

  /// The shorter cell side -- what line widths, labels and touch
  /// tolerances scale with, so nothing reaches across to the next line.
  public var cell: CGFloat { min(cellWidth, cellHeight) }

  /// A free edge wins over a nearer claimed one only within this much.
  var tieSlack: CGFloat { cell * 0.15 }
  /// How much closer another edge must be to take over a sticky pick.
  var stickiness: CGFloat { cell * 0.12 }

  /// The largest board of `rows` x `columns` that fits in `size`.
  public init(fitting size: CGSize, rows: Int, columns: Int) {
    let pad: CGFloat = 12
    let byWidth: CGFloat = (size.width - pad * 2) / CGFloat(columns)
    let byHeight: CGFloat = (size.height - pad * 2) / CGFloat(rows)
    let longest: CGFloat = min(byWidth, byHeight) * Self.maxStretch
    let width: CGFloat = max(12, floor(min(byWidth, longest)))
    let height: CGFloat = max(12, floor(min(byHeight, longest)))
    self.init(rows: rows, columns: columns, cellWidth: width, cellHeight: height, pad: pad)
  }

  init(rows: Int, columns: Int, cell: CGFloat, pad: CGFloat) {
    self.init(rows: rows, columns: columns, cellWidth: cell, cellHeight: cell, pad: pad)
  }

  init(rows: Int, columns: Int, cellWidth: CGFloat, cellHeight: CGFloat, pad: CGFloat) {
    self.rows = rows
    self.columns = columns
    self.cellWidth = cellWidth
    self.cellHeight = cellHeight
    self.pad = pad
    let cell: CGFloat = min(cellWidth, cellHeight)
    // board.js holds lines at a constant ~7px so big boards don't go
    // hairline-thin; this also scales them down on tiny cells.
    lineWidth = min(9, max(3, cell * 0.115))
    dotRadius = max(lineWidth * 0.62, cell * 0.06)
    // Same cap as board.js: generous, but short of the next parallel line.
    reach = min(cell * 0.6, 52)
  }

  public var size: CGSize {
    let margin: CGFloat = pad * 2
    let width: CGFloat = cellWidth * CGFloat(columns) + margin
    let height: CGFloat = cellHeight * CGFloat(rows) + margin
    return CGSize(width: width, height: height)
  }

  public func point(_ r: Int, _ c: Int) -> CGPoint {
    let x: CGFloat = pad + CGFloat(c) * cellWidth
    let y: CGFloat = pad + CGFloat(r) * cellHeight
    return CGPoint(x: x, y: y)
  }

  public func endpoints(_ edge: Edge) -> (CGPoint, CGPoint) {
    edge.orient == .h
      ? (point(edge.r, edge.c), point(edge.r, edge.c + 1))
      : (point(edge.r, edge.c), point(edge.r + 1, edge.c))
  }

  public func boxRect(_ r: Int, _ c: Int) -> CGRect {
    let origin = point(r, c)
    let inset: CGFloat = lineWidth
    let width: CGFloat = cellWidth - inset * 2
    let height: CGFloat = cellHeight - inset * 2
    return CGRect(x: origin.x + inset, y: origin.y + inset, width: width, height: height)
  }

  /// Distance to the edge's segment, clamped to its extent -- a touch past
  /// an edge's end isn't "on" it just because it's on the same line.
  public func distance(from p: CGPoint, to edge: Edge) -> CGFloat {
    let (a, b) = endpoints(edge)
    if edge.orient == .h {
      let x = min(max(p.x, a.x), b.x)
      return hypot(p.x - x, p.y - a.y)
    }
    let y = min(max(p.y, a.y), b.y)
    return hypot(p.x - a.x, p.y - y)
  }

  /// The free edge a touch at `p` means, or nil. Pass the edge picked so
  /// far during this touch as `current` to keep the pick steady.
  public func resolve(_ p: CGPoint, in state: GameState, keeping current: Edge? = nil) -> Edge? {
    var nearestAny = CGFloat.infinity
    var bestFree: Edge?
    var bestFreeDistance = CGFloat.infinity
    func consider(_ edge: Edge) {
      let d = distance(from: p, to: edge)
      nearestAny = min(nearestAny, d)
      if d < bestFreeDistance && !state.isClaimed(edge) {
        bestFreeDistance = d
        bestFree = edge
      }
    }
    for r in 0...rows {
      for c in 0..<columns { consider(.h(r, c)) }
    }
    for r in 0..<rows {
      for c in 0...columns { consider(.v(r, c)) }
    }

    guard let bestFree, bestFreeDistance <= reach, bestFreeDistance <= nearestAny + tieSlack else { return nil }

    if let current, current != bestFree,
       DotsEngine.isValidEdge(current, in: state.config), !state.isClaimed(current) {
      let d = distance(from: p, to: current)
      if d <= reach && d <= nearestAny + tieSlack && d <= bestFreeDistance + stickiness { return current }
    }
    return bestFree
  }
}
