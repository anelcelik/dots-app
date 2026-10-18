// Dots & Boxes — config-driven, pure game engine.
//
// Mirrored between dots-relay and dots-app — kept in sync by hand, same
// convention as tictactoe-relay/gameLogic.js <-> tictactoe-app/app.js's
// ported board logic. Any change here must be copy-pasted into the other
// repo's copy of this exact file.
//
// Dependency-free and environment-agnostic on purpose: no `node:` imports,
// no DOM globals. That's what lets the identical file run unmodified in
// the relay (Node/ws, authoritative) and in the browser client (rendering
// + the offline bot).
//
// ---- Board model ----
//
// Boxes form a `rows x columns` grid, addressed (r, c), 0 <= r < rows,
// 0 <= c < columns.
//
// Edges come in two families, each addressed as a structured object
// rather than a flat index -- easier to bounds-check and to eyeball in
// logs/tests:
//
//   H(r, c) -- horizontal edge, connects dot (r,c) <-> (r,c+1).
//              0 <= r <= rows, 0 <= c < columns.
//              Top edge of box (r,c) when r < rows.
//              Bottom edge of box (r-1,c) when r > 0.
//
//   V(r, c) -- vertical edge, connects dot (r,c) <-> (r+1,c).
//              0 <= r < rows, 0 <= c <= columns.
//              Left edge of box (r,c) when c < columns.
//              Right edge of box (r,c-1) when c > 0.
//
// Every box (r,c) therefore has exactly 4 edges:
//   top    = H(r,   c)
//   bottom = H(r+1, c)
//   left   = V(r,   c)
//   right  = V(r,   c+1)

export const MIN_ROWS = 2
export const MIN_COLUMNS = 2
export const MAX_ROWS = 15
export const MAX_COLUMNS = 15
export const MIN_PLAYERS = 2
export const MAX_PLAYERS = 4

// ---- Construction ----

function isPlainInt(n) {
  return Number.isInteger(n)
}

export function createGame({ rows, columns, players }) {
  if (!isPlainInt(rows) || rows < MIN_ROWS || rows > MAX_ROWS) {
    return { ok: false, reason: 'bad_rows' }
  }
  if (!isPlainInt(columns) || columns < MIN_COLUMNS || columns > MAX_COLUMNS) {
    return { ok: false, reason: 'bad_columns' }
  }
  if (!isPlainInt(players) || players < MIN_PLAYERS || players > MAX_PLAYERS) {
    return { ok: false, reason: 'bad_players' }
  }

  const config = { rows, columns, players }

  // hEdges[r][c] for 0<=r<=rows, 0<=c<columns -- owner index or -1.
  const hEdges = []
  for (let r = 0; r <= rows; r++) hEdges.push(new Array(columns).fill(-1))

  // vEdges[r][c] for 0<=r<rows, 0<=c<=columns -- owner index or -1.
  const vEdges = []
  for (let r = 0; r < rows; r++) vEdges.push(new Array(columns + 1).fill(-1))

  const boxes = new Array(rows * columns).fill(-1)
  const scores = new Array(players).fill(0)

  const state = {
    config,
    hEdges,
    vEdges,
    boxes,
    scores,
    currentPlayer: 0,
    edgesClaimed: 0,
    gameOver: false,
  }

  return { ok: true, state }
}

// ---- Geometry / indexing helpers ----

export function totalEdges({ rows, columns }) {
  return 2 * rows * columns + rows + columns
}

function boxIndex({ columns }, r, c) {
  return r * columns + c
}

// The 1-2 boxes adjacent to a given edge (an edge on the board's outer
// border only touches one box).
function boxesTouchingEdge(config, edge) {
  const { rows, columns } = config
  const boxes = []
  if (edge.orient === 'H') {
    // H(r,c) is the bottom of box (r-1,c) and the top of box (r,c).
    if (edge.r > 0) boxes.push([edge.r - 1, edge.c])
    if (edge.r < rows) boxes.push([edge.r, edge.c])
  } else {
    // V(r,c) is the right of box (r,c-1) and the left of box (r,c).
    if (edge.c > 0) boxes.push([edge.r, edge.c - 1])
    if (edge.c < columns) boxes.push([edge.r, edge.c])
  }
  return boxes
}

