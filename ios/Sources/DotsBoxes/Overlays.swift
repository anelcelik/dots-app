// Things drawn over whatever screen is up: the result sheet (over the
// finished board, like the web's #result-modal), toasts, and About.

import SwiftUI
import DotsCore

struct ResultOverlay: View {
  @Environment(AppModel.self) private var model
  let result: ResultSummary

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
    ZStack(alignment: .bottom) {
      Color.black.opacity(0.72)
        .ignoresSafeArea()
      VStack(alignment: .leading, spacing: 7) {
        Text(result.headline)
          .font(.system(size: 26, weight: .heavy))
          .tracking(-0.7)
          .padding(.bottom, 4)
        ForEach(result.rows) { row in
          HStack(spacing: 8) {
            Circle()
              .fill(Theme.player(row.colorIndex))
              .frame(width: 10, height: 10)
            Text(row.name)
              .lineLimit(1)
            Spacer()
            Text("\(row.score)")
              .font(.system(size: 18, weight: .heavy))
              .monospacedDigit()
          }
          .padding(12)
          .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        HStack(spacing: 9) {
          Button(result.playAgainTitle) { model.playAgain() }
            .buttonStyle(.dotsPrimary)
          Button("Menu") { model.backToMenu() }
            .buttonStyle(.dotsSecondary)
        }
        .padding(.top, 9)
      }
      .padding(20)
      .frame(maxWidth: 520)
      .background(Theme.sheet, in: shape)
      .overlay(shape.strokeBorder(Theme.buttonBorder, lineWidth: 1))
      .shadow(color: .black.opacity(0.45), radius: 40, y: 25)
      .padding(14)
    }
  }
}

struct ToastView: View {
  let toast: Toast

  var body: some View {
    Text(toast.message)
      .font(.system(size: 14, weight: .bold))
      .multilineTextAlignment(.center)
      .foregroundStyle(.white)
      .padding(.horizontal, 16)
      .padding(.vertical, 10)
      .background(toast.kind == .error ? Theme.danger : Theme.blue, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
      .padding(.horizontal, 24)
      .padding(.top, 6)
      .allowsHitTesting(false)
      .accessibilityAddTraits(.updatesFrequently)
  }
}

/// Settings (vibration) on top, then the About / privacy notes.
struct SettingsView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss

  private var version: String {
    let info = Bundle.main.infoDictionary
    let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
    let build = info?["CFBundleVersion"] as? String ?? "1"
    return "Version \(short) (\(build))"
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        ScreenTitle("Settings")
        Toggle(isOn: Binding(get: { model.hapticsEnabled }, set: { model.setHapticsEnabled($0) })) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Vibration")
              .font(.system(size: 16, weight: .semibold))
            Text("Taps, captures and wins")
              .font(.system(size: 13))
              .foregroundStyle(Theme.muted)
          }
        }
        .tint(Theme.blue)
        .padding(14)
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))

        FieldLabel("About")
        Text("Made by [celikovic.xyz](https://celikovic.xyz). Also playable in any browser at [dots.simplegames.xyz](https://dots.simplegames.xyz).")
          .tint(Theme.blue)
        FieldLabel("Contact")
        Text("Questions, a bug, or a player with a rude name? Write to [info@celikovic.xyz](mailto:info@celikovic.xyz). Rude names are hidden automatically and show as \"Player 2\".")
          .tint(Theme.blue)
        FieldLabel("Privacy")
        VStack(alignment: .leading, spacing: 8) {
          bullet("No accounts, no sign-up — just a name you type in.")
          bullet("Your name is stored only on this device.")
          bullet("Offline games (Play vs Bot, Pass & Play) never touch the network.")
          bullet("Online games pass through a relay server that never writes anything to disk and never logs who played, what moves were made, or who won.")
          bullet("No analytics, no ads, no tracking.")
        }
        Text(version)
          .font(.system(size: 12))
          .foregroundStyle(Theme.muted)
          .padding(.top, 6)
        Button("Close") { dismiss() }
          .buttonStyle(.dotsSecondary)
          .padding(.top, 4)
      }
      .padding(20)
    }
    .presentationDetents([.medium, .large])
    .presentationBackground(Theme.sheet)
    .presentationDragIndicator(.visible)
  }

  private func bullet(_ text: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text("•").foregroundStyle(Theme.muted)
      Text(text)
        .font(.system(size: 14))
        .foregroundStyle(Theme.muted)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}
