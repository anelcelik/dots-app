// Entry point + screen orchestrator. No framework, no build step — plain
// DOM wiring over the sections declared in index.html. The substantial,
// reusable logic (game rules, bot, board rendering, relay protocol)
// lives in the imported modules; this file is just the router and glue.

import { createGame, applyMove, computeResult, MIN_ROWS, MAX_ROWS, MIN_COLUMNS, MAX_COLUMNS } from './dots-engine.js'
import { chooseMove } from './bot.js'
import { createBoard } from './board.js'
import { createClient } from './ws-client.js'

const qs = (id) => document.getElementById(id)

// ---- Name (persisted for the session only -- never sent anywhere but
// the relay's join/create/queue messages, never stored past a tab close) ----

const NAME_KEY = 'dots_name'

function sanitizeNameClient(raw) {
  const stripped = raw.replace(/[\x00-\x1F\x7F-\x9F]/g, '').replace(/\s+/g, ' ').trim()
  if (stripped.length === 0) return null
  return stripped.slice(0, 16)
}

function loadName() {
  try {
    return sessionStorage.getItem(NAME_KEY)
  } catch {
    return null
  }
}

function saveName(name) {
  try {
    sessionStorage.setItem(NAME_KEY, name)
  } catch {
    // ignore -- session just won't remember the name across a reload
  }
}

// ---- Screens ----

function showScreen(id) {
  for (const el of document.querySelectorAll('.screen')) el.hidden = el.id !== id
}

// ---- About / privacy ----

qs('mode-about').addEventListener('click', () => qs('about-modal').classList.add('show'))
qs('about-close').addEventListener('click', () => qs('about-modal').classList.remove('show'))

let toastTimer = null
function showToast(message, ms = 3200) {
  const el = qs('toast')
  el.textContent = message
  el.hidden = false
  clearTimeout(toastTimer)
  toastTimer = setTimeout(() => {
    el.hidden = true
  }, ms)
}

// ---- Chip row helper (board size / players / timer / difficulty pickers) ----

function wireChipRow(containerId) {
  const container = qs(containerId)
  const chips = [...container.querySelectorAll('.chip')]
  function apply() {
    for (const chip of chips) chip.classList.toggle('active', chip.dataset.value === container.dataset.value)
  }
  apply()
  for (const chip of chips) {
    chip.addEventListener('click', () => {
      container.dataset.value = chip.dataset.value
      apply()
    })
  }
  return {
    get: () => container.dataset.value,
    set: (v) => {
      container.dataset.value = String(v)
      apply()
    },
  }
}

const roomBoardSize = wireChipRow('room-board-size')
const roomPlayers = wireChipRow('room-players')
const roomTimer = wireChipRow('room-timer')
const botBoardSize = wireChipRow('bot-board-size')
const botDifficulty = wireChipRow('bot-difficulty')

// ---- App state ----

let playerName = loadName()
let pendingJoinCode = null
let board = null
let match = null // see the mode-specific shapes described inline below
let ws = null

const urlMatch = location.pathname.match(/^\/r\/([A-Za-z0-9]{6})$/)
if (urlMatch) pendingJoinCode = urlMatch[1].toUpperCase()
// Clean the URL so a reload/back-nav doesn't re-trigger the deep link
// after the room is already joined or long gone.
if (urlMatch) window.history.replaceState(null, '', '/')

function ensureWsClient() {
  if (ws) return ws
  ws = createClient({ onMessage: handleServerMessage, onStatusChange: handleStatusChange })
  ws.connect()
  return ws
}

// Actions that need a live socket (join_room, queue_random, etc.) are
// queued here and flushed the moment the connection opens -- connect()
// itself is fire-and-forget, so callers can't just call the send
// functions immediately after ensureWsClient().
let onConnectedQueue = []

