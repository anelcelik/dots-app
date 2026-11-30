// Screen router: renders whichever screen AppModel says is up, plus the
// overlays, and forwards app lifecycle / invite links to the model.

import StoreKit
import SwiftUI
import DotsCore

struct RootView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.requestReview) private var requestReview
  @State private var showSettings = false
  @State private var connectivity = ConnectivityMonitor()

  var body: some View {
    ZStack {
      Theme.bg.ignoresSafeArea()
      current
        .transition(.opacity)
    }
    .animation(.easeOut(duration: 0.18), value: model.screen)
    .overlay {
      if let result = model.result {
        ResultOverlay(result: result)
          .transition(.opacity.combined(with: .move(edge: .bottom)))
      }
    }
    .animation(.spring(duration: 0.34), value: model.result)
    // A good moment for an App Store rating: once the result sheet is in.
    .onChange(of: model.reviewRequests) {
      Task {
        try? await Task.sleep(for: .seconds(1.5))
        requestReview()
      }
    }
    .overlay(alignment: .top) {
      if let toast = model.toast {
        ToastView(toast: toast)
          .id(toast.id)
          .transition(.move(edge: .top).combined(with: .opacity))
      }
    }
    .animation(.easeOut(duration: 0.2), value: model.toast)
    .sheet(isPresented: $showSettings) {
      SettingsView()
        .environment(model)
    }
    .task {
      let model = model
      model.boot()
      connectivity.start { available in model.isNetworkAvailable = available }
    }
    .onChange(of: scenePhase) { _, phase in
      switch phase {
      case .active: model.sceneDidBecomeActive()
      case .background: model.sceneDidEnterBackground()
      default: break
      }
    }
    .onOpenURL { url in
      model.handleDeepLink(url)
    }
  }

  @ViewBuilder
  private var current: some View {
    switch model.screen {
    case .name:
      NameView()
    case .mode:
      ModeView(showSettings: $showSettings)
    case .howTo:
      HowToView()
    case .botSetup:
      BotSetupView()
    case .localSetup:
      LocalSetupView()
    case .friends:
      FriendsView()
    case .randomWait:
      WaitingView(title: "Finding you a match…", detail: "If nobody turns up, you'll play a bot instead.")
    case .joining(.create):
      WaitingView(title: "Creating your room…")
    case .joining(.join(let code)):
      WaitingView(title: "Joining room", code: code)
    case .lobby:
      LobbyView()
    case .game:
      GameView()
    }
  }
}
