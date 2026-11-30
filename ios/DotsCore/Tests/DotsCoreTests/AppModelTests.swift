// End-to-end flows through AppModel: offline games with real bot turns
// and timers, and online games against a scripted relay speaking the
// captured wire format.

import Foundation
import Testing
@testable import DotsCore

@MainActor
struct OfflineFlowTests {
  @Test func namesAreSanitizedLikeTheWebClient() {
    #expect(AppModel.sanitizeName("  Pixel\u{07}  Fox \n ") == "Pixel Fox")
    #expect(AppModel.sanitizeName("abcdefghijklmnopqrstuvwxyz") == "abcdefghijklmnop")
    #expect(AppModel.sanitizeName("   ") == nil)
    #expect(AppModel.sanitizeName("😀😀😀😀😀😀😀😀😀")?.utf16.count == 16, "cut on a whole emoji, never mid-surrogate")
  }

  @Test func bootAsksForANameOnlyTheFirstTime() {
    let defaults = scratchDefaults()
    let first = makeModel(name: nil, defaults: defaults)
    first.boot()
    #expect(first.screen == .name)
    first.submitName("   ")
    #expect(first.toast?.message == "Enter a name first")
    first.submitName(" Ada ")
    #expect(first.screen == .mode)

    let relaunched = makeModel(name: nil, defaults: defaults)
    relaunched.boot()
    #expect(relaunched.playerName == "Ada")
    #expect(relaunched.screen == .mode)
  }

  @Test func vibrationSettingIsRemembered() {
    let defaults = scratchDefaults()
    let first = makeModel(defaults: defaults)
    #expect(first.hapticsEnabled, "on by default")
    first.setHapticsEnabled(false)
    let relaunched = makeModel(defaults: defaults)
    #expect(!relaunched.hapticsEnabled)
  }

  @Test func botAnswersAHumanMove() async {
    let model = makeModel()
    model.boot()
    model.botSetup.board.choice = .square(4)
    model.botSetup.difficulty = .hard
    model.startBotGame()
    #expect(model.screen == .game)
    #expect(model.match?.players.map(\.name) == ["Tester", "Bot"])
    #expect(model.isLocalTurn)

    model.tap(.h(0, 0))
    #expect(model.match?.state?.hEdges[0][0] == 0)
    #expect(await eventually { model.match?.state?.edgesClaimed == 2 })
    #expect(model.isLocalTurn)
    #expect(model.match?.highlightEdge != nil, "the bot's move glows")
    #expect(model.statusTitle == "Your turn")
  }

  @Test func aBotCanOpenAndThePlayIsAnnounced() async {
    let model = makeModel()
    model.pickFirstPlayer = { _ in 2 }
    model.boot()
    model.botSetup.board.choice = .square(4)
    model.botSetup.opponents = 3
    model.startBotGame()
    #expect(model.toast?.message == "Bot 2 goes first")
    #expect(model.match?.state?.currentPlayer == 2)
    #expect(!model.isLocalTurn)
    // Bot 2 then Bot 3 play on their own, then it comes round to you.
    #expect(await eventually { model.isLocalTurn })
    #expect(model.match?.state?.edgesClaimed == 2)
  }

  @Test func everySeatGetsToOpenSometimes() {
    let model = makeModel()
    model.pickFirstPlayer = { Int.random(in: 0..<$0) }
    model.boot()
    model.botSetup.board.choice = .square(4)
    model.botSetup.opponents = 3
    var openers = Set<Int>()
    for _ in 0..<60 {
      model.startBotGame() // read the opener before any bot turn runs
      if let first = model.match?.state?.currentPlayer { openers.insert(first) }
    }
    #expect(openers == [0, 1, 2, 3])
  }

  @Test func youGoFirstIsAnnouncedToo() {
    let model = makeModel()
    model.boot()
    model.startBotGame()
    #expect(model.toast?.message == "You go first")
    model.localSetup.players = 3
    model.startLocalGame()
    #expect(model.toast?.message == "Tester goes first", "a shared phone names the player")
  }

  @Test func boxesLeftCountsDownAndAClinchIsCalled() {
    let model = makeModel()
    model.boot()
    model.localSetup.board.choice = .square(2)
    model.startLocalGame()
    #expect(model.boxesLeft == 4)
    #expect(model.timerBadge(at: Date()) == nil, "no timer, no countdown")

    // Tester fences box (0,0) in: three setup edges, then the fourth.
    for edge in [Edge.h(0, 0), .h(1, 0), .v(0, 0)] {
      model.tap(edge) // seats alternate on non-scoring moves
    }
    model.tap(.v(0, 1)) // Bea completes box (0,0)
    #expect(model.boxesLeft == 3)
    #expect(model.clinchedSeat == nil, "1 vs 0 with 3 left is still open")
  }

