// Canvas board renderer: draws a GameState and reports which edge was
// played. Port of board.js -- no game rules here, it only draws what
// it's given. Fills whatever space it's offered with the largest board
// that fits.
//
// Touch: finger down highlights the line it means (BoardGeometry.resolve
// -- see there for the rules), sliding moves the highlight, lifting
// claims exactly the highlighted line. A light tick plays whenever the
// highlight jumps to another line, so the switch can be felt under the
// finger that's covering it.
//
// Two layers: a static one holding every settled box/edge/dot, redrawn
// only when the position changes, and a live one on an animation
// timeline for the handful of things that move (the newest move's pop,
// the opponent-move glow, the touch preview).

import SwiftUI
import DotsCore

/// The game's edge (a line between two dots) -- spelled out because
/// SwiftUI has its own `Edge` (top/bottom/leading/trailing).
typealias BoardEdge = DotsCore.Edge

struct BoardSnapshot: Equatable {
  var state: GameState
  /// Per seat: index into Theme.player, relative to the viewer.
  var seatColors: [Int]
  var labels: [String]
  var highlight: BoardEdge?
  var lastMove: LastMove?
  var pending: BoardEdge?
  var interactive: Bool
}

struct BoardView: View {
  let snapshot: BoardSnapshot
  var haptics = true
  let onTap: (BoardEdge) -> Void

  @State private var preview: BoardEdge?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let config = snapshot.state.config
    GeometryReader { geo in
      let geometry = BoardGeometry(fitting: geo.size, rows: config.rows, columns: config.columns)
      ZStack {
        StaticBoardLayer(snapshot: snapshot, geometry: geometry)
          .equatable()
        TimelineView(.animation) { timeline in
          Canvas { context, _ in
            BoardPainter(snapshot: snapshot, geometry: geometry)
              .drawLive(in: &context, now: timeline.date, preview: preview, reduceMotion: reduceMotion)
          }
        }
        .allowsHitTesting(false)
      }
      .frame(width: geometry.size.width, height: geometry.size.height)
      .background(Theme.boardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.boardBorder, lineWidth: 1))
      .contentShape(Rectangle())
      .gesture(dragGesture(geometry))
      .onContinuousHover { phase in
        // iPad pointer: preview on hover, same as the web's mouse preview.
        switch phase {
        case .active(let location): track(location, geometry)
        case .ended: preview = nil
        }
      }
      .frame(width: geo.size.width, height: geo.size.height)
    }
    .onChange(of: snapshot.interactive) { _, interactive in
      if !interactive { preview = nil }
    }
    .sensoryFeedback(trigger: preview) { old, new in
      haptics && old != nil && new != nil ? .selection : nil
    }
    .accessibilityElement()
    .accessibilityLabel("Game board, \(config.rows) by \(config.columns)")
  }

  private func track(_ location: CGPoint, _ geometry: BoardGeometry) {
    preview = snapshot.interactive ? geometry.resolve(location, in: snapshot.state, keeping: preview) : nil
  }

  private func dragGesture(_ geometry: BoardGeometry) -> some Gesture {
    DragGesture(minimumDistance: 0)
      .onChanged { value in track(value.location, geometry) }
      .onEnded { value in
        track(value.location, geometry)
        let edge = preview
        preview = nil
        if snapshot.interactive, let edge { onTap(edge) }
      }
  }
}

private struct StaticBoardLayer: View, Equatable {
  let snapshot: BoardSnapshot
  let geometry: BoardGeometry

  // Only what the static layer actually draws -- a preview or turn
  // change must not trigger a full redraw.
  nonisolated static func == (a: Self, b: Self) -> Bool {
    a.geometry == b.geometry
      && a.snapshot.state == b.snapshot.state
      && a.snapshot.seatColors == b.snapshot.seatColors
      && a.snapshot.labels == b.snapshot.labels
      && a.snapshot.lastMove == b.snapshot.lastMove
      && a.snapshot.highlight == b.snapshot.highlight
  }

