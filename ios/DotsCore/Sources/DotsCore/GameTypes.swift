// Value types AppModel publishes to the UI: which screen is up, the
// match in progress, setup choices, toasts and the result sheet.

import Foundation

public enum Screen: Equatable, Sendable {
  case name
  case mode
  case howTo
  case botSetup
  case localSetup
  case friends
  case randomWait
  case joining(JoiningKind)
  case lobby
  case game
}

public enum JoiningKind: Equatable, Sendable {
  case create
  case join(code: String)
}

/// Who plays a seat in an offline game.
public enum SeatController: Equatable, Sendable {
  case human
  case bot(BotDifficulty)
}

public struct OnlineInfo: Equatable, Sendable {
  public enum Kind: Equatable, Sendable {
    case random
    case privateRoom
  }

  public var kind: Kind
  public var code: String
  public var seat: Int
  public var config: RoomConfig
  public var isHost: Bool
}

public enum MatchMode: Equatable, Sendable {
  /// Everything on this device: vs bots, pass & play, or a mix.
  /// `turnTimerSec` 0 means no timer.
  case offline(seats: [SeatController], turnTimerSec: Int)
  case online(OnlineInfo)
}

/// The most recent move, so the board can animate exactly what changed.
public struct LastMove: Equatable, Sendable {
  public var edge: Edge
  public var boxes: [Int]
  public var by: Int
  public var at: Date
  public var serial: Int
}

public struct Match: Identifiable, Sendable {
  public let id = UUID()
  public var mode: MatchMode
  public var players: [Player]
  /// nil while an online room is still in its lobby.
  public var state: GameState?
  public var turnDeadline: Date?
  /// The "what did they just play" glow.
  public var highlightEdge: Edge?
  /// An online move sent to the relay but not yet echoed back.
  public var pendingEdge: Edge?
  public var lastMove: LastMove?
  public var moveSerial = 0
  public var reconnectBanner: String?

  init(mode: MatchMode, players: [Player], state: GameState? = nil) {
    self.mode = mode
    self.players = players
    self.state = state
  }

  public var isOnline: Bool {
    if case .online = mode { return true }
    return false
  }

  public var online: OnlineInfo? {
    if case .online(let info) = mode { return info }
    return nil
  }
}

// ---- Setup choices ----

public enum BoardSizeChoice: Hashable, Sendable {
  case square(Int)
  case custom
}

public struct BoardSizeSetting: Equatable, Sendable {
  public var choice: BoardSizeChoice = .square(6)
  public var customRows = 6
  public var customColumns = 6

  public init() {}

  public var rows: Int {
    switch choice {
    case .square(let n): n
    case .custom: min(DotsEngine.maxRows, max(DotsEngine.minRows, customRows))
    }
  }

  public var columns: Int {
    switch choice {
    case .square(let n): n
    case .custom: min(DotsEngine.maxColumns, max(DotsEngine.minColumns, customColumns))
    }
  }
}

public struct BotSetup: Equatable, Sendable {
  public var board = BoardSizeSetting()
  public var opponents = 1
  public var difficulty: BotDifficulty = .medium
  public init() {}
}

public struct LocalSetup: Equatable, Sendable {
  public var board = BoardSizeSetting()
  public var players = 2
  /// One per possible seat; blank means "use the default name".
  public var names = ["", "", "", ""]
  public var turnTimerSec = 0
  public init() {}
}

public struct RoomSetup: Equatable, Sendable {
  public var size = 6
  public var players = 4
  public var turnTimerSec = 0
  public init() {}
}

public enum SetupOptions {
  public static let boardSizes = [4, 5, 6, 7, 8, 9, 10]
  public static let playerCounts = [2, 3, 4]
  public static let botCounts = [1, 2, 3]
  public static let turnTimers = [0, 15, 30, 60]

  public static func timerLabel(_ seconds: Int) -> String {
    seconds == 0 ? "None" : "\(seconds)s"
  }
}

// ---- Feedback ----

public struct Toast: Equatable, Identifiable, Sendable {
  public enum Kind: Equatable, Sendable {
    case error
    case info
  }

  public let id = UUID()
  public let message: String
  public let kind: Kind
}

public struct ResultRow: Equatable, Identifiable, Sendable {
  public var seat: Int
  public var name: String
  public var score: Int
  public var colorIndex: Int
  public var id: Int { seat }
}

public struct ResultSummary: Equatable, Sendable {
  public var headline: String
  public var rows: [ResultRow]
  public var playAgainTitle: String
}

public struct Badge: Equatable, Sendable {
  public var text: String
  public var urgent: Bool
}
