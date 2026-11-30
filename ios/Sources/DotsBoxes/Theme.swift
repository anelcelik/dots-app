// Design tokens and shared components, ported from styles.css -- same
// palette, same card/button/chip language as the web client.

import SwiftUI

extension Color {
  init(hex: UInt32, opacity: Double = 1) {
    self.init(
      .sRGB,
      red: Double((hex >> 16) & 0xFF) / 255,
      green: Double((hex >> 8) & 0xFF) / 255,
      blue: Double(hex & 0xFF) / 255,
      opacity: opacity
    )
  }
}

enum Theme {
  static let bg = Color(hex: 0x0D0F14)
  static let panel = Color(hex: 0x151923)
  static let panel2 = Color(hex: 0x10131A)
  static let border = Color(hex: 0x2A3140)
  static let text = Color(hex: 0xF7F8FC)
  static let muted = Color(hex: 0x9299AA)
  static let grid = Color(hex: 0x394355)
  static let dot = Color(hex: 0xF5F7FB)
  static let danger = Color(hex: 0xFF5D6C)

  // "you" is always blue and the first opponent red, then green/orange
  // for a 3rd/4th player -- assigned relative to the viewer (see
  // AppModel.colorIndex), exactly like board.js.
  static let blue = Color(hex: 0x5B8CFF)
  static let red = Color(hex: 0xFF5D6C)
  static let green = Color(hex: 0x4CD98A)
  static let orange = Color(hex: 0xF2A84C)

  static let boardBackground = Color(hex: 0x0E1117)
  static let boardBorder = Color(hex: 0x252D3A)
  static let preview = Color(hex: 0x576179)
  static let buttonFill = Color(hex: 0x202635)
  static let buttonBorder = Color(hex: 0x30384A)
  static let sheet = Color(hex: 0x171B25)
  static let boxLabel = Color(hex: 0x10131A)
  static let badgeFill = Color(hex: 0x20283A)
  static let badgeText = Color(hex: 0xC3D1FF)
  static let warnFill = Color(hex: 0x3A2410)

  static func player(_ colorIndex: Int) -> Color {
    switch ((colorIndex % 4) + 4) % 4 {
    case 0: blue
    case 1: red
    case 2: green
    default: orange
    }
  }

  static var panelGradient: LinearGradient {
    LinearGradient(colors: [panel, panel2], startPoint: .top, endPoint: .bottom)
  }
}

// MARK: - Buttons

struct DotsButtonStyle: ButtonStyle {
  enum Kind {
    case primary
    case secondary
  }

  var kind: Kind

  func makeBody(configuration: Configuration) -> some View {
    DotsButtonBody(kind: kind, configuration: configuration)
  }
}

private struct DotsButtonBody: View {
  let kind: DotsButtonStyle.Kind
  let configuration: ButtonStyleConfiguration
  @Environment(\.isEnabled) private var isEnabled

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    configuration.label
      .font(.system(size: 16, weight: .heavy))
      .foregroundStyle(.white)
      .padding(.horizontal, 16)
      .frame(maxWidth: .infinity, minHeight: 50)
      .background(kind == .primary ? Theme.blue : Theme.buttonFill, in: shape)
      .overlay(shape.strokeBorder(kind == .primary ? Theme.blue : Theme.buttonBorder, lineWidth: 1))
      .contentShape(shape)
      .opacity(isEnabled ? 1 : 0.4)
      .scaleEffect(configuration.isPressed ? 0.975 : 1)
      .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
  }
}

extension ButtonStyle where Self == DotsButtonStyle {
  static var dotsPrimary: DotsButtonStyle { DotsButtonStyle(kind: .primary) }
  static var dotsSecondary: DotsButtonStyle { DotsButtonStyle(kind: .secondary) }
}

/// The small underlined footer links (How to Play / About / Change name).
struct LinkButton: View {
  let title: String
  let action: () -> Void

  init(_ title: String, action: @escaping () -> Void) {
    self.title = title
    self.action = action
  }

  var body: some View {
    Button(action: action) {
      Text(title)
        .font(.system(size: 13))
        .underline()
        .foregroundStyle(Theme.muted)
        .frame(minHeight: 44)
    }
    .buttonStyle(.plain)
  }
}

private struct PressScaleStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed ? 0.96 : 1)
      .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
  }
}

// MARK: - Containers & text

/// Centered when it fits, scrollable when it doesn't (small phones,
/// landscape, big Dynamic Type).
struct ScreenContainer<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    GeometryReader { geo in
      ScrollView {
        content
          .padding(16)
          .frame(maxWidth: .infinity)
          .frame(minHeight: geo.size.height)
      }
      .scrollBounceBehavior(.basedOnSize)
      .scrollDismissesKeyboard(.interactively)
    }
  }
}

struct Panel<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
    VStack(alignment: .leading, spacing: 10) {
      content
    }
    .padding(18)
    .frame(maxWidth: 420, alignment: .leading)
    .background(Theme.panelGradient, in: shape)
    .overlay(shape.strokeBorder(Theme.border, lineWidth: 1))
    .shadow(color: .black.opacity(0.32), radius: 25, y: 18)
  }
}

