import Foundation
import Testing
@testable import DotsCore

@MainActor
struct StoreSceneTests {
  @Test func launchArgumentPicksTheScene() {
    #expect(StoreScene.fromLaunchArguments(["App", "-storeScene", "bot-game"]) == .botGame)
    #expect(StoreScene.fromLaunchArguments(["App", "-storeScene", "nope"]) == nil)
    #expect(StoreScene.fromLaunchArguments(["App"]) == nil)
  }

  @Test func botGameIsLevelAndItIsYourTurn() throws {
    let model = AppModel.forStoreScreenshots()
    model.show(.botGame)
    let state = try #require(model.match?.state)
    #expect(model.screen == .game)
    #expect(state.scores == [7, 7])
    #expect(!state.gameOver)
    #expect(model.isLocalTurn, "nothing moves while the screenshot is taken")
    #expect(model.match?.players.map(\.name) == ["PixelFox", "Bot"])
    #expect(model.result == nil)
  }

  @Test func partyGameHasAllFourColours() throws {
    let model = AppModel.forStoreScreenshots()
    model.show(.partyGame)
    let state = try #require(model.match?.state)
    #expect(state.config.rows == 8 && state.config.players == 4)
    #expect(state.scores == [6, 10, 10, 6])
    #expect(!state.gameOver)
  }

  @Test func winShowsTheResultSheet() throws {
    let model = AppModel.forStoreScreenshots()
    model.show(.win)
    #expect(model.match?.state?.gameOver == true)
    #expect(model.result?.headline == "You win! 🎉")
    #expect(model.result?.rows.map(\.score) == [21, 15])
  }

  @Test func menuScenes() {
    let model = AppModel.forStoreScreenshots()
    model.show(.friends)
    #expect(model.screen == .friends)
    #expect(model.playerName == "PixelFox")

    let menu = AppModel.forStoreScreenshots()
    menu.show(.menu)
    #expect(menu.screen == .mode)
    let rules = AppModel.forStoreScreenshots()
    rules.show(.howTo)
    #expect(rules.screen == .howTo)
  }
}
