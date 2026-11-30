import Foundation
import Testing
@testable import DotsCore

extension ModelTiming {
  /// Near-zero delays so bot turns, timers and result sheets resolve
  /// within a test's polling window.
  static let immediate = ModelTiming(
    botDelay: { .zero },
    resultDelay: .zero,
    toastDuration: .seconds(60),
    turnTimer: { _ in .milliseconds(5) },
    relayBackoff: { _ in .milliseconds(5) }
  )
}

/// Fresh, isolated defaults per test so nothing leaks between them.
func scratchDefaults() -> UserDefaults {
  let suite = "dots-tests-\(UUID().uuidString)"
  let defaults = UserDefaults(suiteName: suite)!
  defaults.removePersistentDomain(forName: suite)
  return defaults
}

/// Scripted stand-in for the relay socket: records what the client
/// sends, and lets a test push relay JSON back in.
@MainActor
final class MockTransport: RelayTransport {
  var onText: (@MainActor (String) -> Void)?
  var onStatusChange: (@MainActor (RelayStatus) -> Void)?
  var sent: [String] = []
  var connectCalls = 0
  /// When false, connect() never completes -- an unreachable relay.
  var opensOnConnect = true

  func connect() {
    connectCalls += 1
    onStatusChange?(.connecting)
    if opensOnConnect { onStatusChange?(.connected) }
  }

  func disconnect() {}

  func send(text: String) { sent.append(text) }

  func serverSends(_ json: String) { onText?(json) }
  func drop() { onStatusChange?(.disconnected) }

  var sentTypes: [String] { sent.compactMap { Self.field("type", in: $0) as? String } }

  func lastSent(_ type: String) -> [String: Any]? {
    sent.reversed().lazy.compactMap(Self.object).first { $0["type"] as? String == type }
  }

  private static func object(_ json: String) -> [String: Any]? {
    (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
  }

  private static func field(_ key: String, in json: String) -> Any? { object(json)?[key] }
}

@MainActor
func makeModel(name: String? = "Tester", transport: MockTransport = MockTransport(), defaults: UserDefaults = scratchDefaults()) -> AppModel {
  if let name { defaults.set(name, forKey: AppModel.nameKey) }
  let model = AppModel(defaults: defaults, timing: .immediate, makeTransport: { transport })
  model.pickFirstPlayer = { _ in 0 } // deterministic: tests that want a random start set their own
  return model
}

/// Polls `condition` until it holds (lets scheduled bot turns, timers
/// and result sheets run) or the timeout passes.
@MainActor
func eventually(_ timeout: Duration = .seconds(3), _ condition: @MainActor () -> Bool) async -> Bool {
  let clock = ContinuousClock()
  let deadline = clock.now + timeout
  while clock.now < deadline {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

// Relay messages exactly as captured from the live dots-relay.
enum RelayFixtures {
  static let roomCreated = #"{"type":"room_created","code":"QMP3DA","seat":0,"seatToken":"ec0a7ab35c44deba77d0e4f90f530202","config":{"rows":4,"columns":4,"players":2,"turnTimerSec":0}}"#
  static let roomJoined = #"{"type":"room_joined","code":"QMP3DA","seat":1,"seatToken":"f71a266612751277a4721f79f3ca90a2","config":{"rows":4,"columns":4,"players":2,"turnTimerSec":0}}"#

  static func gameStarted(seat: Int) -> String {
    #"{"type":"game_started","state":{"config":{"rows":4,"columns":4,"players":2},"hEdges":[[-1,-1,-1,-1],[-1,-1,-1,-1],[-1,-1,-1,-1],[-1,-1,-1,-1],[-1,-1,-1,-1]],"vEdges":[[-1,-1,-1,-1,-1],[-1,-1,-1,-1,-1],[-1,-1,-1,-1,-1],[-1,-1,-1,-1,-1]],"boxes":[-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1],"scores":[0,0],"currentPlayer":0,"edgesClaimed":0,"gameOver":false},"players":[{"seat":0,"name":"ProbeA","connected":true},{"seat":1,"name":"ProbeB","connected":true}],"currentPlayer":0,"seat":\#(seat)}"#
  }

  static func moveApplied(_ orient: String, _ r: Int, _ c: Int, by: Int, next: Int) -> String {
    #"{"type":"move_applied","edge":{"orient":"\#(orient)","r":\#(r),"c":\#(c)},"by":\#(by),"boxesCompleted":[],"scores":[0,0],"nextPlayer":\#(next),"gameOver":false}"#
  }

  static let playerLeftGameOver = #"{"type":"player_left","seat":1,"gameOver":true,"result":{"winner":0,"tied":[0],"scores":[0,0]}}"#
  static let gameAlreadyStarted = #"{"type":"error","reason":"game_already_started"}"#
}
