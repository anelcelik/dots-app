// Screen router + game orchestration -- the Swift counterpart of app.js.
// The SwiftUI layer only renders what's here and forwards taps; every
// rule about what happens next (bot turns, timers, relay messages,
// reconnects) lives in this file so it can be tested on Linux without a
// UI.
//
// Online play speaks the exact relay protocol app.js does, so app and
// browser players share rooms. Offline play (vs bots, pass & play) never
// touches the network at all.

import Foundation
import Observation

/// Delays the model waits on. Tests swap in near-zero ones.
public struct ModelTiming: Sendable {
  var botDelay: @Sendable () -> Duration
  var resultDelay: Duration
  var toastDuration: Duration
  var turnTimer: @Sendable (Int) -> Duration
  var relayBackoff: @Sendable (Int) -> Duration

  public static let standard = ModelTiming(
    botDelay: { .milliseconds(Int.random(in: 380...600)) },
    resultDelay: .milliseconds(700),
    toastDuration: .milliseconds(3200),
    turnTimer: { .seconds($0) },
    relayBackoff: RelayClient.defaultBackoff
  )
}

@MainActor
@Observable
public final class AppModel {
  public private(set) var playerName: String?
  public private(set) var screen: Screen = .name
  public private(set) var match: Match?
  public private(set) var toast: Toast?
  public private(set) var result: ResultSummary?
  /// Vibration on taps, captures and wins. On unless turned off in Settings.
  public private(set) var hapticsEnabled = true
  /// Goes up when this is a good moment to ask for an App Store rating (a
  /// win, after a few finished games). The view hands it to iOS, which
  /// decides whether the rating sheet really shows (3 times a year at most).
  public private(set) var reviewRequests = 0

  /// Fed by the app's network path monitor; only used to grey out the
  /// online buttons, never to block anything.
  public var isNetworkAvailable = true

  public var botSetup = BotSetup()
  public var localSetup = LocalSetup()
  public var roomSetup = RoomSetup()

  private let defaults: UserDefaults
  private let timing: ModelTiming
  private let makeTransport: @MainActor () -> RelayTransport
  private let seats: SeatStore

  @ObservationIgnored private var relay: RelayClient?
  @ObservationIgnored private var wasConnected = false
  // Actions that need a live socket (join_room, queue_random, ...) wait
  // here until the connection opens -- same idea as app.js's
  // onConnectedQueue.
  @ObservationIgnored private var onConnectedQueue: [@MainActor (RelayClient) -> Void] = []
  @ObservationIgnored private var pendingJoinCode: String?
  @ObservationIgnored private var didBoot = false
  @ObservationIgnored private var lastOfflineConfig: OfflineConfig?
  @ObservationIgnored private var botTask: Task<Void, Never>?
  @ObservationIgnored private var timerTask: Task<Void, Never>?
  @ObservationIgnored private var resultTask: Task<Void, Never>?
  @ObservationIgnored private var toastTask: Task<Void, Never>?
  @ObservationIgnored var now: @MainActor () -> Date = { Date() }
  /// Who opens an offline game -- random, so it isn't always you.
  @ObservationIgnored var pickFirstPlayer: @MainActor (Int) -> Int = { Int.random(in: 0..<$0) }

  static let nameKey = "dots_name"
  static let hapticsKey = "dots_haptics"
  static let finishedKey = "dots_games_finished"
  static let reviewAskedKey = "dots_review_asked_at"
  public static let inviteBaseURL = URL(string: "https://dots.simplegames.xyz/r/")!

  public convenience init() {
    self.init(defaults: .standard, timing: .standard, makeTransport: { WebSocketTransport() })
  }

  init(defaults: UserDefaults, timing: ModelTiming, makeTransport: @escaping @MainActor () -> RelayTransport) {
    self.defaults = defaults
    self.timing = timing
    self.makeTransport = makeTransport
    self.seats = SeatStore(defaults: defaults)
    self.playerName = defaults.string(forKey: Self.nameKey)
      .flatMap(Self.sanitizeName)
      .flatMap { NameFilter.isOffensive($0) ? nil : $0 }
    self.hapticsEnabled = defaults.object(forKey: Self.hapticsKey) as? Bool ?? true
  }

  /// The app as launched for the App Store screenshots: the name
  /// "PixelFox" already picked, nothing saved, no network.
  public static func forStoreScreenshots() -> AppModel {
    let suite = "dots-store-screenshots"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    defaults.set(StoreScene.you, forKey: nameKey)
    return AppModel(defaults: defaults, timing: .standard, makeTransport: { OfflineTransport() })
  }