  var body: some View {
    Canvas { context, _ in
      BoardPainter(snapshot: snapshot, geometry: geometry).drawStatic(in: &context)
    }
  }
}

// MARK: - Drawing

private struct BoardPainter {
  let snapshot: BoardSnapshot
  let geometry: BoardGeometry

  private var state: GameState { snapshot.state }

  private func color(forSeat seat: Int) -> Color {
    Theme.player(snapshot.seatColors.indices.contains(seat) ? snapshot.seatColors[seat] : seat)
  }

  private func label(forSeat seat: Int) -> String {
    snapshot.labels.indices.contains(seat) ? snapshot.labels[seat] : "?"
  }

  private var lineStyle: StrokeStyle {
    StrokeStyle(lineWidth: geometry.lineWidth, lineCap: .round)
  }

  /// Edges the live layer owns this frame; the static layer skips them.
  private var liveEdges: Set<BoardEdge> {
    var edges = Set<BoardEdge>()
    if let edge = snapshot.lastMove?.edge { edges.insert(edge) }
    if let edge = snapshot.highlight { edges.insert(edge) }
    return edges
  }

  private func segment(_ edge: BoardEdge) -> Path {
    let (a, b) = geometry.endpoints(edge)
    var path = Path()
    path.move(to: a)
    path.addLine(to: b)
    return path
  }

  func drawStatic(in ctx: inout GraphicsContext) {
    let rows = state.config.rows, columns = state.config.columns
    let liveBoxes = Set(snapshot.lastMove?.boxes ?? [])
    let liveEdges = liveEdges
    var labels: [Int: GraphicsContext.ResolvedText] = [:]

    // Boxes (bottom layer).
    for r in 0..<rows {
      for c in 0..<columns {
        let idx = r * columns + c
        let owner = state.boxes[idx]
        guard owner != -1, !liveBoxes.contains(idx) else { continue }
        drawBox(in: &ctx, r: r, c: c, owner: owner, scale: 1, opacity: 0.86, labelScale: 1, labelOpacity: 1, labels: &labels)
      }
    }

    // Edges: one path for the open grid, one per owner so each color's
    // glow is a single shadowed layer rather than hundreds.
    var open = Path()
    var claimed: [Int: Path] = [:]
    func add(_ edge: BoardEdge) {
      let owner = state.owner(of: edge)
      if owner != -1 && liveEdges.contains(edge) { return }
      let (a, b) = geometry.endpoints(edge)
      if owner == -1 {
        open.move(to: a)
        open.addLine(to: b)
      } else {
        claimed[owner, default: Path()].move(to: a)
        claimed[owner]?.addLine(to: b)
      }
    }
    for r in 0...rows {
      for c in 0..<columns { add(.h(r, c)) }
    }
    for r in 0..<rows {
      for c in 0...columns { add(.v(r, c)) }
    }
    ctx.stroke(open, with: .color(Theme.grid), style: lineStyle)
    for owner in claimed.keys.sorted() {
      guard let path = claimed[owner] else { continue }
      let color = color(forSeat: owner)
      let style = lineStyle
      ctx.drawLayer { layer in
        layer.addFilter(.shadow(color: color.opacity(0.4), radius: 5))
        layer.stroke(path, with: .color(color), style: style)
      }
    }

    // Dots (top layer).
    var dots = Path()
    for r in 0...rows {
      for c in 0...columns { addDot(to: &dots, geometry.point(r, c)) }
    }
    ctx.fill(dots, with: .color(Theme.dot))
  }

