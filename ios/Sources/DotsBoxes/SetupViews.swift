// Setup screens: Play vs Bot, Pass & Play (both offline) and Play With
// Friends (online -- join by code, or create a private room with the same
// options as the web's #screen-room-setup).

import SwiftUI
import DotsCore

struct BotSetupView: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    @Bindable var model = model
    ScreenContainer {
      Panel {
        ScreenTitle("Play vs Bot")
        FieldLabel("Board Size")
        BoardSizePicker(setting: $model.botSetup.board)
        FieldLabel("Opponents")
        ChipPicker(options: SetupOptions.botCounts, selection: $model.botSetup.opponents) { $0 == 1 ? "1 bot" : "\($0) bots" }
        FieldLabel("Difficulty")
        ChipPicker(options: BotDifficulty.allCases, selection: $model.botSetup.difficulty) { $0.label }
        Hint("No internet needed.")
          .padding(.top, 6)
        Button("Start Game") { model.startBotGame() }
          .buttonStyle(.dotsPrimary)
        Button("Back") { model.navigate(to: .mode) }
          .buttonStyle(.dotsSecondary)
      }
    }
  }
}

struct LocalSetupView: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    @Bindable var model = model
    ScreenContainer {
      Panel {
        ScreenTitle("Pass & Play")
        FieldLabel("Board Size")
        BoardSizePicker(setting: $model.localSetup.board)
        FieldLabel("Players")
        ChipPicker(options: SetupOptions.playerCounts, selection: $model.localSetup.players) { "\($0)" }
        FieldLabel("Names")
        ForEach(0..<model.localSetup.players, id: \.self) { seat in
          HStack(spacing: 10) {
            Circle()
              .fill(Theme.player(seat))
              .frame(width: 12, height: 12)
            TextField("", text: $model.localSetup.names[seat], prompt: Text(model.defaultLocalName(seat: seat)).foregroundStyle(Theme.muted.opacity(0.6)))
              .textInputAutocapitalization(.words)
              .autocorrectionDisabled()
              .submitLabel(.done)
              .onChange(of: model.localSetup.names[seat]) { _, new in
                if new.count > 16 { model.localSetup.names[seat] = String(new.prefix(16)) }
              }
          }
          .modifier(InputField())
        }
        FieldLabel("Turn Timer")
        ChipPicker(options: SetupOptions.turnTimers, selection: $model.localSetup.turnTimerSec, label: SetupOptions.timerLabel)
        Hint("One phone, passed around. No internet needed.")
          .padding(.top, 6)
        Button("Start Game") { model.startLocalGame() }
          .buttonStyle(.dotsPrimary)
        Button("Back") { model.navigate(to: .mode) }
          .buttonStyle(.dotsSecondary)
      }
    }
  }
}

struct FriendsView: View {
  @Environment(AppModel.self) private var model
  @State private var code = ""

  var body: some View {
    @Bindable var model = model
    ScreenContainer {
      Panel {
        ScreenTitle("Play With Friends")

        FieldLabel("Join with a code")
        HStack(spacing: 8) {
          TextField("", text: $code, prompt: Text("ABC123").foregroundStyle(Theme.muted.opacity(0.5)))
            .font(.system(size: 20, weight: .heavy, design: .monospaced))
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .keyboardType(.asciiCapable)
            .submitLabel(.join)
            .onSubmit { model.joinRoom(code: code) }
            .onChange(of: code) { _, new in
              let cleaned = String(new.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(6))
              if cleaned != new { code = cleaned }
            }
            .modifier(InputField())
          Button("Join") { model.joinRoom(code: code) }
            .buttonStyle(.dotsPrimary)
            .frame(width: 92)
            .disabled(code.count != 6)
        }

        FieldLabel("Or create a room")
          .padding(.top, 8)
        Text("Board Size").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.muted)
        ChipPicker(options: SetupOptions.boardSizes, selection: $model.roomSetup.size) { "\($0)×\($0)" }
        Text("Players").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.muted)
        ChipPicker(options: SetupOptions.playerCounts, selection: $model.roomSetup.players) { "\($0)" }
        Text("Turn Timer").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.muted)
        ChipPicker(options: SetupOptions.turnTimers, selection: $model.roomSetup.turnTimerSec, label: SetupOptions.timerLabel)

        Button("Create Room") { model.createRoom() }
          .buttonStyle(.dotsPrimary)
          .padding(.top, 6)
        Button("Back") { model.navigate(to: .mode) }
          .buttonStyle(.dotsSecondary)
      }
    }
  }
}

/// NxN presets, plus Custom with independent rows/columns -- same as the
/// web's bot setup.
struct BoardSizePicker: View {
  @Binding var setting: BoardSizeSetting

  private var options: [BoardSizeChoice] {
    SetupOptions.boardSizes.map { BoardSizeChoice.square($0) } + [.custom]
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      ChipPicker(options: options, selection: $setting.choice, label: Self.label)
      if setting.choice == .custom {
        HStack(spacing: 10) {
          DimStepper(title: "Rows", value: $setting.customRows, range: DotsEngine.minRows...DotsEngine.maxRows)
          DimStepper(title: "Columns", value: $setting.customColumns, range: DotsEngine.minColumns...DotsEngine.maxColumns)
        }
      }
    }
  }

  private static func label(_ choice: BoardSizeChoice) -> String {
    switch choice {
    case .square(let n): "\(n)×\(n)"
    case .custom: "Custom"
    }
  }
}
