// Hand-built fixture tests for bot.js's chain detection and double-cross
// logic — the one genuinely nontrivial algorithm in this project. Run
// with: node --test (dev-only; not part of the served site, see
// package.json and nginx.conf).
import test from 'node:test'
import assert from 'node:assert/strict'
import { createGame, applyMove } from './dots-engine.js'
import { chooseMove } from './bot.js'

// Plays a sequence of non-completing setup edges (in whatever order),
// letting the engine's own turn tracking decide who plays each one —
// none of these edges should complete a box, so who plays which is
// irrelevant to the resulting board shape.
function setup(state, edges, { allowCompletions = false } = {}) {
  let s = state
  for (const edge of edges) {
    const r = applyMove(s, edge, s.currentPlayer)
    assert.equal(r.ok, true, `setup move ${JSON.stringify(edge)} should be legal`)
    if (!allowCompletions) {
      assert.equal(r.boxesCompleted.length, 0, `setup move ${JSON.stringify(edge)} should not complete a box`)
    }
    s = r.state
  }
  return s
}

// 2x2 board, boxes (0,0)/(0,1) form a "domino": box(0,0) already has 3
// edges claimed (missing only the shared edge V(0,1)); box(0,1) has 2
// (missing the shared edge V(0,1) and its own outer edge V(0,2)).
// Boxes (1,0)/(1,1) are left with just their shared-with-row-0 top edge
// claimed — plenty of game left after the domino, so it is NOT the last
// chain on the board.
function dominoNotLastChain() {
  const { state } = createGame({ rows: 2, columns: 2, players: 2 })
  return setup(state, [
    { orient: 'H', r: 0, c: 0 }, // box(0,0) top
    { orient: 'H', r: 1, c: 0 }, // box(0,0) bottom / box(1,0) top
    { orient: 'V', r: 0, c: 0 }, // box(0,0) left
    { orient: 'H', r: 0, c: 1 }, // box(0,1) top
    { orient: 'H', r: 1, c: 1 }, // box(0,1) bottom / box(1,1) top
  ])
}

// Same top-row domino, but boxes (1,0)/(1,1) are also fully claimed out
// except for their own completion — i.e. by the time the domino is
// resolved, the entire board is done. This IS the last chain.
function dominoIsLastChain() {
  let state = dominoNotLastChain()
  // These intentionally complete boxes (1,0) and (1,1) as part of setup
  // — that's the point: by the time the top-row domino gets resolved,
  // those are the only other boxes on the board, and they're already
  // spoken for, so the domino really is the last chain left.
  state = setup(
    state,
    [
      { orient: 'H', r: 2, c: 0 }, // box(1,0) bottom
      { orient: 'V', r: 1, c: 0 }, // box(1,0) left
      { orient: 'V', r: 1, c: 1 }, // box(1,0) right / box(1,1) left -- completes box(1,0)
      { orient: 'H', r: 2, c: 1 }, // box(1,1) bottom
      { orient: 'V', r: 1, c: 2 }, // box(1,1) right -- completes box(1,1)
    ],
    { allowCompletions: true },
  )
  return state
}

test('hard bot declines (double-crosses) a 2-box domino when the board has more chain left', () => {
  const state = dominoNotLastChain()
  const move = chooseMove(state, 'hard')
  // The declining move is the domino's *outer* edge, not the immediately
  // free one — playing it completes nothing.
  assert.deepEqual(move, { orient: 'V', r: 0, c: 2 })

  const result = applyMove(state, move, state.currentPlayer)
  assert.equal(result.ok, true)
  assert.equal(result.boxesCompleted.length, 0, 'the decline move completes no box')
  assert.equal(result.extraTurn, false, 'turn passes to the opponent')

  // Now both domino boxes hang off the single shared edge — whoever
  // moves next captures both at once.
  const opponent = result.state.currentPlayer
  const finish = applyMove(result.state, { orient: 'V', r: 0, c: 1 }, opponent)
  assert.equal(finish.ok, true)
  assert.equal(finish.boxesCompleted.length, 2, 'the shared edge completes both boxes for whoever takes it')
})

test('hard bot takes the domino outright when it is the last chain on the board', () => {
  const state = dominoIsLastChain()
  const move = chooseMove(state, 'hard')
  // No decline this time — take the free box directly.
  assert.deepEqual(move, { orient: 'V', r: 0, c: 1 })

  const result = applyMove(state, move, state.currentPlayer)
  assert.equal(result.ok, true)
  assert.equal(result.boxesCompleted.length, 1)
  assert.equal(result.extraTurn, true, 'capturing keeps the turn, since declining would gain nothing here')
})

test('easy and medium bots never decline a free box, even when hard would', () => {
  const state = dominoNotLastChain()
  const easyMove = chooseMove(state, 'easy')
  const mediumMove = chooseMove(state, 'medium')
  assert.deepEqual(easyMove, { orient: 'V', r: 0, c: 1 })
  assert.deepEqual(mediumMove, { orient: 'V', r: 0, c: 1 })
})

test('medium bot prefers a safe move over an unsafe one when no free box is available', () => {
  // 2x2 board, nothing claimed yet — every edge is "safe" here since no
  // box is anywhere near 3 claimed edges. Claim a few edges such that
  // exactly one candidate edge would be unsafe (bring a box to 3), and
  // confirm medium never picks it while safe alternatives exist.
  const { state } = createGame({ rows: 2, columns: 2, players: 2 })
  const s = setup(state, [
    { orient: 'H', r: 0, c: 0 }, // box(0,0): 1 claimed
    { orient: 'H', r: 1, c: 0 }, // box(0,0): 2 claimed -- V(0,0) or V(0,1) would now be unsafe
  ])
  for (let i = 0; i < 25; i++) {
    const move = chooseMove(s, 'medium')
    const isTheUnsafeOne = (move.orient === 'V' && move.r === 0 && (move.c === 0 || move.c === 1))
    assert.equal(isTheUnsafeOne, false, `medium should avoid handing box(0,0) its 3rd edge, got ${JSON.stringify(move)}`)
  }
})

test('chooseMove returns null on a finished board', () => {
  // Exercise the empty-legalMoves guard by playing out the last two
  // edges of the domino built in dominoIsLastChain() (which already has
  // every other edge on the board claimed).
  let state = dominoIsLastChain()
  const first = applyMove(state, { orient: 'V', r: 0, c: 1 }, state.currentPlayer)
  assert.equal(first.ok, true)
  assert.equal(first.gameOver, false, 'one edge of the domino still remains')
  const second = applyMove(first.state, { orient: 'V', r: 0, c: 2 }, first.state.currentPlayer)
  assert.equal(second.ok, true)
  assert.equal(second.gameOver, true)
  assert.equal(chooseMove(second.state, 'hard'), null)
})