  @Test func clinchNeedsALeadNobodyCanCatch() {
    func state(scores: [Int], owned: Int) -> GameState {
      guard case .success(var s) = DotsEngine.createGame(rows: 3, columns: 3, players: scores.count) else { fatalError() }
      s.scores = scores
      for i in 0..<owned { s.boxes[i] = 0 }
      return s
    }
    // 9 boxes. 5-1 with 3 left: second place tops out at 4 -- clinched.
    #expect(AppModel.clinchedSeat(in: state(scores: [5, 1], owned: 6)) == 0)
    // 4-2 with 3 left: second place could reach 5 -- still open.
    #expect(AppModel.clinchedSeat(in: state(scores: [4, 2], owned: 6)) == nil)
    #expect(AppModel.clinchedSeat(in: state(scores: [6, 0], owned: 6)) == 0, "6-0 with 3 left is out of reach")
    #expect(AppModel.clinchedSeat(in: state(scores: [3, 3], owned: 6)) == nil, "a tie at the top is never clinched")
    // Four players: the leader must beat every other seat's best case.
    #expect(AppModel.clinchedSeat(in: state(scores: [0, 5, 0, 1], owned: 6)) == 1)
    #expect(AppModel.clinchedSeat(in: state(scores: [1, 4, 0, 1], owned: 6)) == nil, "4 vs 1 with 3 left: a sweep ties")
    #expect(AppModel.clinchedSeat(in: state(scores: [1, 3, 0, 2], owned: 6)) == nil)
  }

  @Test func theBotsDifficultyShowsWhileItThinks() {
    let model = makeModel()
    model.boot()
    model.botSetup.board.choice = .square(4)
    model.botSetup.difficulty = .hard
    model.startBotGame()
    model.tap(.h(0, 0))
    #expect(model.statusTitle == "Bot's turn")
    #expect(model.statusSubtitle == "Hard · thinking…")
  }

  @Test func tapsAreIgnoredWhileItIsTheBotsTurn() async {
    let model = makeModel()
    model.boot()
    model.botSetup.board.choice = .square(4)
    model.startBotGame()
    model.tap(.h(0, 0))
    let claimedRightAfter = model.match?.state?.edgesClaimed
    model.tap(.h(4, 3)) // bot hasn't moved yet -- must not count
    #expect(model.match?.state?.edgesClaimed == claimedRightAfter)
  }

  @Test func aWholeGameAgainstThreeBotsReachesTheResultSheet() async {
    let model = makeModel()
    model.boot()
    model.botSetup.board.choice = .custom
    model.botSetup.board.customRows = 3
    model.botSetup.board.customColumns = 2
    model.botSetup.opponents = 3
    model.startBotGame()
    #expect(model.match?.state?.config == GameConfig(rows: 3, columns: 2, players: 4))
    #expect(model.match?.players.map(\.name) == ["Tester", "Bot 1", "Bot 2", "Bot 3"])
    #expect(model.boxLabels == ["T", "B1", "B2", "B3"], "bots share an initial, so box labels are numbered to match their names")

    let finished = await eventually(.seconds(10)) {
      if model.result != nil { return true }
      if model.isLocalTurn, let state = model.match?.state, let edge = DotsEngine.legalMoves(state).first {
        model.tap(edge)
      }
      return false
    }
    #expect(finished)
    let result = model.result
    #expect(result?.rows.map(\.score).reduce(0, +) == 6)
    #expect(result?.rows.map(\.score) == result?.rows.map(\.score).sorted(by: >))
    #expect(result?.playAgainTitle == "Play Again")

    model.playAgain()
    #expect(model.result == nil)
    #expect(model.match?.state?.edgesClaimed == 0)
    #expect(model.match?.state?.config == GameConfig(rows: 3, columns: 2, players: 4), "same setup as the game that ended")
  }

  @Test func passAndPlayRotatesHumansWithAbsoluteColors() {
    let model = makeModel()
    model.boot()
    model.localSetup.players = 3
    model.localSetup.names = ["", " Bea ", "", ""]
    model.localSetup.board.choice = .square(4)
    model.startLocalGame()
    #expect(model.match?.players.map(\.name) == ["Tester", "Bea", "Player 3"])
    #expect(model.isSharedDevice)
    #expect(model.statusTitle == "Tester's turn")

    model.tap(.h(0, 0))
    #expect(model.match?.state?.currentPlayer == 1)
    #expect(model.isLocalTurn, "every seat is a human on this device")
    #expect(model.statusTitle == "Bea's turn")
    #expect(model.match?.highlightEdge == .h(0, 0), "the next player sees what was just played")
    #expect((0..<3).map(model.colorIndex(forSeat:)) == [0, 1, 2])
    #expect(model.displayName(for: model.match!.players[0]) == "Tester", "no \"(you)\" on a shared device")
  }

