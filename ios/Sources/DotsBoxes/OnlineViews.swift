// Waiting on the relay (random queue / creating / joining) and the
// private-room lobby.

import SwiftUI
import UIKit
import DotsCore

struct WaitingView: View {
  @Environment(AppModel.self) private var model
  let title: String
  var code: String?
  var detail: String?

  var body: some View {
    ScreenContainer {
      Panel {
        VStack(spacing: 16) {
          ProgressView()
            .controlSize(.large)
            .tint(Theme.blue)
            .padding(.top, 8)
          Text(title)
            .font(.system(size: 17, weight: .semibold))
            .multilineTextAlignment(.center)
          if let code {
            Text(code)
              .font(.system(size: 28, weight: .black, design: .monospaced))
              .tracking(4)
          }
          if let detail {
            Hint(detail)
          }
          Button("Cancel") { model.cancelWaiting() }
            .buttonStyle(.dotsSecondary)
        }
        .frame(maxWidth: .infinity)
      }
    }
  }
}

struct LobbyView: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    ScreenContainer {
      Panel {
        ScreenTitle("Waiting Room")
        if let match = model.match, let info = match.online {
          VStack(spacing: 4) {
            Text("ROOM CODE")
              .font(.system(size: 12, weight: .bold))
              .tracking(0.7)
              .foregroundStyle(Theme.muted)
            Text(info.code)
              .font(.system(size: 36, weight: .black, design: .monospaced))
              .tracking(6)
              .textSelection(.enabled)
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 4)

          HStack(spacing: 8) {
            if let url = model.inviteURL {
              ShareLink(item: url, subject: Text("Dots & Boxes"), message: Text("Join my Dots & Boxes game! Room code \(info.code)")) {
                Label("Invite", systemImage: "square.and.arrow.up")
              }
              .buttonStyle(.dotsSecondary)
            }
            Button {
              UIPasteboard.general.string = info.code
              model.showToast("Room code copied", kind: .info)
            } label: {
              Label("Copy Code", systemImage: "doc.on.doc")
            }
            .buttonStyle(.dotsSecondary)
          }
          Hint("Friends type the code in the app, or open the invite link in any browser.")
            .padding(.bottom, 4)

          VStack(spacing: 8) {
            ForEach(match.players) { player in
              LobbyPlayerRow(player: player)
            }
          }
          Hint("\(match.players.count) of \(info.config.players) players · \(info.config.rows)×\(info.config.columns)\(info.config.turnTimerSec.map { $0 > 0 ? " · \($0)s turns" : "" } ?? "")")

          if info.isHost {
            Button("Start Game") { model.startOnlineGame() }
              .buttonStyle(.dotsPrimary)
              .disabled(match.players.count < 2)
            Hint("Starts by itself once the room is full.")
          } else {
            Hint("Waiting for the host to start…")
              .padding(.vertical, 6)
          }
        }
        Button("Leave") { model.leaveGame() }
          .buttonStyle(.dotsSecondary)
      }
    }
  }
}

private struct LobbyPlayerRow: View {
  @Environment(AppModel.self) private var model
  let player: Player

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    HStack(spacing: 8) {
      Circle()
        .fill(Theme.player(model.colorIndex(forSeat: player.seat)))
        .frame(width: 10, height: 10)
      Text(model.displayName(for: player))
        .lineLimit(1)
      Spacer()
      Text(!player.isConnected ? "reconnecting…" : player.seat == 0 ? "host" : "")
        .font(.system(size: 12))
        .foregroundStyle(Theme.muted)
    }
    .padding(.horizontal, 14)
    .frame(minHeight: 44)
    .background(Theme.panel2, in: shape)
    .overlay(shape.strokeBorder(Theme.border, lineWidth: 1))
  }
}