function handleStatusChange(status) {
  if (status === 'connected') {
    const queued = onConnectedQueue
    onConnectedQueue = []
    for (const fn of queued) fn()
  }
  if (status === 'disconnected' && match?.mode === 'online') {
    showToast("Connection lost — trying to reconnect…")
  }
  if (status === 'disconnected' && !match && (!qs('screen-joining').hidden || !qs('screen-random-wait').hidden)) {
    // The handshake never completed (or dropped) while we were waiting on
    // create_room/join_room/queue_random -- there's no active match yet,
    // so ws-client's own reconnect logic won't kick in and we'd otherwise
    // be stuck on the spinner forever with zero feedback. This is the
    // likely culprit behind "joining room" hanging: dots-relay listens on
    // a non-standard grey-clouded port (see ws-client.js RELAY_URL comment)
    // that some networks (school/office/hotel wifi, some mobile carriers)
    // silently block outbound, so the WS handshake never lands.
    onConnectedQueue = []
    showToast("Couldn't reach the game server — check your connection and try again")
    showScreen('screen-mode')
    qs('mode-name').textContent = playerName
  }
}

function onceConnected(fn) {
  // The socket connects automatically as soon as a name is set (to
  // support silent reconnect-on-reload), well before the user clicks
  // anything -- so by the time a button queues an action here, the
  // 'connected' transition this queue is normally drained by may have
  // already happened once and won't happen again on the same socket.
  // Run immediately if we're already connected instead of waiting
  // forever for a status change that isn't coming.
  if (ws && ws.isConnected()) {
    fn()
    return
  }
  onConnectedQueue.push(fn)
}

// ---- Boot ----

function boot() {
  if (!playerName) {
    showScreen('screen-name')
    return
  }
  afterHaveName()
}

// Shared wait screen for create_room/join_room/rejoin -- picks the copy
// that actually matches what's happening, since "Joining room" printed
// during a Create (with no code to show yet) reads as broken.
function showWaitScreen(kind, code = '') {
  qs('joining-text-create').hidden = kind !== 'create'
  qs('joining-text-join').hidden = kind === 'create'
  qs('joining-code').textContent = code
  showScreen('screen-joining')
}

function afterHaveName() {
  if (pendingJoinCode) {
    const code = pendingJoinCode
    pendingJoinCode = null
    showWaitScreen('join', code)
    const client = ensureWsClient()
    // A stale active-match pointer from a previous game in this tab
    // would otherwise race an auto-rejoin against this fresh join —
    // a deep link always means "join this room", so drop any leftover
    // pointer first.
    client.forgetActiveMatch()
    onceConnected(() => client.joinRoom(code, playerName))
    return
  }
  const client = ensureWsClient()
  if (client.hasActiveMatch()) {
    showWaitScreen('join', client.activeMatchCode() ?? '')
    // ws-client attempts the rejoin itself as soon as the socket opens;
    // we just wait for resynced/rejoin_failed to land in handleServerMessage.
    return
  }
  showScreen('screen-mode')
  qs('mode-name').textContent = playerName
}

// ---- Name screen ----

qs('name-continue').addEventListener('click', () => {
  const name = sanitizeNameClient(qs('name-input').value)
  if (!name) {
    showToast('Enter a name first')
    return
  }
  playerName = name
  saveName(name)
  afterHaveName()
})
qs('name-input').addEventListener('keydown', (e) => {
  if (e.key === 'Enter') qs('name-continue').click()
})

// ---- Mode screen ----

qs('mode-random').addEventListener('click', () => {
  // "Yolo mode" -- no setup screen, no picking a player count. Queue
  // immediately and let the relay decide the group size adaptively from
  // whoever else is waiting right now (see dots-relay's evaluateRandomQueue).
  qs('random-wait-text').textContent = 'Finding you a match…'
  showScreen('screen-random-wait')
  const client = ensureWsClient()
  onceConnected(() => client.queueRandom(playerName))
})
qs('mode-friends').addEventListener('click', () => showScreen('screen-room-setup'))
qs('mode-bot').addEventListener('click', () => showScreen('screen-bot-setup'))
qs('mode-howto').addEventListener('click', () => showScreen('screen-howto'))
qs('howto-back').addEventListener('click', () => showScreen('screen-mode'))
qs('mode-rename').addEventListener('click', () => {
  qs('name-input').value = playerName || ''
  showScreen('screen-name')
})

