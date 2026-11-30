// Two full AppModels -- real WebSocketTransport, real relay -- create a
// room, join it, and play a move. Off by default since it talks to the
// production relay; run with:
//
//   DOTS_LIVE_RELAY=1 swift test --filter LiveRelay

import Foundation
import Testing
@testable import DotsCore

@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["DOTS_LIVE_RELAY"] == "1"))
struct LiveRelayTests {
  @Test func twoAppsShareARoomThroughTheRealRelay() async throws {
    func liveModel(_ name: String) -> AppModel {
      let defaults = scratchDefaults()
      defaults.set(name, forKey: AppModel.nameKey)
      return AppModel(defaults: defaults, timing: .standard, makeTransport: { WebSocketTransport() })
    }
    let host = liveModel("SwiftHost")
    let guest = liveModel("SwiftGuest")
    host.boot()
    guest.boot()
    defer {
      host.leaveGame()
      guest.leaveGame()
    }

    host.roomSetup.size = 4
    host.roomSetup.players = 2
    host.createRoom()
    #expect(await eventually(.seconds(10)) { host.screen == .lobby })
    let code = try #require(host.match?.online?.code)

    guest.joinRoom(code: code)
    // Two-player rooms start on their own once full.
    #expect(await eventually(.seconds(10)) { host.screen == .game && guest.screen == .game })

    let mover = host.isLocalTurn ? host : guest
    let watcher = mover === host ? guest : host
    mover.tap(.h(0, 0))
    #expect(await eventually(.seconds(10)) { watcher.match?.state?.isClaimed(.h(0, 0)) == true })
    #expect(watcher.match?.highlightEdge == .h(0, 0))
    #expect(watcher.isLocalTurn)
  }
}
