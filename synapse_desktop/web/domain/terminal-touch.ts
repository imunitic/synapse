// Scrolling a terminal with a finger, on a touch screen such as an iPad's. xterm.js 6 scrolls only on
// a real mouse wheel: it carries touch gesture code but never turns it on, and it ignores wheel events
// made by a script. So a vertical swipe is turned into what the wheel would do, through the
// terminal's own interface. When the finger lifts, the terminal glides on and slows down, as a page
// does on a phone.

// What the swipe acts on: the parts of xterm.js's Terminal it reads and calls.
export interface TouchTerminal {
  readonly cols: number
  readonly rows: number
  readonly buffer: { readonly active: { readonly type: 'normal' | 'alternate' } }
  readonly modes: {
    readonly mouseTrackingMode: 'none' | 'x10' | 'vt200' | 'drag' | 'any'
    readonly applicationCursorKeysMode: boolean
  }
  scrollLines(amount: number): void
  input(data: string, wasUserInput?: boolean): void
}

// What turning the wheel by lines does, where the terminal is now. Positive lines go towards newer
// output, as a wheel turned down does. The terminal's position is given in cells, from 1.
export type WheelAction =
  { kind: 'scroll'; lines: number } | { kind: 'send'; data: string } | { kind: 'nothing' }

// What scrolling by this many lines does in the terminal.
export function wheelAction(
  lines: number,
  screen: 'normal' | 'alternate',
  modes: TouchTerminal['modes'],
  at: { col: number; row: number },
): WheelAction {
  if (lines === 0) return { kind: 'nothing' }
  // In the normal screen the terminal scrolls its own history.
  if (screen === 'normal') return { kind: 'scroll', lines }
  const count = Math.abs(lines)
  // A full-screen program that asked for the mouse, such as a harness, gets the wheel itself, in the
  // SGR form such programs ask for: button 64 up, 65 down.
  if (modes.mouseTrackingMode !== 'none') {
    const button = lines < 0 ? 64 : 65
    return { kind: 'send', data: `\x1b[<${button};${at.col};${at.row}M`.repeat(count) }
  }
  // Any other full-screen program, such as a pager, gets the arrow keys, as terminals send them for
  // the wheel there.
  const letter = lines < 0 ? 'A' : 'B'
  const arrow = modes.applicationCursorKeysMode ? `\x1bO${letter}` : `\x1b[${letter}`
  return { kind: 'send', data: arrow.repeat(count) }
}

// What is left of the speed after one frame of the glide.
const FRICTION = 0.95
// Below this speed, in pixels per millisecond, the glide stops.
const SLOWEST = 0.05
const FRAME_MS = 16
// The longest glide, in frames, whatever the speed.
const LONGEST_GLIDE = 240

// The distance of each frame of the glide that follows a swipe ending at this speed, in pixels per
// millisecond. Positive goes towards newer lines.
export function glideDistances(speed: number): number[] {
  const distances: number[] = []
  let left = speed
  while (Math.abs(left) >= SLOWEST && distances.length < LONGEST_GLIDE) {
    distances.push(left * FRAME_MS)
    left *= FRICTION
  }
  return distances
}

// Lets one finger scroll the terminal drawn in element, and returns what stops it. Two fingers, as
// for zooming, are left to the browser.
export function followTouchScrolling(element: HTMLElement, terminal: TouchTerminal): () => void {
  let lastY: number | null = null
  let lastTime = 0
  let speed = 0
  let frame = 0
  // Pixels moved that do not yet make a whole line.
  let pending = 0
  // Where the finger is, in cells, for a program that gets the wheel.
  let at = { col: 1, row: 1 }

  const lineHeight = () => element.clientHeight / Math.max(terminal.rows, 1)
  const move = (pixels: number) => {
    pending += pixels
    const lines = Math.trunc(pending / lineHeight())
    if (lines === 0) return
    pending -= lines * lineHeight()
    const action = wheelAction(lines, terminal.buffer.active.type, terminal.modes, at)
    if (action.kind === 'scroll') terminal.scrollLines(action.lines)
    if (action.kind === 'send') terminal.input(action.data, true)
  }
  const stopGliding = () => {
    cancelAnimationFrame(frame)
    frame = 0
  }
  const cellAt = (touch: Touch) => {
    const box = element.getBoundingClientRect()
    const cell = (offset: number, size: number, count: number) =>
      Math.max(1, Math.min(count, Math.floor((offset / Math.max(size, 1)) * count) + 1))
    return {
      col: cell(touch.clientX - box.left, box.width, terminal.cols),
      row: cell(touch.clientY - box.top, box.height, terminal.rows),
    }
  }

  const onStart = (event: TouchEvent) => {
    stopGliding()
    const touch = event.touches.length === 1 ? event.touches[0] : undefined
    if (touch === undefined) {
      lastY = null
      return
    }
    lastY = touch.clientY
    lastTime = event.timeStamp
    speed = 0
    pending = 0
    at = cellAt(touch)
  }
  const onMove = (event: TouchEvent) => {
    const touch = event.touches.length === 1 ? event.touches[0] : undefined
    if (lastY === null || touch === undefined) return
    // A finger moving up goes towards newer lines, as a wheel turned down does.
    const delta = lastY - touch.clientY
    speed = delta / Math.max(event.timeStamp - lastTime, 1)
    lastY = touch.clientY
    lastTime = event.timeStamp
    // The page itself neither scrolls nor bounces.
    event.preventDefault()
    move(delta)
  }
  const onEnd = () => {
    if (lastY === null) return
    lastY = null
    const distances = glideDistances(speed)
    const glide = () => {
      const distance = distances.shift()
      if (distance === undefined) {
        frame = 0
        return
      }
      move(distance)
      frame = requestAnimationFrame(glide)
    }
    frame = requestAnimationFrame(glide)
  }

  element.addEventListener('touchstart', onStart, { passive: true })
  element.addEventListener('touchmove', onMove, { passive: false })
  element.addEventListener('touchend', onEnd)
  element.addEventListener('touchcancel', onEnd)
  return () => {
    stopGliding()
    element.removeEventListener('touchstart', onStart)
    element.removeEventListener('touchmove', onMove)
    element.removeEventListener('touchend', onEnd)
    element.removeEventListener('touchcancel', onEnd)
  }
}