// ---- Play Random ----

qs('random-cancel').addEventListener('click', () => {
  ws?.leave()
  showScreen('screen-mode')
})

// ---- Play With Friends ----

qs('room-back').addEventListener('click', () => showScreen('screen-mode'))
qs('room-create').addEventListener('click', () => {
  const config = {
    rows: Number(roomBoardSize.get()),
    columns: Number(roomBoardSize.get()),
    players: Number(roomPlayers.get()),
    turnTimerSec: Number(roomTimer.get()),
  }
  showWaitScreen('create')
  const client = ensureWsClient()
  onceConnected(() => client.createRoom(config, playerName))
})

qs('lobby-copy').addEventListener('click', async () => {
  const url = `${location.origin}/r/${match.code}`
  try {
    await navigator.clipboard.writeText(url)
    showToast('Invite link copied')
  } catch {
    window.prompt('Copy this link:', url)
  }
})
qs('lobby-start').addEventListener('click', () => ws.startGame())
qs('lobby-leave').addEventListener('click', () => {
  ws.leave()
  match = null
  showScreen('screen-mode')
})

// ---- Play vs Bot ----

qs('bot-back').addEventListener('click', () => showScreen('screen-mode'))

function startBotGame(rows, columns, difficulty) {
  const built = createGame({ rows, columns, players: 2 })
  match = {
    mode: 'bot',
    difficulty,
    humanSeat: 0,
    botSeat: 1,
    players: [
      { seat: 0, name: playerName, connected: true },
      { seat: 1, name: `Bot (${difficulty})`, connected: true },
    ],
    state: built.state,
  }
  enterGameScreen()
}

// Only "Custom" reveals independent rows/columns inputs -- every other
// chip is a plain NxN preset, unchanged.
function toggleCustomDims() {
  qs('bot-custom-dims').hidden = botBoardSize.get() !== 'custom'
}
document.getElementById('bot-board-size').addEventListener('click', toggleCustomDims)

function clampDim(value, min, max, fallback) {
  const n = Math.round(Number(value))
  if (!Number.isFinite(n)) return fallback
  return Math.min(max, Math.max(min, n))
}

qs('bot-start').addEventListener('click', () => {
  const boardValue = botBoardSize.get()
  const rows = boardValue === 'custom' ? clampDim(qs('bot-rows').value, MIN_ROWS, MAX_ROWS, 6) : Number(boardValue)
  const columns = boardValue === 'custom' ? clampDim(qs('bot-columns').value, MIN_COLUMNS, MAX_COLUMNS, 6) : Number(boardValue)
  startBotGame(rows, columns, botDifficulty.get())
})

// ---- Game screen (shared rendering for both online and bot modes) ----

function ensureBoard() {
  if (board) return board
  board = createBoard(qs('board-host'))
  board.onTap(onBoardTap)
  return board
}

function enterGameScreen() {
  ensureBoard()
  showScreen('screen-game')
  qs('reconnect-banner').hidden = true
  renderGame()
}

function mySeat() {
  return match.mode === 'bot' ? match.humanSeat : match.seat
}

// Color assignment is relative to the viewer, not absolute seat number --
// mirrors board.js's relativeClass() so a player always sees themselves
// as "you" (blue) regardless of which seat they're sitting in. Kept as a
// small duplicate here rather than exported from board.js, since it's
// three lines and this is the only other place that needs it.
function relSeatClass(seat, you, totalPlayers) {
  if (seat === you) return 'you'
  return `p${(seat - you + totalPlayers) % totalPlayers}`
}