  /// Opens straight into one of the App Store screenshot scenes.
  public func show(_ scene: StoreScene) {
    boot()
    switch scene {
    case .menu:
      screen = .mode
    case .friends:
      screen = .friends
    case .howTo:
      screen = .howTo
    case .botGame, .partyGame, .win:
      guard let m = scene.match(), let state = m.state else { return }
      match = m
      screen = .game
      if scene == .win { result = makeResult(m, state) }
    }
  }

  // MARK: - Boot / name

  public func boot() {
    guard !didBoot else { return }
    didBoot = true
    if playerName == nil {
      screen = .name
      return
    }
    afterHaveName()
  }

  public func submitName(_ raw: String) {
    guard let name = Self.sanitizeName(raw) else {
      showToast("Enter a name first")
      return
    }
    // Other players see this name online.
    if NameFilter.isOffensive(name) {
      showToast("Please pick a different name")
      return
    }
    playerName = name
    defaults.set(name, forKey: Self.nameKey)
    afterHaveName()
  }

  private func afterHaveName() {
    if let code = pendingJoinCode {
      pendingJoinCode = nil
      beginJoin(code)
      return
    }
    if let active = seats.active {
      // Relaunched mid-match: try to reclaim the seat. RelayClient sends
      // the rejoin itself as soon as the socket opens; resynced or
      // rejoin_failed lands in handleServerMessage.
      screen = .joining(.join(code: active.code))
      let client = relayClient()
      if client.needsConnect { client.connect() }
      return
    }
    screen = .mode
  }

  public func setHapticsEnabled(_ enabled: Bool) {
    hapticsEnabled = enabled
    defaults.set(enabled, forKey: Self.hapticsKey)
  }

  /// Plain menu navigation (mode, how-to, the setup screens, rename).
  public func navigate(to destination: Screen) {
    screen = destination
  }

  // MARK: - Online: random / friends

  public func playRandom() {
    guard let name = playerName else { return }
    startFresh()
    screen = .randomWait
    withRelay { $0.queueRandom(name: name) }
  }

  public func cancelWaiting() {
    relay?.leave()
    onConnectedQueue = []
    match = nil
    screen = .mode
  }

  public func createRoom() {
    guard let name = playerName else { return }
    let config = RoomConfig(rows: roomSetup.size, columns: roomSetup.size, players: roomSetup.players, turnTimerSec: roomSetup.turnTimerSec)
    startFresh()
    screen = .joining(.create)
    withRelay { $0.createRoom(config, name: name) }
  }

  public func joinRoom(code raw: String) {
    guard let code = Self.normalizeRoomCode(raw) else {
      showToast("Room codes are 6 letters or numbers")
      return
    }
    beginJoin(code)
  }

  public func handleDeepLink(_ url: URL) {
    guard let code = Self.roomCode(fromInviteURL: url) else { return }
    if playerName == nil {
      pendingJoinCode = code
      screen = .name
      return
    }
    if match?.online?.code == code { return } // already in that room
    beginJoin(code)
  }

  private func beginJoin(_ code: String) {
    guard let name = playerName else {
      pendingJoinCode = code
      screen = .name
      return
    }
    startFresh()
    screen = .joining(.join(code: code))
    withRelay { $0.joinRoom(code: code, name: name) }
  }

  public func startOnlineGame() {
    relay?.startGame()
  }

  /// Clears whatever came before a new online action. A stale rejoin
  /// pointer would otherwise race an auto-rejoin against the fresh
  /// create/join/queue -- the player has moved on.
  private func startFresh() {
    cancelGameTasks()
    if match?.isOnline == true { relay?.leave() }
    match = nil
    result = nil
    onConnectedQueue = []
    seats.active = nil
  }

  // MARK: - Offline: vs bots / pass & play

  struct OfflineConfig: Equatable {
    var rows: Int
    var columns: Int
    var seats: [SeatController]
    var names: [String]
    var turnTimerSec: Int
  }

  public func startBotGame() {
    let difficulty = botSetup.difficulty
    let count = min(3, max(1, botSetup.opponents))
    var seats: [SeatController] = [.human]
    var names = [displayPlayerName]
    for i in 0..<count {
      seats.append(.bot(difficulty))
      // Short on purpose -- the difficulty shows in the status line.
      names.append(count == 1 ? "Bot" : "Bot \(i + 1)")
    }
    startOfflineGame(OfflineConfig(rows: botSetup.board.rows, columns: botSetup.board.columns, seats: seats, names: names, turnTimerSec: 0))
  }

