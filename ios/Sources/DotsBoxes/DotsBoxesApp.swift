import Network
import SwiftUI
import DotsCore

@main
struct DotsBoxesApp: App {
  @State private var model = Self.launchModel()

  /// `-storeScene <name>` (the App Store screenshot run on GitHub) opens a
  /// fixed scene with a throwaway name and no network; otherwise the
  /// normal app.
  private static func launchModel() -> AppModel {
    guard let scene = StoreScene.fromLaunchArguments() else { return AppModel() }
    let model = AppModel.forStoreScreenshots()
    model.show(scene)
    return model
  }

  var body: some Scene {
    WindowGroup {
      RootView()
        .environment(model)
        .preferredColorScheme(.dark)
        .tint(Theme.blue)
    }
  }
}

/// Reports whether the device has a network path at all, so the menu can
/// grey out the online modes instead of letting them time out.
@MainActor
final class ConnectivityMonitor {
  private var monitor: NWPathMonitor?

  func start(_ onChange: @escaping @MainActor @Sendable (Bool) -> Void) {
    guard monitor == nil else { return }
    let monitor = NWPathMonitor()
    monitor.pathUpdateHandler = { path in
      let available = path.status == .satisfied
      Task { @MainActor in onChange(available) }
    }
    monitor.start(queue: DispatchQueue(label: "dots.connectivity"))
    self.monitor = monitor
  }
}