function initial(name) {
  return (name || '?').trim().charAt(0).toUpperCase() || '?'
}

function renderPlayers() {
  const el = qs('players')
  el.innerHTML = ''
  const you = mySeat()
  const total = match.state.config.players
  for (const p of match.players) {
    const cls = relSeatClass(p.seat, you, total)
    const isTurn = match.state.currentPlayer === p.seat && !match.state.gameOver
    const card = document.createElement('div')
    card.className = `player ${cls}${isTurn ? ' active' : ''}${p.connected === false ? ' offline' : ''}`
    const turnText = p.connected === false ? 'reconnecting…' : isTurn ? (p.seat === you ? 'Your turn' : 'playing…') : ''
    card.innerHTML = `
      <div class="avatar">${initial(p.name)}</div>
      <div class="player-info">
        <div class="name">${p.name}${p.seat === you ? ' (you)' : ''}</div>
        <div class="turn-label">${turnText}</div>
      </div>
      <div class="score">${match.state.scores[p.seat] ?? 0}</div>`
    el.appendChild(card)
  }
}

function renderLegend() {
  const el = qs('legend')
  el.innerHTML = ''
  const you = mySeat()
  const total = match.state.config.players
  for (const p of match.players) {
    const cls = relSeatClass(p.seat, you, total)
    const span = document.createElement('span')
    span.innerHTML = `<span class="legend-line ${cls}"></span>${p.seat === you ? 'You' : p.name}`
    el.appendChild(span)
  }
}

// Badge shows a live ticking countdown when a turn timer is active,
// falling back to the static board-size otherwise. Split out from
// renderStatus() so the once-a-second ticker (below) can refresh just
// this without re-rendering the whole status block.
//
// Reads the timer from match.config (the *room's* config, set from
// room_created/room_joined/lobby_update/matched) rather than
// match.state.config -- the engine's own config only ever carries
// {rows, columns, players}, never turnTimerSec, so reading it from there
// silently always came back undefined and the badge never showed a
// timer at all, however it was actually configured.
// Called whenever a new turn begins server-side (game_started, or any
// move_applied/turn_timeout, since the relay's own armTurnTimer() resets
// on every move regardless of whether it was an extra turn) -- records
// when *this* turn's timer will expire, in wall-clock time, so
// updateCountdownBadge() can just compare against Date.now() rather than
// needing its own separate countdown state.
function armTurnDeadline() {
  const turnTimerSec = match?.config?.turnTimerSec
  match.turnDeadline = turnTimerSec ? Date.now() + turnTimerSec * 1000 : null
}

function updateCountdownBadge() {
  if (!match || !match.state) return
  const badge = qs('board-badge')
  const { rows, columns } = match.state.config
  const turnTimerSec = match.config?.turnTimerSec
  if (turnTimerSec && match.turnDeadline && !match.state.gameOver) {
    const remaining = Math.max(0, Math.ceil((match.turnDeadline - Date.now()) / 1000))
    badge.textContent = `⏱ ${remaining}s`
    badge.classList.toggle('badge-urgent', remaining <= 5)
  } else {
    badge.textContent = `${rows}×${columns}`
    badge.classList.remove('badge-urgent')
  }
}

// Ticks the countdown badge while a game screen with an active timer is
// showing. Cheap enough to just always run (early-returns instantly when
// there's nothing to update) rather than starting/stopping it per screen.
setInterval(updateCountdownBadge, 500)

function renderStatus() {
  const title = qs('status-title')
  const sub = qs('status-sub')
  updateCountdownBadge()

  if (match.state.gameOver) {
    title.textContent = 'Game over'
    sub.textContent = ''
    return
  }
  const isMyTurn = match.state.currentPlayer === mySeat()
  if (isMyTurn) {
    title.textContent = 'Your turn'
    sub.textContent = 'Tap an edge to claim it'
  } else {
    const current = match.players.find((p) => p.seat === match.state.currentPlayer)
    title.textContent = `${current?.name ?? '…'}'s turn`
    sub.textContent = 'Waiting…'
  }
}