  public func startLocalGame() {
    let count = min(DotsEngine.maxPlayers, max(DotsEngine.minPlayers, localSetup.players))
    let names = (0..<count).map { i in
      Self.sanitizeName(localSetup.names[i])
        .flatMap { NameFilter.isOffensive($0) ? nil : $0 } ?? defaultLocalName(seat: i)
    }
    startOfflineGame(OfflineConfig(
      rows: localSetup.board.rows,
      columns: localSetup.board.columns,
      seats: Array(repeating: .human, count: count),
      names: names,
      turnTimerSec: localSetup.turnTimerSec
    ))
  }

  public func defaultLocalName(seat: Int) -> String {
    seat == 0 ? displayPlayerName : "Player \(seat + 1)"
  }

  /// `announceStart: false` when another toast is already explaining
  /// what's going on (the Play Random fallback).
  private func startOfflineGame(_ config: OfflineConfig, announceStart: Bool = true) {
    abandonOnlineSession()
    cancelGameTasks()
    guard case .success(var state) = DotsEngine.createGame(rows: config.rows, columns: config.columns, players: config.seats.count) else {
      showToast("Couldn't start that game")
      return
    }
    // The engine always opens with seat 0; offline, any seat may open. A
    // local-only tweak -- online, the relay decides who starts.
    let first = pickFirstPlayer(config.seats.count)
    state.currentPlayer = (0..<config.seats.count).contains(first) ? first : 0
    lastOfflineConfig = config
    let players = config.names.enumerated().map { Player(seat: $0.offset, name: $0.element, connected: true) }
    let m = Match(mode: .offline(seats: config.seats, turnTimerSec: config.turnTimerSec), players: players, state: state)
    match = m
    result = nil
    screen = .game
    if announceStart {
      let opener = state.currentPlayer
      let you = !Self.isSharedDevice(m) && opener == Self.viewerSeat(m)
      showToast(you ? "You go first" : "\(playerName(opener, in: m)) goes first", kind: .info)
    }
    advanceOfflineTurn()
  }

  /// An offline game owns the device: drop any online seat (telling the
  /// relay, if we still can) and close the socket so a late reconnect
  /// can't yank the player out of their game.
  private func abandonOnlineSession() {
    onConnectedQueue = []
    if let relay {
      if relay.isConnected && relay.hasActiveMatch { relay.leave() }
      relay.close()
    }
    seats.active = nil
    wasConnected = false
  }

  private func advanceOfflineTurn() {
    guard let m = match, case .offline(let seats, let timer) = m.mode, let state = m.state else { return }
    timerTask?.cancel()
    if state.gameOver {
      match?.turnDeadline = nil
      scheduleResult()
      return
    }
    guard seats.indices.contains(state.currentPlayer) else { return }
    switch seats[state.currentPlayer] {
    case .bot(let difficulty):
      match?.turnDeadline = nil
      scheduleBotTurn(difficulty)
    case .human:
      if timer > 0 { armLocalTimer(timer) } else { match?.turnDeadline = nil }
    }
  }

  private func scheduleBotTurn(_ difficulty: BotDifficulty) {
    guard let m = match else { return }
    let id = m.id, serial = m.moveSerial
    let delay = timing.botDelay()
    botTask?.cancel()
    botTask = Task { [weak self] in
      try? await Task.sleep(for: delay)
      guard !Task.isCancelled else { return }
      self?.runBotTurn(matchID: id, serial: serial, difficulty: difficulty)
    }
  }

  private func runBotTurn(matchID: UUID, serial: Int, difficulty: BotDifficulty) {
    guard let m = match, m.id == matchID, m.moveSerial == serial, let state = m.state, !state.gameOver else { return }
    guard let edge = Bot.chooseMove(state, difficulty: difficulty) else { return }
    applyOfflineMove(edge, by: state.currentPlayer)
  }

  // Offline turn timer. What the relay does online for a player who runs
  // out the clock, done locally: a random free edge gets played for them.
  private func armLocalTimer(_ seconds: Int) {
    guard var m = match else { return }
    m.turnDeadline = now().addingTimeInterval(TimeInterval(seconds))
    match = m
    let id = m.id, serial = m.moveSerial
    let wait = timing.turnTimer(seconds)
    timerTask?.cancel()
    timerTask = Task { [weak self] in
      try? await Task.sleep(for: wait)
      guard !Task.isCancelled else { return }
      self?.localTurnTimedOut(matchID: id, serial: serial)
    }
  }

  private func localTurnTimedOut(matchID: UUID, serial: Int) {
    guard let m = match, m.id == matchID, m.moveSerial == serial, let state = m.state, !state.gameOver,
          let edge = DotsEngine.legalMoves(state).randomElement() else { return }
    showToast("Time's up — a random edge was played", kind: .info)
    applyOfflineMove(edge, by: state.currentPlayer)
  }

