// Thin transport + protocol layer over the dots-relay WebSocket. Owns the
// socket lifecycle and the rejoin-token bookkeeping; app.js owns what to
// actually DO with each message.
//
// Public hostname is hardcoded, same convention as tictactoe-app's
// RELAY_URL — not injected via a build step, since there is no build
// step. Port :8444 because dots-relay is grey-clouded (DNS-only, not
// Cloudflare-proxied) — Cloudflare's Bot Fight Mode was challenge-
// blocking the WS handshake on the standard proxied port, same issue
// ttt-relay hit first. See dots-relay/README.md for the full story.
const RELAY_URL = 'wss://dots-relay.celikovic.xyz:8444'

const STORAGE_ACTIVE_MATCH = 'dots_active_match' // { code } -- which room to try rejoining on boot
const seatKey = (code) => `dots_seat_${code}` // { token, seat }

function saveSeat(code, seat, token) {
  try {
    sessionStorage.setItem(seatKey(code), JSON.stringify({ seat, token }))
    sessionStorage.setItem(STORAGE_ACTIVE_MATCH, JSON.stringify({ code }))
  } catch {
    // sessionStorage can throw in a locked-down/private context -- the
    // game still works, it just won't silently rejoin after a reload.
  }
}

function loadSeat(code) {
  try {
    const raw = sessionStorage.getItem(seatKey(code))
    return raw ? JSON.parse(raw) : null
  } catch {
    return null
  }
}

function loadActiveMatch() {
  try {
    const raw = sessionStorage.getItem(STORAGE_ACTIVE_MATCH)
    return raw ? JSON.parse(raw) : null
  } catch {
    return null
  }
}

function clearActiveMatch(code) {
  try {
    if (code) sessionStorage.removeItem(seatKey(code))
    sessionStorage.removeItem(STORAGE_ACTIVE_MATCH)
  } catch {
    // ignore
  }
}

export function createClient({ onMessage, onStatusChange }) {
  let ws = null
  let reconnectAttempt = 0
  let reconnectTimer = null
  let explicitlyClosed = false

  function setStatus(status) {
    onStatusChange?.(status)
  }

  function send(obj) {
    if (ws && ws.readyState === WebSocket.OPEN) ws.send(JSON.stringify(obj))
  }

  function scheduleReconnect() {
    if (explicitlyClosed || reconnectTimer) return
    const delay = Math.min(1000 * 2 ** reconnectAttempt, 10000)
    reconnectAttempt += 1
    reconnectTimer = setTimeout(() => {
      reconnectTimer = null
      connect()
    }, delay)
  }

  function connect() {
    explicitlyClosed = false
    setStatus('connecting')
    ws = new WebSocket(RELAY_URL)

    ws.addEventListener('open', () => {
      reconnectAttempt = 0
      setStatus('connected')
      const active = loadActiveMatch()
      if (active) {
        const seat = loadSeat(active.code)
        if (seat) send({ type: 'rejoin', code: active.code, token: seat.token })
      }
    })

    ws.addEventListener('message', (event) => {
      let msg
      try {
        msg = JSON.parse(event.data)
      } catch {
        return
      }
      handleProtocolBookkeeping(msg)
      onMessage?.(msg)
    })

    ws.addEventListener('close', () => {
      setStatus('disconnected')
      // Only keep trying to get back into a live match automatically —
      // if the player was just sitting at the menu, let them retry via
      // the UI instead of silently hammering the relay in the background.
      if (loadActiveMatch()) scheduleReconnect()
    })

    ws.addEventListener('error', () => {
      // 'close' fires right after -- handled there.
    })
  }

  // Persist/clear the rejoin bookkeeping based on what the server tells
  // us, so a future reload or socket drop knows what to try resuming.
  function handleProtocolBookkeeping(msg) {
    if (msg.type === 'room_created' || msg.type === 'room_joined' || msg.type === 'matched') {
      saveSeat(msg.code, msg.seat, msg.seatToken)
    } else if (msg.type === 'rejoin_failed') {
      clearActiveMatch()
    } else if (msg.type === 'room_closed') {
      clearActiveMatch()
    } else if (msg.type === 'player_left' && msg.gameOver) {
      // Game force-ended by abandonment -- nothing left to rejoin.
      clearActiveMatch()
    } else if (msg.type === 'move_applied' && msg.gameOver) {
      clearActiveMatch()
    } else if (msg.type === 'turn_timeout' && msg.gameOver) {
      clearActiveMatch()
    }
  }

  function close() {
    explicitlyClosed = true
    if (reconnectTimer) {
      clearTimeout(reconnectTimer)
      reconnectTimer = null
    }
    ws?.close()
  }

  function leaveMatch() {
    send({ type: 'leave' })
    clearActiveMatch()
  }

  return {
    connect,
    close,
    hasActiveMatch: () => Boolean(loadActiveMatch()),
    isConnected: () => Boolean(ws && ws.readyState === WebSocket.OPEN),
    activeMatchCode: () => loadActiveMatch()?.code ?? null,
    forgetActiveMatch: () => clearActiveMatch(),
    queueRandom: (name) => send({ type: 'queue_random', name }),
    createRoom: (config, name) => send({ type: 'create_room', ...config, name }),
    joinRoom: (code, name) => send({ type: 'join_room', code, name }),
    startGame: () => send({ type: 'start_game' }),
    move: (edge) => send({ type: 'move', edge }),
    leave: leaveMatch,
  }
}
