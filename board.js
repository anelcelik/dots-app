// SVG board renderer: turns a dots-engine.js state into an interactive,
// touch-friendly board. Pure DOM/SVG — no game rules live here, it only
// draws what it's given and reports which edge was tapped.
//
// SVG over Canvas: scales losslessly, hit-testing is "does this DOM
// element contain the point" instead of manual math, and it's trivially
// accessible/inspectable. See the project plan for the fuller rationale.
//
// Tap resolution is nearest-edge-by-distance (see resolveEdge below),
// not per-element hit-box overlap. An earlier version gave every edge
// its own wide invisible <line> hit-box; near any dot, up to four
// perpendicular edges' hit-boxes overlapped each other, so an
// imprecise tap near an intersection registered whichever element
// happened to be on top in the DOM — not whichever line was actually
// closest. That's what "feels random" near intersections. Nearest-edge
// geometry has no such ambiguity and, unlike the old approach, actually
// gets *more* forgiving as the reach radius grows instead of more prone
// to picking the wrong neighbor.

import { legalMoves } from './dots-engine.js'

const SVG_NS = 'http://www.w3.org/2000/svg'
const CELL = 100 // viewBox units per cell -- fixed regardless of board size or pixel size
const DOT_R = 6
const TARGET_PX = 52 // desired real on-screen tap reach
// Only a last-resort safety floor now, not a "shrink this far, then
// scroll" threshold -- letting a wide board (8x8-10x10) require
// horizontal scrolling turned out to be a worse experience than a
// smaller cell size: people didn't realize the board was scrollable at
// all, so the right edge just read as "missing". Nearest-edge tap
// resolution (see resolveEdge below) doesn't depend on a minimum pixel
// hit-box the way the old per-element hit-lines did, so it stays usable
// even as cells shrink -- this floor only exists to stop things
// rendering absurdly small on a pathological viewport/board combo.
const MIN_CELL_PX = 24
// Line stroke width is NOT a fixed number of viewBox units -- a fixed
// value renders thinner and thinner in real screen pixels as the board
// gets bigger (more columns packed into the same width means a smaller
// cellPx, so the same "8 units out of a 100-unit cell" shrinks with it).
// On a 9x9/10x10 board that made the lines hard to see and even harder
// to tap precisely. TARGET_LINE_PX is what actually gets held constant
// on screen instead, recomputed into viewBox units in resize() below --
// same technique already used for the tap-reach radius.
const TARGET_LINE_PX = 7

// Colors are assigned relative to the *viewer*, not by absolute seat
// number, so a player always sees their own moves as "you" (blue)
// regardless of which seat they happen to be sitting in. Class names
// double as the CSS hooks in styles.css (.board-edge.you/.p1/.p2/.p3,
// .player.you/.p1/.p2/.p3) -- "p1" is also aliased to "bot" there,
// since the vs-bot case (the design's original target) always maps the
// single opponent to seat offset 1.
function relativeClass(seat, you, players) {
  if (seat === you) return 'you'
  const offset = (seat - you + players) % players
  return `p${offset}`
}