  private func applyOfflineMove(_ edge: Edge, by seat: Int) {
    guard var m = match, let state = m.state,
          case .success(let r) = DotsEngine.applyMove(state, edge: edge, by: seat) else { return }
    m.state = r.state
    m.moveSerial += 1
    m.lastMove = LastMove(edge: edge, boxes: r.boxesCompleted, by: seat, at: now(), serial: m.moveSerial)
    // On a shared device the next player didn't see the last move happen,
    // so it always glows; otherwise only someone else's move does.
    m.highlightEdge = (Self.isSharedDevice(m) || seat != Self.viewerSeat(m)) ? edge : nil
    match = m
    advanceOfflineTurn()
  }

  // MARK: - Shared game actions

  public func tap(_ edge: Edge) {
    guard let m = match, let state = m.state, !state.gameOver, result == nil else { return }
    switch m.mode {
    case .offline(let seats, _):
      guard seats.indices.contains(state.currentPlayer), seats[state.currentPlayer] == .human else { return }
      applyOfflineMove(edge, by: state.currentPlayer)
    case .online(let info):
      guard state.currentPlayer == info.seat, m.pendingEdge == nil,
            DotsEngine.isValidEdge(edge, in: state.config), !state.isClaimed(edge),
            let relay, relay.isConnected else { return }
      match?.pendingEdge = edge
      relay.move(edge)
    }
  }

  public func leaveGame() {
    if match?.isOnline == true { relay?.leave() }
    cancelGameTasks()
    result = nil
    match = nil
    screen = .mode
  }

  public func playAgain() {
    guard let m = match else { return }
    result = nil
    switch m.mode {
    case .offline:
      if let config = lastOfflineConfig { startOfflineGame(config) }
    case .online(let info):
      if info.kind == .random {
        playRandom()
      } else {
        match = nil
        screen = .friends
      }
    }
  }

  public func backToMenu() {
    cancelGameTasks()
    result = nil
    match = nil
    screen = .mode
  }

  private func cancelGameTasks() {
    botTask?.cancel()
    timerTask?.cancel()
    resultTask?.cancel()
    botTask = nil
    timerTask = nil
    resultTask = nil
  }

  private func scheduleResult() {
    guard let m = match else { return }
    let id = m.id
    let delay = timing.resultDelay
    resultTask?.cancel()
    resultTask = Task { [weak self] in
      try? await Task.sleep(for: delay)
      guard !Task.isCancelled, let self, self.match?.id == id else { return }
      self.showResultNow()
    }
  }

  private func showResultNow() {
    guard let m = match, let state = m.state else { return }
    result = makeResult(m, state)
    noteFinishedGame(m, state)
  }

  private func noteFinishedGame(_ m: Match, _ state: GameState) {
    let finished = defaults.integer(forKey: Self.finishedKey) + 1
    defaults.set(finished, forKey: Self.finishedKey)
    let winner = DotsEngine.computeResult(state).winner
    // Pass & Play: somebody at this phone won, which is a happy moment too.
    let won = Self.isSharedDevice(m) ? winner != nil : winner == Self.viewerSeat(m)
    let asked = defaults.object(forKey: Self.reviewAskedKey) as? Int
    if Self.shouldAskForReview(finished: finished, won: won, lastAskedAt: asked) {
      defaults.set(finished, forKey: Self.reviewAskedKey)
      reviewRequests += 1
    }
  }

  /// After a win, from the third finished game on, and then not again for
  /// another 15 games.
  nonisolated static func shouldAskForReview(finished: Int, won: Bool, lastAskedAt: Int?) -> Bool {
    guard won, finished >= 3 else { return false }
    guard let last = lastAskedAt else { return true }
    return finished - last >= 15
  }

  private func makeResult(_ m: Match, _ state: GameState) -> ResultSummary {
    let outcome = DotsEngine.computeResult(state)
    let you = Self.viewerSeat(m)
    let shared = Self.isSharedDevice(m)
    let headline: String
    if let winner = outcome.winner {
      let name = m.players.first { $0.seat == winner }?.name ?? "Opponent"
      if shared {
        headline = "\(name) wins! 🎉"
      } else {
        headline = winner == you ? "You win! 🎉" : "\(name) wins"
      }
    } else {
      headline = "It's a tie!"
    }
    let rows = m.players
      .map { p in
        ResultRow(
          seat: p.seat,
          name: shared || p.seat != you ? p.name : "\(p.name) (you)",
          score: state.scores.indices.contains(p.seat) ? state.scores[p.seat] : 0,
          colorIndex: colorIndex(forSeat: p.seat, in: m)
        )
      }
      .sorted { $0.score != $1.score ? $0.score > $1.score : $0.seat < $1.seat }
    let again: String
    switch m.mode {
    case .offline: again = "Play Again"
    case .online(let info): again = info.kind == .random ? "Find Another Match" : "New Room"
    }
    return ResultSummary(headline: headline, rows: rows, playAgainTitle: again)
  }