// `justEdge`/`justBoxes` describe what changed in *this specific* move,
// so only those get the "just claimed" pop animation -- every render is
// a full rebuild, so without this every already-claimed box would
// replay its animation on every single move. match.lastOpponentEdge
// persists across renders (until the viewer's own next move) so the
// "what did they just do" glow stays visible while it's your turn.
function renderGame({ justEdge = null, justBoxes = [] } = {}) {
  const isMyTurn = !match.state.gameOver && match.state.currentPlayer === mySeat()
  board.render(match.state, {
    you: mySeat(),
    players: match.players,
    justEdge,
    justBoxes,
    lastOpponentEdge: match.lastOpponentEdge,
  })
  board.setInteractive(isMyTurn)
  renderPlayers()
  renderStatus()
  renderLegend()

  if (match.state.gameOver) {
    setTimeout(() => enterResultScreen(), 700)
    return
  }

  if (match.mode === 'bot' && match.state.currentPlayer === match.botSeat) {
    setTimeout(runBotTurn, 380 + Math.random() * 220)
  }
}

function runBotTurn() {
  if (!match || match.mode !== 'bot' || match.state.gameOver) return
  const edge = chooseMove(match.state, match.difficulty)
  if (!edge) return
  const result = applyMove(match.state, edge, match.botSeat)
  if (!result.ok) return // shouldn't happen -- bot only proposes legal moves
  match.state = result.state
  match.lastOpponentEdge = edge // the bot is never "you", always highlight its move
  renderGame({ justEdge: edge, justBoxes: result.boxesCompleted })
}

function onBoardTap(edge) {
  if (!match || match.state.gameOver) return
  if (match.mode === 'bot') {
    if (match.state.currentPlayer !== match.humanSeat) return
    const result = applyMove(match.state, edge, match.humanSeat)
    if (!result.ok) return
    match.state = result.state
    renderGame({ justEdge: edge, justBoxes: result.boxesCompleted })
    return
  }
  if (match.mode === 'online') {
    if (match.state.currentPlayer !== match.seat) return
    ws.move(edge)
  }
}

qs('game-leave').addEventListener('click', () => {
  if (match?.mode === 'online') ws.leave()
  match = null
  showScreen('screen-mode')
})

// ---- Result screen (a modal sheet over the game screen, not a
// separate full-screen navigation -- see index.html) ----

function enterResultScreen() {
  const result = computeResult(match.state)
  const you = mySeat()
  const headline = qs('result-headline')
  if (result.winner === null) {
    headline.textContent = "It's a tie!"
  } else if (result.winner === you) {
    headline.textContent = 'You win! 🎉'
  } else {
    const winner = match.players.find((p) => p.seat === result.winner)
    headline.textContent = `${winner?.name ?? 'Opponent'} wins`
  }

  const list = qs('result-scores')
  list.innerHTML = ''
  const total = match.state.config.players
  const ranked = [...match.players].sort((a, b) => (match.state.scores[b.seat] ?? 0) - (match.state.scores[a.seat] ?? 0))
  for (const p of ranked) {
    const li = document.createElement('li')
    li.className = 'result-row'
    const cls = relSeatClass(p.seat, you, total)
    li.innerHTML = `<span><span class="player-swatch ${cls}"></span>${p.name}${p.seat === you ? ' (you)' : ''}</span><b>${match.state.scores[p.seat] ?? 0}</b>`
    list.appendChild(li)
  }
  qs('result-modal').classList.add('show')
}

function closeResultModal() {
  qs('result-modal').classList.remove('show')
}

