import Foundation
import Testing
@testable import DotsCore

@Test func decodesRelayMessagesAsCaptured() throws {
  let created = try #require(ServerMessage.decode(RelayFixtures.roomCreated))
  #expect(created.type == "room_created")
  #expect(created.code == "QMP3DA")
  #expect(created.seat == 0)
  #expect(created.seatToken == "ec0a7ab35c44deba77d0e4f90f530202")
  #expect(created.config == RoomConfig(rows: 4, columns: 4, players: 2, turnTimerSec: 0))

  let started = try #require(ServerMessage.decode(RelayFixtures.gameStarted(seat: 1)))
  let state = try #require(started.state)
  #expect(state.isWellFormed)
  #expect(state.config == GameConfig(rows: 4, columns: 4, players: 2))
  #expect(started.players?.map(\.name) == ["ProbeA", "ProbeB"])
  #expect(started.seat == 1)

  let move = try #require(ServerMessage.decode(RelayFixtures.moveApplied("H", 0, 0, by: 0, next: 1)))
  #expect(move.edge == .h(0, 0))
  #expect(move.by == 0)
  #expect(move.nextPlayer == 1)
  #expect(move.gameOver == false)

  let left = try #require(ServerMessage.decode(RelayFixtures.playerLeftGameOver))
  #expect(left.result == GameResult(winner: 0, tied: [0], scores: [0, 0]))
}

@Test func oneOddFieldDoesNotLoseTheWholeMessage() throws {
  let msg = try #require(ServerMessage.decode(#"{"type":"lobby_update","players":[{"seat":0,"name":"A"}],"hostSeat":"zero","extra":{"x":1}}"#))
  #expect(msg.type == "lobby_update")
  #expect(msg.players?.first?.name == "A")
  #expect(msg.players?.first?.isConnected == true, "missing `connected` reads as connected, like app.js")
  #expect(msg.hostSeat == nil)
  #expect(ServerMessage.decode("not json") == nil)
}

@Test func encodesClientMessagesLikeWsClient() throws {
  func object(_ m: ClientMessage) throws -> NSDictionary {
    try #require(JSONSerialization.jsonObject(with: Data(m.json.utf8)) as? NSDictionary)
  }
  #expect(try object(.createRoom(RoomConfig(rows: 6, columns: 6, players: 4, turnTimerSec: 30), name: "Ann")) == [
    "type": "create_room", "rows": 6, "columns": 6, "players": 4, "turnTimerSec": 30, "name": "Ann",
  ] as NSDictionary)
  #expect(try object(.move(.v(2, 3))) == ["type": "move", "edge": ["orient": "V", "r": 2, "c": 3]] as NSDictionary)
  #expect(try object(.joinRoom(code: "ABC123", name: "Bo")) == ["type": "join_room", "code": "ABC123", "name": "Bo"] as NSDictionary)
  #expect(try object(.rejoin(code: "ABC123", token: "t")) == ["type": "rejoin", "code": "ABC123", "token": "t"] as NSDictionary)
  #expect(try object(.queueRandom(name: "Cy")) == ["type": "queue_random", "name": "Cy"] as NSDictionary)
  #expect(try object(.startGame) == ["type": "start_game"] as NSDictionary)
  #expect(try object(.leave) == ["type": "leave"] as NSDictionary)
}

@Test @MainActor func relayClientKeepsAndClearsTheRejoinPointer() {
  let transport = MockTransport()
  let seats = SeatStore(defaults: scratchDefaults())
  let client = RelayClient(transport: transport, seats: seats, backoff: { _ in .milliseconds(5) })
  client.connect()
  transport.serverSends(RelayFixtures.roomCreated)
  #expect(seats.active == ActiveSeat(code: "QMP3DA", seat: 0, token: "ec0a7ab35c44deba77d0e4f90f530202"))

  transport.serverSends(RelayFixtures.moveApplied("H", 0, 0, by: 0, next: 1))
  #expect(seats.active != nil, "an ordinary move keeps the seat")

  transport.serverSends(#"{"type":"move_applied","edge":{"orient":"H","r":0,"c":1},"by":1,"boxesCompleted":[],"gameOver":true}"#)
  #expect(seats.active == nil, "a finished game has nothing left to rejoin")
}

@Test @MainActor func relayClientReconnectsAndRejoinsOnlyWithAnActiveSeat() async {
  let transport = MockTransport()
  let seats = SeatStore(defaults: scratchDefaults())
  let client = RelayClient(transport: transport, seats: seats, backoff: { _ in .milliseconds(5) })
  client.connect()
  transport.drop()
  try? await Task.sleep(for: .milliseconds(40))
  #expect(transport.connectCalls == 1, "sitting at the menu: no silent background retries")

  client.connect()
  transport.serverSends(RelayFixtures.roomCreated)
  transport.drop()
  #expect(await eventually { transport.connectCalls == 3 })
  #expect(transport.lastSent("rejoin")?["token"] as? String == "ec0a7ab35c44deba77d0e4f90f530202")
}