  // MARK: - App lifecycle

  public func sceneDidBecomeActive() {
    // iOS tears the socket down while suspended -- get back into a live
    // match right away instead of waiting out the backoff.
    if let relay, relay.hasActiveMatch, relay.needsConnect { relay.connect() }
    // Time spent in the background doesn't count against an offline turn.
    if let m = match, case .offline(let seats, let timer) = m.mode, timer > 0, let state = m.state, !state.gameOver,
       seats.indices.contains(state.currentPlayer), seats[state.currentPlayer] == .human {
      armLocalTimer(timer)
    }
  }

  public func sceneDidEnterBackground() {
    if case .offline = match?.mode {
      timerTask?.cancel()
      match?.turnDeadline = nil
    }
  }

  // MARK: - Toasts

  public func showToast(_ message: String, kind: Toast.Kind = .error) {
    let toast = Toast(message: message, kind: kind)
    self.toast = toast
    toastTask?.cancel()
    let duration = timing.toastDuration
    toastTask = Task { [weak self] in
      try? await Task.sleep(for: duration)
      guard !Task.isCancelled, let self, self.toast?.id == toast.id else { return }
      self.toast = nil
    }
  }

  // MARK: - Relay plumbing

  private func relayClient() -> RelayClient {
    if let relay { return relay }
    let client = RelayClient(transport: makeTransport(), seats: seats, backoff: timing.relayBackoff)
    client.onMessage = { [weak self] message in self?.handleServerMessage(message) }
    client.onStatusChange = { [weak self] status in self?.handleStatusChange(status) }
    relay = client
    return client
  }

  private func withRelay(_ action: @escaping @MainActor (RelayClient) -> Void) {
    let client = relayClient()
    if client.isConnected {
      action(client)
      return
    }
    onConnectedQueue.append(action)
    if client.needsConnect { client.connect() }
  }

  private var isWaitingOnRelay: Bool {
    if case .joining = screen { return true }
    return screen == .randomWait
  }

  private func handleStatusChange(_ status: RelayStatus) {
    switch status {
    case .connected:
      wasConnected = true
      let queued = onConnectedQueue
      onConnectedQueue = []
      if let relay { for action in queued { action(relay) } }
    case .disconnected:
      let dropped = wasConnected
      wasConnected = false
      if match?.isOnline == true {
        match?.pendingEdge = nil
        // Once per drop, not once per failed reconnect attempt.
        if dropped { showToast("Connection lost — trying to reconnect…") }
      } else if match == nil && isWaitingOnRelay {
        // The handshake never completed (or dropped) while waiting on
        // create/join/queue -- there's no match yet, so nothing will
        // reconnect on its own and the spinner would spin forever. Likely
        // cause: a network that blocks the relay's non-standard port.
        onConnectedQueue = []
        showToast("Couldn't reach the game server — check your connection and try again")
        screen = .mode
      }
    case .idle, .connecting:
      break
    }
  }

