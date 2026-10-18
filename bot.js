// Offline heuristic bot for Dots & Boxes. Uses only dots-engine.js — no
// DOM, no networking — so it can run fully client-side with the PWA
// cached, no connection required.
//
// A full minimax is infeasible past tiny boards (branching factor is the
// full edge count, which reaches into the hundreds), so this is a tiered
// heuristic instead:
//   easy   — near-random, only guarantees taking free boxes when available.
//   medium — always prefers a safe move (one that doesn't hand the
//            opponent a free box) when one exists. No chain awareness.
//   hard   — adds the classic double-cross strategy: decline the last two
//            boxes of a chain (when it isn't the board's last chain) to
//            keep control and force the opponent to open the next one.

import { applyMove, legalMoves, isEdgeClaimed } from './dots-engine.js'

// A couple of small geometry helpers duplicated from dots-engine.js's
// internal (unexported) logic, per the H(r,c)/V(r,c) addressing scheme
// documented at the top of that file. Kept private to this module rather
// than exported from the engine, to keep the engine's public API minimal
// — bot.js is the only consumer that needs box <-> edge adjacency beyond
// what isValidEdge/isEdgeClaimed/legalMoves already expose.
function edgesOfBox(r, c) {
  return [
    { orient: 'H', r, c }, // top
    { orient: 'H', r: r + 1, c }, // bottom
    { orient: 'V', r, c }, // left
    { orient: 'V', r, c: c + 1 }, // right
  ]
}

function boxesTouchingEdge({ rows, columns }, edge) {
  const boxes = []
  if (edge.orient === 'H') {
    if (edge.r > 0) boxes.push([edge.r - 1, edge.c])
    if (edge.r < rows) boxes.push([edge.r, edge.c])
  } else {
    if (edge.c > 0) boxes.push([edge.r, edge.c - 1])
    if (edge.c < columns) boxes.push([edge.r, edge.c])
  }
  return boxes
}

function claimedCount(state, r, c) {
  return edgesOfBox(r, c).filter((e) => isEdgeClaimed(state, e)).length
}

// The edge that would complete a box right now, if any — the box with
// exactly 3 of its 4 edges already claimed, missing exactly one.
function findFreeBoxEdge(state) {
  const { rows, columns } = state.config
  for (let r = 0; r < rows; r++) {
    for (let c = 0; c < columns; c++) {
      if (state.boxes[r * columns + c] !== -1) continue
      if (claimedCount(state, r, c) === 3) {
        const missing = edgesOfBox(r, c).find((e) => !isEdgeClaimed(state, e))
        if (missing) return missing
      }
    }
  }
  return null
}

// Claiming this edge would NOT bring any adjacent box to 3 claimed edges
// (i.e. doesn't hand the opponent a free capture next turn). Only
// meaningful for edges that don't complete a box themselves — callers
// only apply this to the "no free box available" pool.
function isSafeEdge(state, edge) {
  for (const [r, c] of boxesTouchingEdge(state.config, edge)) {
    if (state.boxes[r * state.config.columns + c] !== -1) continue
    if (claimedCount(state, r, c) === 2) return false
  }
  return true
}

// Greedily walk the chain of forced captures starting at `startEdge`:
// keep taking whatever free box appears next, as far as it goes. Used
// both to measure a chain's length (for the double-cross decision) and,
// for the "forced to open a chain" case, to estimate how much the
// opponent would gain from a given opening move.
function simulateChain(state, startEdge, playerIndex) {
  let s = state
  const edgesPlayed = []
  let edge = startEdge
  while (edge) {
    const result = applyMove(s, edge, playerIndex)
    if (!result.ok) break
    edgesPlayed.push(edge)
    s = result.state
    if (result.boxesCompleted.length === 0 || result.gameOver) break
    edge = findFreeBoxEdge(s)
  }
  return { edgesPlayed, finalState: s }
}

function randomOf(list) {
  return list[Math.floor(Math.random() * list.length)]
}

// Returns the edge to play for the current player at `state`, given a
// difficulty. Callers apply exactly one move per call (via
// dots-engine.applyMove) — when that move earns an extra turn, call
// chooseMove again against the resulting state, same as a human player
// chaining captures locally.
export function chooseMove(state, difficulty) {
  const legal = legalMoves(state)
  if (legal.length === 0) return null

  const freeEdge = findFreeBoxEdge(state)

  if (difficulty === 'easy') {
    if (freeEdge) return freeEdge
    return randomOf(legal)
  }

  if (difficulty === 'medium') {
    if (freeEdge) return freeEdge
    const safe = legal.filter((e) => isSafeEdge(state, e))
    return randomOf(safe.length > 0 ? safe : legal)
  }

  // hard
  if (freeEdge) {
    const { edgesPlayed, finalState } = simulateChain(state, freeEdge, state.currentPlayer)
    // Exactly two captures left in this chain, and taking it wouldn't
    // end the game — decline instead of finishing it. Playing the
    // *second* simulated edge first completes nothing (it only brings
    // the far box to 3-claimed) and leaves both boxes hanging off their
    // one shared edge, which whoever moves next can take in a single
    // move — see bot.test.js for the worked-out fixture.
    if (edgesPlayed.length === 2 && !finalState.gameOver) return edgesPlayed[1]
    return edgesPlayed[0] // otherwise take the first capture, re-evaluate next call
  }

  const safe = legal.filter((e) => isSafeEdge(state, e))
  if (safe.length > 0) return randomOf(safe)

  // Every legal move opens some chain for the opponent — minimize the
  // damage by picking whichever hands them the shortest one.
  let best = null
  let bestLen = Infinity
  const opponent = (state.currentPlayer + 1) % state.config.players
  for (const edge of legal) {
    const probe = applyMove(state, edge, state.currentPlayer)
    if (!probe.ok) continue
    const nextFree = findFreeBoxEdge(probe.state)
    const len = nextFree ? simulateChain(probe.state, nextFree, opponent).edgesPlayed.length : 0
    if (len < bestLen) {
      bestLen = len
      best = edge
    }
  }
  return best || randomOf(legal)
}