  @Test func localTurnTimerPlaysForAnIdlePlayer() async {
    let model = makeModel()
    model.boot()
    model.localSetup.board.choice = .square(4)
    model.localSetup.turnTimerSec = 15
    model.startLocalGame()
    #expect(model.timerBadge(at: Date())?.text.hasPrefix("⏱") == true)
    #expect(await eventually { model.match?.state?.edgesClaimed ?? 0 >= 1 })
    #expect(model.toast?.message == "Time's up — a random edge was played")
  }
}

@MainActor
struct OnlineFlowTests {
  @Test func createRoomLobbyGameAndMoves() async {
    let relay = MockTransport()
    let model = makeModel(transport: relay)
    model.boot()
    model.roomSetup.size = 4
    model.roomSetup.players = 2
    model.roomSetup.turnTimerSec = 30
    model.createRoom()
    #expect(model.screen == .joining(.create))
    let sent = relay.lastSent("create_room")
    #expect(sent?["rows"] as? Int == 4)
    #expect(sent?["players"] as? Int == 2)
    #expect(sent?["turnTimerSec"] as? Int == 30)
    #expect(sent?["name"] as? String == "Tester")

    relay.serverSends(RelayFixtures.roomCreated)
    #expect(model.screen == .lobby)
    #expect(model.match?.online?.isHost == true)
    #expect(model.inviteURL?.absoluteString == "https://dots.simplegames.xyz/r/QMP3DA")

    relay.serverSends(RelayFixtures.gameStarted(seat: 0))
    #expect(model.screen == .game)
    #expect(model.isLocalTurn)

    model.tap(.h(0, 0))
    #expect(relay.lastSent("move")?["edge"] as? NSDictionary == ["orient": "H", "r": 0, "c": 0] as NSDictionary)
    #expect(model.match?.pendingEdge == .h(0, 0))
    #expect(!model.isLocalTurn, "one move in flight at a time")
    model.tap(.h(1, 0))
    #expect(relay.sentTypes.filter { $0 == "move" }.count == 1)

    relay.serverSends(RelayFixtures.moveApplied("H", 0, 0, by: 0, next: 1))
    #expect(model.match?.pendingEdge == nil)
    #expect(model.match?.state?.hEdges[0][0] == 0)
    #expect(model.match?.state?.currentPlayer == 1)
    #expect(model.match?.highlightEdge == nil, "your own move doesn't glow")
    #expect(model.statusTitle == "ProbeB's turn")

    relay.serverSends(RelayFixtures.moveApplied("V", 0, 0, by: 1, next: 0))
    #expect(model.match?.highlightEdge == .v(0, 0), "the opponent's move glows")
    #expect(model.isLocalTurn)
  }

  @Test func hostStartRacingTheAutoStartDoesNotKickTheHost() {
    let relay = MockTransport()
    let model = makeModel(transport: relay)
    model.boot()
    model.createRoom()
    relay.serverSends(RelayFixtures.roomCreated)
    relay.serverSends(RelayFixtures.gameStarted(seat: 0))
    model.startOnlineGame()
    relay.serverSends(RelayFixtures.gameAlreadyStarted)
    #expect(model.screen == .game)
    #expect(model.toast == nil)
  }