  private func handleServerMessage(_ message: ServerMessage) {
    // An offline game never reacts to stray relay traffic.
    if case .offline = match?.mode { return }
    // The web game sends whatever name was typed there: a rude one shows
    // as "Player N".
    var msg = message
    msg.players = msg.players?.map(NameFilter.clean)

    switch msg.type {
    case "queued":
      return

    case "no_match_found":
      // Nobody else around after the relay's full wait, and it already
      // dropped us from the queue. Fall back to the same offline bot as
      // "Play vs Bot" (medium, 6x6 -- Play Random's own board).
      guard screen == .randomWait else { return }
      showToast("No one else around right now — you're playing a bot", kind: .info)
      startOfflineGame(OfflineConfig(rows: 6, columns: 6, seats: [.human, .bot(.medium)], names: [displayPlayerName, "Bot"], turnTimerSec: 0), announceStart: false)

    case "matched":
      guard let code = msg.code, let seat = msg.seat, let config = msg.config else { return }
      match = Match(mode: .online(OnlineInfo(kind: .random, code: code, seat: seat, config: config, isHost: false)), players: msg.players ?? [])

    case "room_created":
      guard let code = msg.code, let seat = msg.seat, let config = msg.config else { return }
      let me = Player(seat: seat, name: playerName ?? "", connected: true)
      match = Match(mode: .online(OnlineInfo(kind: .privateRoom, code: code, seat: seat, config: config, isHost: true)), players: msg.players ?? [me])
      screen = .lobby

    case "room_joined":
      guard let code = msg.code, let seat = msg.seat, let config = msg.config else { return }
      match = Match(mode: .online(OnlineInfo(kind: .privateRoom, code: code, seat: seat, config: config, isHost: seat == 0)), players: msg.players ?? [])
      screen = .lobby

    case "lobby_update":
      guard var m = match, var info = m.online else { return }
      if let players = msg.players { m.players = players }
      if let config = msg.config { info.config = config }
      if let host = msg.hostSeat { info.isHost = info.seat == host }
      m.mode = .online(info)
      match = m

    case "game_started":
      guard var m = match, var info = m.online, let state = msg.state, state.isWellFormed else { return }
      if let seat = msg.seat { info.seat = seat }
      m.mode = .online(info)
      m.state = state
      if let players = msg.players { m.players = players }
      m.lastMove = nil
      m.highlightEdge = nil
      m.pendingEdge = nil
      m.reconnectBanner = nil
      m.turnDeadline = onlineDeadline(info)
      match = m
      result = nil
      screen = .game

    case "move_applied", "turn_timeout":
      applyRemoteMove(msg)

    case "player_disconnected":
      guard var m = match, let seat = msg.seat else { return }
      setConnected(false, seat: seat, in: &m)
      if m.state != nil {
        m.reconnectBanner = "\(playerName(seat, in: m)) disconnected — waiting for them to reconnect…"
      }
      match = m

    case "player_reconnected":
      guard var m = match, let seat = msg.seat else { return }
      setConnected(true, seat: seat, in: &m)
      if m.players.allSatisfy(\.isConnected) { m.reconnectBanner = nil }
      match = m

    case "player_left":
      guard var m = match, let seat = msg.seat else { return }
      let name = playerName(seat, in: m)
      setConnected(false, seat: seat, in: &m)
      if msg.gameOver == true, var state = m.state {
        state.gameOver = true
        if let scores = msg.result?.scores, scores.count == state.scores.count { state.scores = scores }
        m.state = state
        m.turnDeadline = nil
        m.pendingEdge = nil
        match = m
        cancelGameTasks()
        showToast("\(name) left — game over")
        showResultNow()
      } else {
        match = m
        showToast("\(name) left")
      }

    case "resynced":
      guard let seat = msg.seat, let config = msg.config else { return }
      // The message doesn't repeat the room code -- recover it from the
      // same pointer the rejoin was sent with.
      let code = match?.online?.code ?? relay?.activeMatchCode ?? ""
      let kind = match?.online?.kind ?? .privateRoom
      let info = OnlineInfo(kind: kind, code: code, seat: seat, config: config, isHost: seat == 0)
      if let state = msg.state, state.isWellFormed {
        var m = Match(mode: .online(info), players: msg.players ?? [], state: state)
        // The relay doesn't say how much of the in-flight turn is left, so
        // this restarts a full countdown -- display only; the relay's own
        // timer is what actually counts.
        m.turnDeadline = state.gameOver ? nil : onlineDeadline(info)
        match = m
        screen = .game
        if msg.gameOver == true || state.gameOver { showResultNow() } else { result = nil }
      } else {
        // Reconnected mid-lobby rather than mid-game.
        match = Match(mode: .online(info), players: msg.players ?? [])
        result = nil
        screen = .lobby
      }

    case "rejoin_failed":
      match = nil
      result = nil
      showToast("Couldn't reconnect to your game")
      screen = .mode

    case "room_closed":
      match = nil
      result = nil
      showToast(msg.reason == "host_left" ? "The host left — room closed" : "Room closed (idle too long)")
      screen = .mode

    case "error":
      match?.pendingEdge = nil
      let reason = msg.reason ?? ""
      if match?.state != nil {
        // Mid-game. A host's Start racing the relay's own auto-start (a
        // room starts by itself once it's full) is harmless; anything
        // else is worth a toast, but never a reason to drop the game.
        if reason != "game_already_started" { showToast(Self.describeError(reason)) }
        return
      }
      showToast(Self.describeError(reason))
      if ["code_not_found", "room_full", "game_already_started", "already_in_room"].contains(reason) || isWaitingOnRelay {
        match = nil
        screen = .mode
      }

    default:
      return
    }
  }