  func drawLive(in ctx: inout GraphicsContext, now: Date, preview: BoardEdge?, reduceMotion: Bool) {
    var labels: [Int: GraphicsContext.ResolvedText] = [:]
    var touchedDots = Path()
    let columns = state.config.columns
    let age = snapshot.lastMove.map { reduceMotion ? 10 : now.timeIntervalSince($0.at) } ?? 10
    // 1.1s breathing cycle for the opponent-move glow (lastBotGlow).
    let wave = reduceMotion ? 0 : 0.5 - 0.5 * cos(2 * .pi * now.timeIntervalSinceReferenceDate / 1.1)

    // Newest boxes pop in (boxClaim / boxLabelPop).
    if let move = snapshot.lastMove {
      for idx in move.boxes where state.boxes.indices.contains(idx) {
        let owner = state.boxes[idx]
        guard owner != -1 else { continue }
        let box = Self.boxPop(min(1, age / 0.38))
        let text = Self.labelPop(min(1, age / 0.32))
        drawBox(in: &ctx, r: idx / columns, c: idx % columns, owner: owner,
                scale: box.scale, opacity: box.opacity, labelScale: text.scale, labelOpacity: text.opacity, labels: &labels)
      }
    }

    // Newest edge: claim pulse, or the stronger glowing "they just
    // played this" treatment when it's someone else's move.
    for edge in liveEdges where DotsEngine.isValidEdge(edge, in: state.config) && state.isClaimed(edge) {
      let color = color(forSeat: state.owner(of: edge))
      let path = segment(edge)
      if edge == snapshot.highlight {
        let style = StrokeStyle(lineWidth: geometry.lineWidth * 1.75, lineCap: .round)
        ctx.drawLayer { layer in
          layer.opacity = 1 - 0.45 * wave
          layer.addFilter(.shadow(color: .white.opacity(0.95), radius: 2))
          layer.addFilter(.shadow(color: .white.opacity(0.55), radius: 9))
          layer.stroke(path, with: .color(color), style: style)
        }
      } else {
        let claim = Self.edgeClaim(min(1, age / 0.34))
        let style = StrokeStyle(lineWidth: geometry.lineWidth * claim.width, lineCap: .round)
        ctx.drawLayer { layer in
          layer.opacity = claim.opacity
          layer.addFilter(.shadow(color: color.opacity(0.42), radius: 5))
          layer.stroke(path, with: .color(color), style: style)
        }
      }
      let (a, b) = geometry.endpoints(edge)
      addDot(to: &touchedDots, a)
      addDot(to: &touchedDots, b)
    }

    // An online move on its way to the relay: show it right away, faded.
    if let pending = snapshot.pending, DotsEngine.isValidEdge(pending, in: state.config), !state.isClaimed(pending) {
      ctx.stroke(segment(pending), with: .color(Theme.blue.opacity(0.6)), style: StrokeStyle(lineWidth: geometry.lineWidth * 1.25, lineCap: .round))
      let (a, b) = geometry.endpoints(pending)
      addDot(to: &touchedDots, a)
      addDot(to: &touchedDots, b)
    }

    // Touch preview: the line lifting the finger would claim. Drawn in
    // the mover's color with a soft halo so it reads past the finger.
    if let preview, preview != snapshot.pending, DotsEngine.isValidEdge(preview, in: state.config), !state.isClaimed(preview) {
      let path = segment(preview)
      let mover = color(forSeat: state.currentPlayer)
      let style = StrokeStyle(lineWidth: geometry.lineWidth * 1.5, lineCap: .round)
      ctx.drawLayer { layer in
        layer.addFilter(.shadow(color: mover.opacity(0.7), radius: 8))
        layer.stroke(path, with: .color(mover.opacity(0.85)), style: style)
      }
      let (a, b) = geometry.endpoints(preview)
      addDot(to: &touchedDots, a)
      addDot(to: &touchedDots, b)
    }

    ctx.fill(touchedDots, with: .color(Theme.dot))

    // Marker dot on the opponent's move (last-bot-marker).
    if let edge = snapshot.highlight, DotsEngine.isValidEdge(edge, in: state.config), state.isClaimed(edge) {
      let (a, b) = geometry.endpoints(edge)
      let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
      let radius = geometry.lineWidth * (1.3 + 0.6 * wave)
      let circle = Path(ellipseIn: CGRect(x: mid.x - radius, y: mid.y - radius, width: radius * 2, height: radius * 2))
      var marker = ctx
      marker.opacity = 1 - 0.28 * wave
      marker.fill(circle, with: .color(.white))
      marker.stroke(circle, with: .color(color(forSeat: state.owner(of: edge))), lineWidth: geometry.lineWidth * 0.4)
    }
  }