struct Wordmark: View {
  var size: CGFloat = 34

  var body: some View {
    Text("Dots \(Text("&").foregroundStyle(Theme.blue)) Boxes")
      .font(.system(size: size, weight: .black))
      .tracking(-size * 0.04)
  }
}

struct ScreenTitle: View {
  let text: String

  init(_ text: String) {
    self.text = text
  }

  var body: some View {
    Text(text)
      .font(.system(size: 24, weight: .heavy))
      .tracking(-0.7)
      .padding(.bottom, 2)
  }
}

struct FieldLabel: View {
  let text: String

  init(_ text: String) {
    self.text = text
  }

  var body: some View {
    Text(text.uppercased())
      .font(.system(size: 12, weight: .bold))
      .tracking(0.7)
      .foregroundStyle(Theme.muted)
      .padding(.top, 8)
  }
}

struct Hint: View {
  let text: String

  init(_ text: String) {
    self.text = text
  }

  var body: some View {
    Text(text)
      .font(.system(size: 13))
      .foregroundStyle(Theme.muted)
      .frame(maxWidth: .infinity)
      .multilineTextAlignment(.center)
  }
}

struct InputField: ViewModifier {
  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    content
      .padding(.horizontal, 16)
      .frame(minHeight: 50)
      .background(Theme.panel2, in: shape)
      .overlay(shape.strokeBorder(Theme.border, lineWidth: 1))
      .foregroundStyle(Theme.text)
  }
}

// MARK: - Chips

struct ChipPicker<Value: Hashable>: View {
  let options: [Value]
  @Binding var selection: Value
  let label: (Value) -> String

  var body: some View {
    FlowLayout(spacing: 8) {
      ForEach(options, id: \.self) { value in
        Chip(title: label(value), isSelected: value == selection) { selection = value }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct Chip: View {
  let title: String
  let isSelected: Bool
  let action: () -> Void

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    Button(action: action) {
      Text(title)
        .font(.system(size: 14, weight: .bold))
        .padding(.horizontal, 14)
        .frame(minWidth: 44, minHeight: 44)
        .foregroundStyle(isSelected ? Color.white : Theme.text)
        .background(isSelected ? Theme.blue : Theme.panel2, in: shape)
        .overlay(shape.strokeBorder(isSelected ? Theme.blue : Theme.border, lineWidth: 1))
        .contentShape(shape)
    }
    .buttonStyle(PressScaleStyle())
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

/// Left-aligned wrapping row, for chip sets wider than the panel.
struct FlowLayout: Layout {
  var spacing: CGFloat = 8

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let maxWidth = proposal.width ?? .infinity
    var x: CGFloat = 0
    var y: CGFloat = 0
    var rowHeight: CGFloat = 0
    var widest: CGFloat = 0
    for subview in subviews {
      let size = subview.sizeThatFits(.unspecified)
      if x > 0, x + size.width > maxWidth {
        y += rowHeight + spacing
        x = 0
        rowHeight = 0
      }
      x += size.width
      widest = max(widest, x)
      x += spacing
      rowHeight = max(rowHeight, size.height)
    }
    return CGSize(width: widest, height: y + rowHeight)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var x = bounds.minX
    var y = bounds.minY
    var rowHeight: CGFloat = 0
    for subview in subviews {
      let size = subview.sizeThatFits(.unspecified)
      if x > bounds.minX, x + size.width > bounds.maxX {
        y += rowHeight + spacing
        x = bounds.minX
        rowHeight = 0
      }
      subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
      x += size.width + spacing
      rowHeight = max(rowHeight, size.height)
    }
  }
}

/// −/+ stepper for custom board dimensions.
struct DimStepper: View {
  let title: String
  @Binding var value: Int
  let range: ClosedRange<Int>

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    VStack(alignment: .leading, spacing: 6) {
      Text(title)
        .font(.system(size: 12))
        .foregroundStyle(Theme.muted)
      HStack(spacing: 0) {
        stepButton("minus", enabled: value > range.lowerBound) { value -= 1 }
        Text("\(value)")
          .font(.system(size: 18, weight: .heavy))
          .monospacedDigit()
          .frame(maxWidth: .infinity)
        stepButton("plus", enabled: value < range.upperBound) { value += 1 }
      }
      .frame(minHeight: 48)
      .background(Theme.panel2, in: shape)
      .overlay(shape.strokeBorder(Theme.border, lineWidth: 1))
    }
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(title)
    .accessibilityValue("\(value)")
    .accessibilityAdjustableAction { direction in
      switch direction {
      case .increment: value = min(range.upperBound, value + 1)
      case .decrement: value = max(range.lowerBound, value - 1)
      @unknown default: break
      }
    }
  }

  private func stepButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 15, weight: .bold))
        .frame(width: 48, height: 48)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .foregroundStyle(enabled ? Theme.text : Theme.muted.opacity(0.4))
    .disabled(!enabled)
  }
}