// The 4 edges bounding a given box.
function edgesOfBox(r, c) {
  return [
    { orient: 'H', r, c },       // top
    { orient: 'H', r: r + 1, c }, // bottom
    { orient: 'V', r, c },       // left
    { orient: 'V', r, c: c + 1 }, // right
  ]
}

export function isValidEdge(config, edge) {
  if (!edge || typeof edge !== 'object') return false
  const { orient, r, c } = edge
  if (orient !== 'H' && orient !== 'V') return false
  if (!isPlainInt(r) || !isPlainInt(c)) return false
  const { rows, columns } = config
  if (orient === 'H') {
    return r >= 0 && r <= rows && c >= 0 && c < columns
  }
  return r >= 0 && r < rows && c >= 0 && c <= columns
}

export function isEdgeClaimed(state, edge) {
  if (edge.orient === 'H') return state.hEdges[edge.r][edge.c] !== -1
  return state.vEdges[edge.r][edge.c] !== -1
}

export function legalMoves(state) {
  const { rows, columns } = state.config
  const moves = []
  for (let r = 0; r <= rows; r++) {
    for (let c = 0; c < columns; c++) {
      if (state.hEdges[r][c] === -1) moves.push({ orient: 'H', r, c })
    }
  }
  for (let r = 0; r < rows; r++) {
    for (let c = 0; c <= columns; c++) {
      if (state.vEdges[r][c] === -1) moves.push({ orient: 'V', r, c })
    }
  }
  return moves
}

// ---- Deep clone (state is small at this scale -- max 15x15 board is
// 480 edges / 225 boxes -- so a straightforward manual clone is plenty
// cheap and keeps the bot's lookahead honest without touching real state.)

export function cloneState(state) {
  return {
    config: { ...state.config },
    hEdges: state.hEdges.map((row) => row.slice()),
    vEdges: state.vEdges.map((row) => row.slice()),
    boxes: state.boxes.slice(),
    scores: state.scores.slice(),
    currentPlayer: state.currentPlayer,
    edgesClaimed: state.edgesClaimed,
    gameOver: state.gameOver,
  }
}

// ---- Moves ----

export function applyMove(state, edge, playerIndex) {
  if (state.gameOver) return { ok: false, reason: 'game_over' }
  if (playerIndex !== state.currentPlayer) return { ok: false, reason: 'not_your_turn' }
  if (!isValidEdge(state.config, edge)) return { ok: false, reason: 'invalid_edge' }
  if (isEdgeClaimed(state, edge)) return { ok: false, reason: 'edge_taken' }

  const next = cloneState(state)
  if (edge.orient === 'H') next.hEdges[edge.r][edge.c] = playerIndex
  else next.vEdges[edge.r][edge.c] = playerIndex
  next.edgesClaimed += 1

  const boxesCompleted = []
  for (const [r, c] of boxesTouchingEdge(next.config, edge)) {
    const idx = boxIndex(next.config, r, c)
    if (next.boxes[idx] !== -1) continue // already owned
    const allClaimed = edgesOfBox(r, c).every((e) => isEdgeClaimed(next, e))
    if (allClaimed) {
      next.boxes[idx] = playerIndex
      next.scores[playerIndex] += 1
      boxesCompleted.push(idx)
    }
  }

  const extraTurn = boxesCompleted.length > 0
  if (!extraTurn) {
    next.currentPlayer = (next.currentPlayer + 1) % next.config.players
  }

  const gameOver = next.edgesClaimed >= totalEdges(next.config)
  next.gameOver = gameOver

  const result = gameOver ? computeResult(next) : undefined

  return { ok: true, state: next, boxesCompleted, extraTurn, gameOver, result }
}

// ---- Result ----

export function computeResult(state) {
  const { scores } = state
  let best = -1
  for (const s of scores) if (s > best) best = s
  const tied = []
  for (let i = 0; i < scores.length; i++) if (scores[i] === best) tied.push(i)
  return {
    winner: tied.length === 1 ? tied[0] : null,
    tied,
    scores: scores.slice(),
  }
}