export function createBoard(container) {
  const wrapper = document.createElement('div')
  wrapper.className = 'board-scroll'
  const shell = document.createElement('div')
  shell.className = 'board-shell'
  const svg = document.createElementNS(SVG_NS, 'svg')
  svg.setAttribute('class', 'dots-board')
  shell.appendChild(svg)
  wrapper.appendChild(shell)
  container.appendChild(wrapper)

  let onEdgeTap = null
  let currentConfig = null
  let currentState = null
  let interactive = true
  let reachUnits = 60 // max tap-to-edge distance that still registers; recomputed in resize()
  let padUnits = 10 // viewBox margin around the grid so outer edges/dots aren't clipped; recomputed in resize()
  let lineUnits = 8 // current line stroke width, in viewBox units -- also used to inset box rects from the grid lines; recomputed in resize()
  let edgeElements = new Map() // edgeKey -> <line class="board-edge"> for hover-preview lookups
  let previewEl = null

  function edgeKey(edge) {
    return `${edge.orient}:${edge.r}:${edge.c}`
  }

  // Recompute the board's real on-screen size from the viewport, and
  // everything derived from it: the tap-reach radius, the line-width
  // custom property, and the viewBox padding. Called on creation and on
  // resize/orientation-change -- geometry is otherwise static between
  // moves, so this only needs to run when the board's pixel size
  // actually changes, not on every render() call.
  function resize() {
    if (!currentConfig) return
    const { rows, columns } = currentConfig
    const availableWidth = (wrapper.parentElement ? wrapper.parentElement.clientWidth : window.innerWidth) * 0.98
    // Also bound by actual remaining *vertical* space -- sizing off
    // width alone is why the board stayed small even once the card
    // around it was allowed to grow (tablets, landscape, bigger phones):
    // nothing was telling it to actually claim the extra room. Measured
    // directly (how much viewport is left below wherever this element
    // currently sits) rather than guessed, since how much the header/
    // player-cards/status row above take varies with player count and
    // screen width.
    const availableHeight = Math.max(160, window.innerHeight - wrapper.getBoundingClientRect().top - 16)
    const idealCellPx = Math.floor(Math.min(availableWidth / columns, availableHeight / rows))
    const cellPx = Math.max(idealCellPx, MIN_CELL_PX)
    svg.style.width = `${cellPx * columns}px`
    svg.style.height = `${cellPx * rows}px`
    // Capped at 0.6 of a cell -- generous (bigger than the old hit-box
    // approach could safely go, since nearest-edge resolution doesn't
    // get *more* ambiguous as this grows) but still short of reaching
    // all the way to a neighboring parallel edge on a dense board.
    reachUnits = Math.min(CELL * 0.6, (TARGET_PX * CELL) / cellPx)

    lineUnits = (TARGET_LINE_PX * CELL) / cellPx
    svg.style.setProperty('--line-width', String(lineUnits))

    // Edges/dots sit exactly on the grid's outer boundary (0 and
    // columns*CELL/rows*CELL) -- since SVG strokes are centered on their
    // path, without this the outermost lines and corner dots would have
    // roughly half their width clipped off by the viewBox (and again by
    // .board-shell's overflow:hidden), making the border noticeably
    // fainter than every interior line. Sized to comfortably fit half of
    // the thickest line variant (~1.4x base, see styles.css) or the dot
    // radius, whichever needs more room.
    padUnits = Math.max(lineUnits * 0.8, DOT_R * 1.2)
  }

  const resizeObserver = new ResizeObserver(() => resize())
  if (wrapper.parentElement) resizeObserver.observe(wrapper.parentElement)
  window.addEventListener('orientationchange', resize)

  function svgPoint(clientX, clientY) {
    const ctm = svg.getScreenCTM()
    if (!ctm) return null
    const pt = svg.createSVGPoint()
    pt.x = clientX
    pt.y = clientY
    const local = pt.matrixTransform(ctm.inverse())
    return { x: local.x, y: local.y }
  }

  // Perpendicular distance from (x,y) to the edge's segment, clamped to
  // the segment's actual extent (so a tap past an edge's end isn't
  // considered "on" that edge just because it's on the same infinite
  // line).
  function distanceToEdge(edge, x, y) {
    if (edge.orient === 'H') {
      const ex1 = edge.c * CELL
      const ex2 = (edge.c + 1) * CELL
      const ey = edge.r * CELL
      const cx = Math.max(ex1, Math.min(ex2, x))
      return Math.hypot(x - cx, y - ey)
    }
    const ey1 = edge.r * CELL
    const ey2 = (edge.r + 1) * CELL
    const ex = edge.c * CELL
    const cy = Math.max(ey1, Math.min(ey2, y))
    return Math.hypot(x - ex, y - cy)
  }

  // The single source of truth for "which edge does this point mean" --
  // used identically by click resolution and hover preview, so the
  // preview always matches what a click there would actually do.
  function resolveEdge(clientX, clientY) {
    if (!currentState) return null
    const pt = svgPoint(clientX, clientY)
    if (!pt) return null
    let best = null
    let bestDist = Infinity
    for (const edge of legalMoves(currentState)) {
      const d = distanceToEdge(edge, pt.x, pt.y)
      if (d < bestDist) {
        bestDist = d
        best = edge
      }
    }
    return best && bestDist <= reachUnits ? best : null
  }

  function setPreview(edge) {
    const key = edge ? edgeKey(edge) : null
    if (previewEl && previewEl.dataset.key !== key) {
      previewEl.classList.remove('preview')
      previewEl = null
    }
    if (edge && !previewEl) {
      const el = edgeElements.get(key)
      if (el) {
        el.classList.add('preview')
        el.dataset.key = key
        previewEl = el
      }
    }
  }

  svg.addEventListener('pointermove', (event) => {
    if (!interactive) return
    setPreview(resolveEdge(event.clientX, event.clientY))
  })
  svg.addEventListener('pointerleave', () => setPreview(null))

  svg.addEventListener('click', (event) => {
    if (!interactive || !onEdgeTap) return
    const edge = resolveEdge(event.clientX, event.clientY)
    if (edge) onEdgeTap(edge)
  })

  function setInteractive(value) {
    interactive = value
    svg.classList.toggle('board-inert', !value)
    if (!value) setPreview(null)
  }

  function el(tag, attrs) {
    const node = document.createElementNS(SVG_NS, tag)
    for (const [k, v] of Object.entries(attrs)) node.setAttribute(k, v)
    return node
  }

  function initial(name) {
    return (name || '?').trim().charAt(0).toUpperCase() || '?'
  }

  // Full re-render on every state update. Boards here top out at 15x15
  // (480 edges / 225 boxes) -- cheap enough to rebuild the DOM wholesale
  // on every move rather than diffing, and far simpler to reason about.
  //
  // `you`: the viewer's own seat -- drives relative "you"/p1/p2/p3
  //   coloring so a player always sees themselves as blue.
  // `players`: roster ([{seat, name}, ...]) -- box labels show the
  //   owner's initial, both for a nicer kid-friendly board and so
  //   ownership never depends on color alone (accessibility).
  // `justEdge` / `justBoxes`: what changed *this specific call* -- only
  //   these get the "just claimed" pop animation; every render is a full
  //   rebuild, so without this every already-claimed box would replay
  //   its animation on every single move.
  // `lastOpponentEdge`: edge to keep glowing (the "what did they just
  //   do" highlight) until the viewer's own next move.
  function render(state, { you = 0, players = [], justEdge = null, justBoxes = [], lastOpponentEdge = null } = {}) {
    const { rows, columns } = state.config
    const totalPlayers = state.config.players
    currentConfig = state.config
    currentState = state
    edgeElements = new Map()
    previewEl = null
    resize() // must run before the viewBox is set -- it computes padUnits, used below
    svg.setAttribute('viewBox', `${-padUnits} ${-padUnits} ${columns * CELL + padUnits * 2} ${rows * CELL + padUnits * 2}`)
    svg.innerHTML = ''

    const justBoxSet = new Set(justBoxes)
    const nameFor = (seat) => players.find((p) => p.seat === seat)?.name

    // Boxes first (bottom layer), filled with the owner's relative color.
    for (let r = 0; r < rows; r++) {
      for (let c = 0; c < columns; c++) {
        const idx = r * columns + c
        const owner = state.boxes[idx]
        const claimedNow = justBoxSet.has(idx)
        const classes = ['board-box']
        if (owner !== -1) classes.push(relativeClass(owner, you, totalPlayers))
        if (claimedNow) classes.push('claimed-box')
        const rect = el('rect', {
          x: c * CELL + lineUnits,
          y: r * CELL + lineUnits,
          width: CELL - lineUnits * 2,
          height: CELL - lineUnits * 2,
          rx: 6,
          class: classes.join(' '),
          fill: owner === -1 ? 'transparent' : 'currentColor',
        })
        svg.appendChild(rect)
        if (owner !== -1) {
          svg.appendChild(
            el('text', {
              x: c * CELL + CELL / 2,
              y: r * CELL + CELL / 2 + 1,
              class: 'box-label',
              style: claimedNow ? '' : 'animation: none',
            }),
          ).textContent = initial(nameFor(owner))
        }
      }
    }
    // rect uses fill:currentColor so the relative-color classes (which
    // set `color`, see styles.css .board-box.you/.p1/.p2/.p3) drive both
    // the box fill and (via inheritance) anything else that wants it.

    // Edges -- a single visible line each; tap/hover resolution is
    // geometric (see resolveEdge), not per-element hit-boxes.
    function addEdge(orient, r, c, x1, y1, x2, y2) {
      const claimed = orient === 'H' ? state.hEdges[r][c] !== -1 : state.vEdges[r][c] !== -1
      const owner = orient === 'H' ? state.hEdges[r][c] : state.vEdges[r][c]
      const isJust = justEdge && justEdge.orient === orient && justEdge.r === r && justEdge.c === c
      const isLastOpponent = lastOpponentEdge && lastOpponentEdge.orient === orient && lastOpponentEdge.r === r && lastOpponentEdge.c === c

      const classes = ['board-edge']
      if (claimed) classes.push(relativeClass(owner, you, totalPlayers))
      if (isJust) classes.push('claimed')
      if (isLastOpponent) classes.push('last-bot')
      const line = el('line', { x1, y1, x2, y2, class: classes.join(' ') })
      svg.appendChild(line)
      if (!claimed) edgeElements.set(`${orient}:${r}:${c}`, line)

      if (isLastOpponent) {
        // Radius is set entirely in CSS (scaled off --line-width, see
        // .last-bot-marker/@keyframes lastBotMarker in styles.css), not
        // as an attribute here -- a fixed attribute value would just get
        // silently overridden by the CSS animation's own `r` keyframes
        // anyway (CSS wins over presentation attributes), and a fixed
        // value has the same "shrinks to invisible on bigger boards"
        // problem the line thickness itself had.
        svg.appendChild(el('circle', { cx: (x1 + x2) / 2, cy: (y1 + y2) / 2, class: 'last-bot-marker' }))
      }
    }

    for (let r = 0; r <= rows; r++) {
      for (let c = 0; c < columns; c++) {
        addEdge('H', r, c, c * CELL, r * CELL, (c + 1) * CELL, r * CELL)
      }
    }
    for (let r = 0; r < rows; r++) {
      for (let c = 0; c <= columns; c++) {
        addEdge('V', r, c, c * CELL, r * CELL, c * CELL, (r + 1) * CELL)
      }
    }

    // Dots last (top layer).
    for (let r = 0; r <= rows; r++) {
      for (let c = 0; c <= columns; c++) {
        svg.appendChild(el('circle', { cx: c * CELL, cy: r * CELL, r: DOT_R, class: 'board-dot' }))
      }
    }
  }

  return {
    render,
    setInteractive,
    onTap(cb) {
      onEdgeTap = cb
    },
    destroy() {
      resizeObserver.disconnect()
      window.removeEventListener('orientationchange', resize)
      wrapper.remove()
    },
  }
}