qs('result-menu').addEventListener('click', () => {
  closeResultModal()
  match = null
  showScreen('screen-mode')
})
qs('result-again').addEventListener('click', () => {
  closeResultModal()
  if (match?.mode === 'bot') {
    startBotGame(match.state.config.rows, match.state.config.columns, match.difficulty) // same size/difficulty as the game that just ended
    return
  }
  match = null
  showScreen('screen-mode')
})

// ---- Server message handling (online modes) ----

function applyRoster(msg) {
  match.players = msg.players
}

function handleServerMessage(msg) {
  switch (msg.type) {
    case 'queued':
      return

    case 'no_match_found': {
      // Nobody else was around after the full wait -- the relay already
      // dropped us from the queue. Rather than leave the player staring
      // at a spinner, fall back to the same local offline-bot mode as
      // "Play vs Bot" (medium difficulty, standard 6x6 -- matches yolo
      // mode's own board), no server involved from here.
      showToast("No one else around right now — you're playing a bot")
      startBotGame(6, 6, 'medium')
      return
    }

    case 'matched': {
      match = { mode: 'online', kind: 'random', code: msg.code, seat: msg.seat, config: msg.config, players: msg.players, state: null }
      return
    }

    case 'room_created': {
      match = { mode: 'online', kind: 'private', code: msg.code, seat: msg.seat, config: msg.config, isHost: true, players: [{ seat: 0, name: playerName, connected: true }], state: null }
      enterLobbyScreen()
      return
    }

    case 'room_joined': {
      match = { mode: 'online', kind: 'private', code: msg.code, seat: msg.seat, config: msg.config, isHost: msg.seat === 0, players: [], state: null }
      enterLobbyScreen()
      return
    }

    case 'lobby_update': {
      if (!match) return
      match.players = msg.players
      match.config = msg.config
      match.isHost = match.seat === msg.hostSeat
      renderLobby()
      return
    }

    case 'game_started': {
      if (!match) return
      match.state = msg.state
      match.players = msg.players
      match.seat = msg.seat
      armTurnDeadline()
      enterGameScreen()
      return
    }

    case 'move_applied':
    case 'turn_timeout': {
      if (!match || !match.state) return
      const by = msg.by ?? msg.seat
      const result = applyMove(match.state, msg.edge, by)
      if (result.ok) match.state = result.state
      if (by !== mySeat()) match.lastOpponentEdge = msg.edge
      armTurnDeadline() // the relay resets its own timer after every move, extra-turn or not -- mirror that
      renderGame({ justEdge: msg.edge, justBoxes: msg.boxesCompleted })
      return
    }

    case 'player_disconnected': {
      if (!match) return
      const p = match.players.find((pl) => pl.seat === msg.seat)
      if (p) p.connected = false
      // A lobby (room not started yet) has no scoreboard/reconnect-banner
      // on screen at all -- those live on #screen-game. Reflect the drop
      // in the player list instead. match.state is only set once the
      // game has actually started.
      if (match.state) {
        qs('reconnect-banner').hidden = false
        qs('reconnect-banner').textContent = `${p?.name ?? 'A player'} disconnected — waiting for them to reconnect…`
        renderScoreboard()
      } else {
        renderLobby()
      }
      return
    }

    case 'player_reconnected': {
      if (!match) return
      const p = match.players.find((pl) => pl.seat === msg.seat)
      if (p) p.connected = true
      if (match.state) {
        if (match.players.every((pl) => pl.connected !== false)) qs('reconnect-banner').hidden = true
        renderScoreboard()
      } else {
        renderLobby()
      }
      return
    }

    case 'player_left': {
      if (!match) return
      const p = match.players.find((pl) => pl.seat === msg.seat)
      if (p) p.connected = false
      if (msg.gameOver) {
        match.state = { ...match.state, gameOver: true, scores: msg.result.scores }
        showToast(`${p?.name ?? 'A player'} left — game over`)
        enterResultScreen()
      } else {
        showToast(`${p?.name ?? 'A player'} left`)
        renderScoreboard()
      }
      return
    }

    case 'resynced': {
      // The message itself doesn't repeat the room code -- recover it
      // from the same sessionStorage pointer ws-client used to attempt
      // this rejoin in the first place (relevant right after a page
      // reload, when `match` hasn't been rebuilt in memory yet).
      const code = match?.code ?? ws.activeMatchCode()
      if (!msg.state) {
        // Reconnected mid-lobby (game hasn't started yet) rather than
        // mid-game.
        match = { mode: 'online', kind: 'private', code, seat: msg.seat, config: msg.config, isHost: msg.seat === 0, players: msg.players, state: null }
        enterLobbyScreen()
        return
      }
      match = { mode: 'online', kind: 'private', code, seat: msg.seat, config: msg.config, players: msg.players, state: msg.state }
      // The server doesn't tell us exactly how much time was left on the
      // in-flight turn, so this restarts a fresh full countdown from the
      // reconnect moment -- an approximation, but the relay's own timer
      // is what's actually authoritative regardless of what's displayed.
      armTurnDeadline()
      enterGameScreen() // sets up the board/players screen as the backdrop either way
      if (msg.gameOver) enterResultScreen() // ...then overlay the result sheet on top of it
      return
    }

    case 'rejoin_failed': {
      match = null
      showToast("Couldn't reconnect to your game")
      showScreen('screen-mode')
      qs('mode-name').textContent = playerName
      return
    }

    case 'room_closed': {
      match = null
      showToast(msg.reason === 'host_left' ? 'The host left — room closed' : 'Room closed (idle too long)')
      showScreen('screen-mode')
      qs('mode-name').textContent = playerName
      return
    }

    case 'error': {
      showToast(describeError(msg.reason))
      if (['code_not_found', 'room_full', 'game_already_started', 'already_in_room'].includes(msg.reason)) {
        match = null
        showScreen('screen-mode')
        qs('mode-name').textContent = playerName
      }
      return
    }
  }
}

