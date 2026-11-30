import Testing
@testable import DotsCore

struct NameFilterTests {
  @Test func ordinaryNamesPass() {
    for name in ["PixelFox", "Ada", "Cassie", "Pedersen", "Nigeria", "Lukas", "Anel",
                 "Dunja", "Jürgen", "Đorđe", "Hancock", "Dickens", "Analia", "Kokotović",
                 "Mia & Leo", "Scarlett", "Player 2", "Bot 3"] {
      #expect(!NameFilter.isOffensive(name), "\(name)")
    }
  }

  @Test func swearWordsAreCaughtHoweverTheyAreWritten() {
    for name in ["fuck", "F.u.C.k", "fuuuuck", "SH1T", "n1gg3r", "Big Ass", "ass",
                 "kúrac", "Pička", "jebem ti", "peder", "Scheiße", "Ich Arschloch",
                 "hijo de puta", "Mierda", "kurvo", "zmrd", "s h i t"] {
      #expect(NameFilter.isOffensive(name), "\(name)")
    }
  }

  @Test func aRudeNameShowsAsPlayerN() {
    let rude = NameFilter.clean(Player(seat: 1, name: "Sh1tHead"))
    #expect(rude.name == "Player 2")
    #expect(rude.seat == 1)
    #expect(NameFilter.clean(Player(seat: 0, name: "Ada")).name == "Ada")
  }
}

@MainActor
struct NameFilterFlowTests {
  @Test func aRudeNameIsNotTaken() {
    let model = makeModel(name: nil)
    model.boot()
    model.submitName("F u c k")
    #expect(model.toast?.message == "Please pick a different name")
    #expect(model.screen == .name)
    model.submitName("Ada")
    #expect(model.screen == .mode)
  }

  @Test func aRudeNameFromTheWebShowsAsPlayerN() {
    let relay = MockTransport()
    let model = makeModel(transport: relay)
    model.boot()
    model.roomSetup.size = 4
    model.createRoom()
    relay.serverSends(RelayFixtures.roomCreated)
    relay.serverSends(RelayFixtures.gameStarted(seat: 0)
      .replacingOccurrences(of: "ProbeB", with: "Sh1t Head"))
    #expect(model.match?.players.map(\.name) == ["ProbeA", "Player 2"])
  }
}

struct ReviewPromptTests {
  @Test func asksAfterAWinFromTheThirdGameThenWaitsFifteen() {
    #expect(!AppModel.shouldAskForReview(finished: 2, won: true, lastAskedAt: nil))
    #expect(!AppModel.shouldAskForReview(finished: 3, won: false, lastAskedAt: nil))
    #expect(AppModel.shouldAskForReview(finished: 3, won: true, lastAskedAt: nil))
    #expect(!AppModel.shouldAskForReview(finished: 10, won: true, lastAskedAt: 3))
    #expect(AppModel.shouldAskForReview(finished: 18, won: true, lastAskedAt: 3))
  }
}
