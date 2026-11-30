// Name entry, mode select and How to Play -- the web's #screen-name,
// #screen-mode and #screen-howto.

import SwiftUI
import DotsCore

struct NameView: View {
  @Environment(AppModel.self) private var model
  @State private var name = ""
  @FocusState private var focused: Bool

  var body: some View {
    ScreenContainer {
      Panel {
        Wordmark()
        Text("No account. No sign-up. Just play.")
          .font(.system(size: 13))
          .foregroundStyle(Theme.muted)
          .padding(.bottom, 8)
        FieldLabel("Choose your name")
        TextField("", text: $name, prompt: Text("PixelFox").foregroundStyle(Theme.muted.opacity(0.6)))
          .font(.system(size: 17))
          .textInputAutocapitalization(.words)
          .autocorrectionDisabled()
          .submitLabel(.done)
          .focused($focused)
          .onSubmit(submit)
          .onChange(of: name) { _, new in
            if new.count > 16 { name = String(new.prefix(16)) }
          }
          .modifier(InputField())
        Button("Continue", action: submit)
          .buttonStyle(.dotsPrimary)
          .padding(.top, 6)
      }
    }
    .onAppear {
      name = model.playerName ?? ""
      focused = model.playerName == nil
    }
  }

  private func submit() {
    model.submitName(name)
  }
}

struct ModeView: View {
  @Environment(AppModel.self) private var model
  @Binding var showSettings: Bool

  var body: some View {
    let online = model.isNetworkAvailable
    ScreenContainer {
      Panel {
        Wordmark(size: 26)
        Text("Hey \(model.displayPlayerName) 👋")
          .foregroundStyle(Theme.muted)
          .padding(.bottom, 4)

        SectionHeader(title: "Online", note: online ? nil : "No connection")
        Button("Play Random") { model.playRandom() }
          .buttonStyle(DotsButtonStyle(kind: online ? .primary : .secondary))
          .disabled(!online)
        Button("Play With Friends") { model.navigate(to: .friends) }
          .buttonStyle(.dotsSecondary)
          .disabled(!online)

        SectionHeader(title: "Offline", note: nil)
        Button("Play vs Bot") { model.navigate(to: .botSetup) }
          .buttonStyle(DotsButtonStyle(kind: online ? .secondary : .primary))
        Button("Pass & Play") { model.navigate(to: .localSetup) }
          .buttonStyle(.dotsSecondary)

        HStack {
          LinkButton("How to Play") { model.navigate(to: .howTo) }
          Spacer()
          LinkButton("Settings") { showSettings = true }
          Spacer()
          LinkButton("Change name") { model.navigate(to: .name) }
        }
        .padding(.top, 6)
      }
    }
  }
}

private struct SectionHeader: View {
  let title: String
  let note: String?

  var body: some View {
    HStack(alignment: .firstTextBaseline) {
      FieldLabel(title)
      Spacer()
      if let note {
        Label(note, systemImage: "wifi.slash")
          .font(.system(size: 11, weight: .bold))
          .foregroundStyle(Theme.orange)
      }
    }
  }
}

struct HowToView: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    ScreenContainer {
      Panel {
        ScreenTitle("How to Play")
        Text("Players take turns claiming an edge between two dots. Complete the 4th edge of a box and it's yours — you score a point and get another turn. When every box is claimed, whoever has the most boxes wins.")
          .foregroundStyle(Theme.text.opacity(0.9))
          .fixedSize(horizontal: false, vertical: true)

        FieldLabel("Modes")
        ModeRow(title: "Play Random", detail: "Get matched with whoever's online right now. If nobody turns up, you'll play a bot instead.")
        ModeRow(title: "Play With Friends", detail: "Create a room and share its code or link. Friends can join from the app or any browser.")
        ModeRow(title: "Play vs Bot", detail: "Up to three bots, Easy to Hard. Works with no internet.")
        ModeRow(title: "Pass & Play", detail: "2–4 players on one phone, with an optional turn timer. Works with no internet.")

        FieldLabel("Tip")
        Text("Touch near a line to preview it, slide to adjust, and lift to claim it.")
          .foregroundStyle(Theme.text.opacity(0.9))
          .fixedSize(horizontal: false, vertical: true)

        Button("Back") { model.navigate(to: .mode) }
          .buttonStyle(.dotsSecondary)
          .padding(.top, 8)
      }
    }
  }
}

private struct ModeRow: View {
  let title: String
  let detail: String

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title).font(.system(size: 15, weight: .heavy))
      Text(detail)
        .font(.system(size: 14))
        .foregroundStyle(Theme.muted)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}
