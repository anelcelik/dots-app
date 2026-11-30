// The game screen, shared by every mode. Built to give the board every
// point it can get: one slim header row (leave, whose turn, timer), one
// row of compact score chips, and the board filling everything left.
// Landscape moves the header and chips into a narrow sidebar.

import SwiftUI
import DotsCore

struct GameView: View {
  @Environment(AppModel.self) private var model
  @State private var confirmLeave = false

  var body: some View {
    GeometryReader { geo in
      if geo.size.width > geo.size.height {
        HStack(spacing: 12) {
          VStack(alignment: .leading, spacing: 10) {
            header
            banner
            ScrollView {
              Scoreboard(vertical: true)
            }
            .scrollBounceBehavior(.basedOnSize)
          }
          .frame(width: min(250, geo.size.width * 0.3))
          boardArea
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
      } else {
        VStack(spacing: 10) {
          header
          banner
          Scoreboard(vertical: false)
          boardArea
        }
        .padding(.horizontal, 8)
        .padding(.top, 4)
        .padding(.bottom, 6)
      }
    }
    .sensoryFeedback(trigger: model.match?.lastMove) { _, move in
      guard model.hapticsEnabled, let move else { return nil }
      if !move.boxes.isEmpty { return .impact(weight: .medium) }
      return move.by == model.viewerSeat || model.isSharedDevice ? .selection : nil
    }
    .sensoryFeedback(trigger: model.result) { _, result in
      model.hapticsEnabled && result != nil ? .success : nil
    }
    .confirmationDialog("Leave this game?", isPresented: $confirmLeave, titleVisibility: .visible) {
      Button("Leave", role: .destructive) { model.leaveGame() }
      Button("Keep Playing", role: .cancel) {}
    } message: {
      Text(model.match?.isOnline == true ? "You'll give up your seat in this game." : "This game will be lost.")
    }
  }

  private var header: some View {
    HStack(spacing: 10) {
      Button {
        if model.match?.state?.gameOver == true || model.match?.state?.edgesClaimed == 0 {
          model.leaveGame()
        } else {
          confirmLeave = true
        }
      } label: {
        Image(systemName: "xmark")
          .font(.system(size: 15, weight: .bold))
          .frame(width: 40, height: 40)
      }
      .buttonStyle(IconButtonStyle())
      .accessibilityLabel("Leave game")

      VStack(alignment: .leading, spacing: 1) {
        Text(model.statusTitle)
          .font(.system(size: 17, weight: .heavy))
        Text(model.statusSubtitle.isEmpty ? " " : model.statusSubtitle)
          .font(.system(size: 12))
          .foregroundStyle(Theme.muted)
      }
      .lineLimit(1)
      .minimumScaleFactor(0.8)

      Spacer(minLength: 4)

      TimelineView(.periodic(from: .now, by: 0.25)) { context in
        if let timer = model.timerBadge(at: context.date) {
          Pill(text: timer.text, urgent: timer.urgent)
        }
      }
      if let left = model.boxesLeft {
        // Every point still up for grabs; ticks down as boxes are scored.
        Pill(text: "\(left) left", systemImage: "square.grid.2x2")
          .animation(.snappy, value: left)
          .accessibilityLabel("\(left) \(left == 1 ? "box" : "boxes") left")
      }
    }
  }

  @ViewBuilder
  private var banner: some View {
    if let banner = model.match?.reconnectBanner {
      Text(banner)
        .font(.system(size: 12, weight: .bold))
        .foregroundStyle(Theme.orange)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.warnFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
  }

  private var boardArea: some View {
    Group {
      if let snapshot = boardSnapshot {
        BoardView(snapshot: snapshot, haptics: model.hapticsEnabled) { model.tap($0) }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var boardSnapshot: BoardSnapshot? {
    guard let match = model.match, let state = match.state else { return nil }
    return BoardSnapshot(
      state: state,
      seatColors: (0..<state.config.players).map { model.colorIndex(forSeat: $0) },
      labels: model.boxLabels,
      highlight: match.highlightEdge,
      lastMove: match.lastMove,
      pending: match.pendingEdge,
      interactive: model.isLocalTurn
    )
  }
}

private struct Pill: View {
  let text: String
  var systemImage: String?
  var urgent = false

  var body: some View {
    HStack(spacing: 4) {
      if let systemImage {
        Image(systemName: systemImage)
          .font(.system(size: 10, weight: .bold))
      }
      Text(text)
        .monospacedDigit()
        .contentTransition(.numericText())
    }
    .font(.system(size: 12, weight: .heavy))
    .foregroundStyle(urgent ? Theme.orange : Theme.badgeText)
    .padding(.horizontal, 10)
    .padding(.vertical, 7)
    .background(urgent ? Theme.warnFill : Theme.badgeFill, in: Capsule())
    .fixedSize()
  }
}

private struct IconButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    configuration.label
      .foregroundStyle(.white)
      .background(Theme.buttonFill, in: shape)
      .overlay(shape.strokeBorder(Theme.buttonBorder, lineWidth: 1))
      .contentShape(shape)
      .scaleEffect(configuration.isPressed ? 0.94 : 1)
      .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
  }
}

/// Every player's color, name and score. One row of equal chips in
/// portrait (they shrink for 3-4 players), a column in landscape.
private struct Scoreboard: View {
  @Environment(AppModel.self) private var model
  let vertical: Bool

  var body: some View {
    let players = model.match?.players ?? []
    let compact = !vertical && players.count > 2
    if vertical {
      VStack(spacing: 8) {
        ForEach(players) { PlayerChip(player: $0, compact: false) }
      }
    } else {
      HStack(spacing: 8) {
        ForEach(players) { PlayerChip(player: $0, compact: compact) }
      }
    }
  }
}

private struct PlayerChip: View {
  @Environment(AppModel.self) private var model
  let player: Player
  let compact: Bool

  var body: some View {
    let color = Theme.player(model.colorIndex(forSeat: player.seat))
    let state = model.match?.state
    let isTurn = state.map { !$0.gameOver && $0.currentPlayer == player.seat } ?? false
    let score = state.flatMap { $0.scores.indices.contains(player.seat) ? $0.scores[player.seat] : nil } ?? 0
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    let avatar: CGFloat = compact ? 24 : 30

    HStack(spacing: compact ? 6 : 8) {
      Text(AppModel.initial(player.name))
        .font(.system(size: compact ? 12 : 14, weight: .black))
        .foregroundStyle(Theme.boxLabel)
        .frame(width: avatar, height: avatar)
        .background(color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      VStack(alignment: .leading, spacing: 0) {
        Text(model.legendName(for: player))
          .font(.system(size: compact ? 11 : 13, weight: .semibold))
          .foregroundStyle(isTurn ? Theme.text : Theme.muted)
          .lineLimit(1)
          .minimumScaleFactor(0.85)
        Text("\(score)")
          .font(.system(size: compact ? 17 : 20, weight: .black))
          .monospacedDigit()
          .contentTransition(.numericText())
          .animation(.snappy, value: score)
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, compact ? 7 : 10)
    .padding(.vertical, 6)
    .frame(maxWidth: .infinity)
    .background(Theme.panel, in: shape)
    .overlay(shape.strokeBorder(isTurn ? color : Theme.border, lineWidth: isTurn ? 2 : 1))
    .shadow(color: isTurn ? color.opacity(0.25) : .clear, radius: 10, y: 4)
    .opacity(player.isConnected ? 1 : 0.5)
    .animation(.easeOut(duration: 0.22), value: isTurn)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(model.displayName(for: player)), \(score) \(score == 1 ? "box" : "boxes")\(isTurn ? ", playing now" : "")")
  }
}