function describeError(reason) {
  const known = {
    code_not_found: 'Room not found',
    room_full: 'That room is full',
    game_already_started: 'That game already started',
    queue_full: 'Matchmaking is busy — try again in a moment',
    server_full: 'Server is at capacity — try again shortly',
    rate_limited: 'Slow down a little and try again',
    not_enough_players: 'Need at least 2 players to start',
    already_in_room: 'Already in a game — reloading',
  }
  return known[reason] || 'Something went wrong'
}

function enterLobbyScreen() {
  showScreen('screen-lobby')
  qs('lobby-code').textContent = match.code
  renderLobby()
}

function renderLobby() {
  qs('lobby-start').hidden = !match.isHost
  qs('lobby-waiting-text').hidden = Boolean(match.isHost)
  const list = qs('lobby-players')
  list.innerHTML = ''
  const total = match.config.players
  for (const p of match.players) {
    const li = document.createElement('li')
    const status = p.connected === false ? 'reconnecting…' : p.seat === 0 ? 'host' : ''
    const cls = relSeatClass(p.seat, match.seat, total)
    li.innerHTML = `<span><span class="player-swatch ${cls}"></span>${p.name}${p.seat === match.seat ? ' (you)' : ''}</span><span class="player-status">${status}</span>`
    list.appendChild(li)
  }
}

// ---- Service worker (installable PWA + offline "Play vs Bot") ----
// Absolute path and explicit scope: this app is reachable at deep-link
// URLs like /r/ABC123, and a relative registration ('sw.js') or the
// default scope would resolve relative to *that* path instead of the
// site root, same class of bug as the asset paths above.

if ('serviceWorker' in navigator) {
  window.addEventListener('load', () => {
    navigator.serviceWorker.register('/sw.js', { scope: '/' }).catch(() => {
      // Offline/install support just won't be available -- online play
      // and everything else still works fine without it.
    })
  })
}

// ---- Kick off ----

boot()