  private func applyRemoteMove(_ msg: ServerMessage) {
    guard var m = match, let info = m.online, var state = m.state else { return }
    if let edge = msg.edge, let by = msg.by ?? msg.seat,
       case .success(let r) = DotsEngine.applyMove(state, edge: edge, by: by) {
      state = r.state
      m.moveSerial += 1
      m.lastMove = LastMove(edge: edge, boxes: r.boxesCompleted, by: by, at: now(), serial: m.moveSerial)
      m.highlightEdge = by == info.seat ? nil : edge
    }
    // The relay is authoritative: where its view of the turn, score or
    // game-over differs from our replay, take its word over drifting.
    if let next = msg.nextPlayer, (0..<state.config.players).contains(next) { state.currentPlayer = next }
    if let scores = msg.scores, scores.count == state.scores.count { state.scores = scores }
    if msg.gameOver == true { state.gameOver = true }
    m.state = state
    m.pendingEdge = nil
    // The relay resets its own timer after every move, extra turn or not.
    m.turnDeadline = state.gameOver ? nil : onlineDeadline(info)
    match = m
    if state.gameOver { scheduleResult() }
  }

  private func onlineDeadline(_ info: OnlineInfo) -> Date? {
    guard let seconds = info.config.turnTimerSec, seconds > 0 else { return nil }
    return now().addingTimeInterval(TimeInterval(seconds))
  }

  private func setConnected(_ connected: Bool, seat: Int, in m: inout Match) {
    if let i = m.players.firstIndex(where: { $0.seat == seat }) { m.players[i].connected = connected }
  }

  private func playerName(_ seat: Int, in m: Match) -> String {
    m.players.first { $0.seat == seat }?.name ?? "A player"
  }

  // MARK: - Derived state for the UI

  public var displayPlayerName: String { playerName ?? "You" }

  /// The seat drawn as "you" (blue). Offline that's the first human seat,
  /// which on a shared device makes every seat its own absolute color.
  public var viewerSeat: Int { match.map(Self.viewerSeat) ?? 0 }
  public var isSharedDevice: Bool { match.map(Self.isSharedDevice) ?? false }

  static func viewerSeat(_ m: Match) -> Int {
    switch m.mode {
    case .online(let info): info.seat
    case .offline(let seats, _): seats.firstIndex(of: .human) ?? 0
    }
  }

  static func isSharedDevice(_ m: Match) -> Bool {
    if case .offline(let seats, _) = m.mode { return seats.filter { $0 == .human }.count > 1 }
    return false
  }

  /// Whether a tap on the board right now would do anything.
  public var isLocalTurn: Bool {
    guard let m = match, let state = m.state, !state.gameOver, result == nil else { return false }
    switch m.mode {
    case .offline(let seats, _):
      return seats.indices.contains(state.currentPlayer) && seats[state.currentPlayer] == .human
    case .online(let info):
      return state.currentPlayer == info.seat && m.pendingEdge == nil
    }
  }

  /// 0 = blue, 1 = red, 2 = green, 3 = orange -- relative to the viewer,
  /// mirroring board.js's relativeClass(), so you always see yourself as
  /// blue whichever seat you're in.
  public func colorIndex(forSeat seat: Int) -> Int {
    guard let m = match else { return 0 }
    return colorIndex(forSeat: seat, in: m)
  }

  private func colorIndex(forSeat seat: Int, in m: Match) -> Int {
    let total = max(1, m.state?.config.players ?? m.online?.config.players ?? m.players.count)
    return ((seat - Self.viewerSeat(m)) % total + total) % total
  }

  /// Per-seat box label: the owner's initial, numbered in seat order
  /// when players share one (Bot 1/2/3 -> B1/B2/B3) so ownership never
  /// depends on color alone.
  public var boxLabels: [String] {
    guard let m = match else { return [] }
    let total = m.state?.config.players ?? m.players.count
    let initials = (0..<total).map { seat in Self.initial(m.players.first { $0.seat == seat }?.name) }
    var seen: [String: Int] = [:]
    return initials.map { initial in
      guard initials.filter({ $0 == initial }).count > 1 else { return initial }
      let n = (seen[initial] ?? 0) + 1
      seen[initial] = n
      return "\(initial)\(n)"
    }
  }

  public static func initial(_ name: String?) -> String {
    guard let first = name?.trimmingCharacters(in: .whitespaces).first else { return "?" }
    return String(first).uppercased()
  }

  public func displayName(for player: Player) -> String {
    !isSharedDevice && player.seat == viewerSeat ? "\(player.name) (you)" : player.name
  }

  public func legendName(for player: Player) -> String {
    !isSharedDevice && player.seat == viewerSeat ? "You" : player.name
  }

  private func botDifficulty(_ seat: Int) -> BotDifficulty? {
    if case .offline(let seats, _) = match?.mode, seats.indices.contains(seat), case .bot(let difficulty) = seats[seat] {
      return difficulty
    }
    return nil
  }

  private func isBot(_ seat: Int) -> Bool { botDifficulty(seat) != nil }