  @Test func joinByCodeAndUnknownRoom() {
    let relay = MockTransport()
    let model = makeModel(transport: relay)
    model.boot()
    model.joinRoom(code: "abc")
    #expect(model.toast?.message == "Room codes are 6 letters or numbers")
    #expect(relay.sent.isEmpty)

    model.joinRoom(code: " qmp3da ")
    #expect(model.screen == .joining(.join(code: "QMP3DA")))
    #expect(relay.lastSent("join_room")?["code"] as? String == "QMP3DA")
    relay.serverSends(#"{"type":"error","reason":"code_not_found"}"#)
    #expect(model.screen == .mode)
    #expect(model.toast?.message == "Room not found")
  }

  @Test func inviteLinkFromTheWebJoinsTheRoom() {
    let relay = MockTransport()
    let model = makeModel(transport: relay)
    model.boot()
    model.handleDeepLink(URL(string: "https://dots.simplegames.xyz/r/qmp3da")!)
    #expect(model.screen == .joining(.join(code: "QMP3DA")))
    relay.serverSends(RelayFixtures.roomJoined)
    #expect(model.screen == .lobby)
    #expect(model.match?.online?.isHost == false)
    #expect(AppModel.roomCode(fromInviteURL: URL(string: "https://dots.simplegames.xyz/")!) == nil)
  }

  @Test func randomQueueFallsBackToABotWhenNobodyIsAround() {
    let relay = MockTransport()
    let model = makeModel(transport: relay)
    model.boot()
    model.playRandom()
    #expect(model.screen == .randomWait)
    #expect(relay.sentTypes == ["queue_random"])
    relay.serverSends(#"{"type":"no_match_found"}"#)
    #expect(model.screen == .game)
    #expect(model.match?.mode == .offline(seats: [.human, .bot(.medium)], turnTimerSec: 0))
    #expect(model.match?.state?.config == GameConfig(rows: 6, columns: 6, players: 2))
  }

  @Test func unreachableRelayReturnsToTheMenu() {
    let relay = MockTransport()
    relay.opensOnConnect = false
    let model = makeModel(transport: relay)
    model.boot()
    model.playRandom()
    relay.drop()
    #expect(model.screen == .mode)
    #expect(model.toast?.message == "Couldn't reach the game server — check your connection and try again")

    // A later attempt actually reconnects instead of hanging on the old socket.
    relay.opensOnConnect = true
    model.playRandom()
    #expect(relay.connectCalls == 2)
    #expect(relay.sentTypes == ["queue_random"])
  }

  @Test func droppedSocketRejoinsAndResyncs() async {
    let relay = MockTransport()
    let model = makeModel(transport: relay)
    model.boot()
    model.createRoom()
    relay.serverSends(RelayFixtures.roomCreated)
    relay.serverSends(RelayFixtures.gameStarted(seat: 0))
    relay.drop()
    #expect(model.toast?.message == "Connection lost — trying to reconnect…")
    #expect(await eventually { relay.sentTypes.contains("rejoin") })
    #expect(relay.lastSent("rejoin")?["code"] as? String == "QMP3DA")

    let resynced = RelayFixtures.gameStarted(seat: 0)
      .replacingOccurrences(of: #""type":"game_started""#, with: #""type":"resynced""#)
      .replacingOccurrences(of: #""seat":0}"#, with: #""seat":0,"config":{"rows":4,"columns":4,"players":2,"turnTimerSec":0}}"#)
    relay.serverSends(resynced)
    #expect(model.screen == .game)
    #expect(model.match?.online?.code == "QMP3DA")
  }

  @Test func relaunchMidMatchTriesToReclaimTheSeat() {
    let defaults = scratchDefaults()
    let relay = MockTransport()
    let first = makeModel(transport: relay, defaults: defaults)
    first.boot()
    first.createRoom()
    relay.serverSends(RelayFixtures.roomCreated)

    let relay2 = MockTransport()
    let relaunched = makeModel(name: nil, transport: relay2, defaults: defaults)
    relaunched.boot()
    #expect(relaunched.screen == .joining(.join(code: "QMP3DA")))
    #expect(relay2.lastSent("rejoin")?["token"] as? String == "ec0a7ab35c44deba77d0e4f90f530202")
    relay2.serverSends(#"{"type":"rejoin_failed"}"#)
    #expect(relaunched.screen == .mode)
  }

  @Test func opponentLeavingEndsTheGameWithAResult() {
    let relay = MockTransport()
    let model = makeModel(transport: relay)
    model.boot()
    model.createRoom()
    relay.serverSends(RelayFixtures.roomCreated)
    relay.serverSends(RelayFixtures.gameStarted(seat: 0))
    relay.serverSends(RelayFixtures.playerLeftGameOver)
    #expect(model.match?.state?.gameOver == true)
    #expect(model.result?.headline == "It's a tie!")
    #expect(model.toast?.message == "ProbeB left — game over")
    #expect(model.result?.playAgainTitle == "New Room")
  }

  @Test func startingAnOfflineGameLeavesTheOnlineRoom() {
    let relay = MockTransport()
    let model = makeModel(transport: relay)
    model.boot()
    model.createRoom()
    relay.serverSends(RelayFixtures.roomCreated)
    model.startBotGame()
    #expect(relay.sentTypes.last == "leave")
    // A late relay message can't pull the player out of their bot game.
    relay.serverSends(RelayFixtures.gameStarted(seat: 0))
    #expect(model.match?.isOnline == false)
  }
}