  private func addDot(to path: inout Path, _ p: CGPoint) {
    let r = geometry.dotRadius
    path.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
  }

  private func drawBox(in ctx: inout GraphicsContext, r: Int, c: Int, owner: Int,
                       scale: CGFloat, opacity: Double, labelScale: CGFloat, labelOpacity: Double,
                       labels: inout [Int: GraphicsContext.ResolvedText]) {
    let rect = geometry.boxRect(r, c)
    guard rect.width > 0, rect.height > 0 else { return }
    let center = CGPoint(x: rect.midX, y: rect.midY)

    var box = ctx
    box.translateBy(x: center.x, y: center.y)
    box.scaleBy(x: scale, y: scale)
    box.opacity = opacity
    let local = rect.offsetBy(dx: -center.x, dy: -center.y)
    box.fill(Path(roundedRect: local, cornerRadius: min(6, min(rect.width, rect.height) * 0.12)), with: .color(color(forSeat: owner)))

    // Owner's initial, so ownership never depends on color alone.
    let text = label(forSeat: owner)
    let resolved = labels[owner] ?? ctx.resolve(
      Text(text)
        .font(.system(size: max(8, geometry.cell * (text.count > 1 ? 0.26 : 0.32)), weight: .black))
        .foregroundStyle(Theme.boxLabel)
    )
    labels[owner] = resolved
    var label = ctx
    label.translateBy(x: center.x, y: center.y)
    label.scaleBy(x: labelScale, y: labelScale)
    label.opacity = labelOpacity
    label.draw(resolved, at: .zero, anchor: .center)
  }

  // ---- Keyframes, matching styles.css ----

  // cubic-bezier(.22, 1, .36, 1) is close to an ease-out-quart.
  private static func ease(_ t: Double) -> Double { 1 - pow(1 - t, 4) }

  private static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

  // @keyframes boxClaim: 0% scale .78 / 0, 65% 1.035 / .96, 100% 1 / .86
  static func boxPop(_ t: Double) -> (scale: CGFloat, opacity: Double) {
    let p = ease(max(0, t))
    if p < 0.65 {
      let k = p / 0.65
      return (lerp(0.78, 1.035, k), lerp(0, 0.96, k))
    }
    let k = (p - 0.65) / 0.35
    return (lerp(1.035, 1, k), lerp(0.96, 0.86, k))
  }

  // @keyframes boxLabelPop: 0% .75 / 0, 60% 1.08 / 1, 100% 1 / 1
  static func labelPop(_ t: Double) -> (scale: CGFloat, opacity: Double) {
    let p = ease(max(0, t))
    if p < 0.6 {
      let k = p / 0.6
      return (lerp(0.75, 1.08, k), k)
    }
    return (lerp(1.08, 1, (p - 0.6) / 0.4), 1)
  }

  // @keyframes edgeClaim (width as a multiple of the base line):
  // 0% 1x / .55, 45% 1.875x / 1, 100% 1.25x / 1
  static func edgeClaim(_ t: Double) -> (width: CGFloat, opacity: Double) {
    let p = ease(max(0, t))
    if p < 0.45 {
      let k = p / 0.45
      return (lerp(1, 1.875, k), lerp(0.55, 1, k))
    }
    return (lerp(1.875, 1.25, (p - 0.45) / 0.55), 1)
  }
}