  public func turnLabel(for player: Player) -> String {
    guard let state = match?.state else { return "" }
    if !player.isConnected { return "reconnecting…" }
    guard state.currentPlayer == player.seat, !state.gameOver else { return "" }
    if isBot(player.seat) { return "thinking…" }
    if isSharedDevice || player.seat == viewerSeat { return "Your turn" }
    return "playing…"
  }

  public var statusTitle: String {
    guard let m = match, let state = m.state else { return "" }
    if state.gameOver { return "Game over" }
    if !isSharedDevice && state.currentPlayer == viewerSeat { return "Your turn" }
    return "\(playerName(state.currentPlayer, in: m))'s turn"
  }

  public var statusSubtitle: String {
    guard let m = match, let state = m.state, !state.gameOver else { return "" }
    if let winner = clinchedSeat {
      return !isSharedDevice && winner == viewerSeat ? "You've clinched it! 🎉" : "\(playerName(winner, in: m)) has clinched it"
    }
    if let difficulty = botDifficulty(state.currentPlayer) { return "\(difficulty.label) · thinking…" }
    if isSharedDevice { return "Pass the phone, then tap an edge" }
    return state.currentPlayer == viewerSeat ? "Tap an edge to claim it" : "Waiting…"
  }

  /// Live countdown when a turn timer is running, the board size otherwise.
  /// Live countdown while a turn timer is running, nil otherwise.
  public func timerBadge(at date: Date) -> Badge? {
    guard let state = match?.state, !state.gameOver, let deadline = match?.turnDeadline else { return nil }
    let remaining = max(0, Int(deadline.timeIntervalSince(date).rounded(.up)))
    return Badge(text: "⏱ \(remaining)s", urgent: remaining <= 5)
  }

  /// Boxes nobody owns yet -- every point still up for grabs.
  public var boxesLeft: Int? {
    match?.state.map { state in state.boxes.filter { $0 == -1 }.count }
  }

  /// The seat that has already won on points: more boxes than anyone else
  /// could reach even by taking every box that's left.
  public var clinchedSeat: Int? {
    match?.state.flatMap(Self.clinchedSeat(in:))
  }

  static func clinchedSeat(in state: GameState) -> Int? {
    let left = state.boxes.filter { $0 == -1 }.count
    guard !state.gameOver, left > 0,
          let best = state.scores.max(), let leader = state.scores.firstIndex(of: best) else { return nil }
    let others = state.scores.indices.filter { $0 != leader }.map { state.scores[$0] }
    return others.allSatisfy { best > $0 + left } ? leader : nil
  }

  public var inviteURL: URL? {
    guard let code = match?.online?.code else { return nil }
    return Self.inviteBaseURL.appendingPathComponent(code)
  }

  // MARK: - Pure helpers

  /// Same rules as app.js's sanitizeNameClient (and the relay's own):
  /// strip control characters, collapse whitespace, cap at 16 UTF-16
  /// units -- cut on a whole character so an emoji is never split.
  public static func sanitizeName(_ raw: String) -> String? {
    var scalars = String.UnicodeScalarView()
    scalars.append(contentsOf: raw.unicodeScalars.filter { s in
      !((0x00...0x1F).contains(s.value) || (0x7F...0x9F).contains(s.value))
    })
    let collapsed = String(scalars).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    var out = ""
    var units = 0
    for ch in collapsed {
      let n = ch.utf16.count
      if units + n > 16 { break }
      out.append(ch)
      units += n
    }
    out = out.trimmingCharacters(in: .whitespaces)
    return out.isEmpty ? nil : out
  }

  public static func normalizeRoomCode(_ raw: String) -> String? {
    let code = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    guard code.count == 6, code.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
    return code
  }

  /// https://dots.simplegames.xyz/r/ABC123 (what the web's Copy Invite
  /// Link produces), or the same path under any host/scheme.
  static func roomCode(fromInviteURL url: URL) -> String? {
    var parts = url.path.split(separator: "/").map(String.init)
    if let host = url.host, host == "r", url.scheme != "https", url.scheme != "http" { parts.insert(host, at: 0) }
    guard parts.count == 2, parts[0] == "r" else { return nil }
    return normalizeRoomCode(parts[1])
  }

  static func describeError(_ reason: String) -> String {
    switch reason {
    case "code_not_found": "Room not found"
    case "room_full": "That room is full"
    case "game_already_started": "That game already started"
    case "queue_full": "Matchmaking is busy — try again in a moment"
    case "server_full": "Server is at capacity — try again shortly"
    case "rate_limited": "Slow down a little and try again"
    case "not_enough_players": "Need at least 2 players to start"
    case "already_in_room": "Already in a game"
    default: "Something went wrong"
    }
  }
}
