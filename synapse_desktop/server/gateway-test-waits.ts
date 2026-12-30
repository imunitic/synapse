// Waits for the gateway tests: each one ends at an event, and fails with a message after a deadline
// worked out from the interval that should make the event happen, never after a fixed sleep.
import type { ChildProcess } from 'node:child_process'
import type { EventEmitter } from 'node:events'

// How many of an interval a test waits for something due within one or two of them. Generous, so a
// slow CI runner does not fail a test, while a missing event still fails in about a second.
export const INTERVALS_OF_SLACK = 25

// The deadline for an event due within `count` intervals of `intervalMs`.
export function within(intervalMs: number, count = 1): number {
  return intervalMs * count * INTERVALS_OF_SLACK
}

// Resolves at the first `event` of `emitter`, or rejects with `what` after `deadlineMs`.
export function nextEvent<T = unknown>(
  emitter: EventEmitter,
  event: string,
  deadlineMs: number,
  what: string,
): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const timer = setTimeout(() => {
      emitter.off(event, done)
      reject(new Error(`${what} (no ${event} within ${deadlineMs} ms)`))
    }, deadlineMs)
    const done = (value: T) => {
      clearTimeout(timer)
      resolve(value)
    }
    emitter.once(event, done)
  })
}

// A socket's close, at once if it is closed already.
export function closeOf(
  socket: EventEmitter & { readonly readyState: number },
  deadlineMs: number,
  what: string,
): Promise<void> {
  // WebSocket.CLOSED, without importing ws here.
  if (socket.readyState === 3) return Promise.resolve()
  return nextEvent<void>(socket, 'close', deadlineMs, what).then(() => undefined)
}

// Checks again every `everyMs` until `check` gives a value, or rejects with `what` after `deadlineMs`.
export async function until<T>(
  check: () => Promise<T | null> | T | null,
  everyMs: number,
  deadlineMs: number,
  what: string,
): Promise<T> {
  const end = Date.now() + deadlineMs
  for (;;) {
    const value = await check()
    if (value !== null) return value
    if (Date.now() >= end) throw new Error(`${what} (not within ${deadlineMs} ms)`)
    await new Promise((resolve) => setTimeout(resolve, everyMs))
  }
}

// Ends a child process and waits until it has exited, so that no test leaves one behind.
export async function stopChild(child: ChildProcess, deadlineMs = 5000): Promise<void> {
  if (child.exitCode !== null || child.signalCode !== null) return
  const exited = nextEvent(child, 'exit', deadlineMs, 'child did not exit')
  child.kill('SIGTERM')
  try {
    await exited
  } catch {
    const killed = nextEvent(child, 'exit', deadlineMs, 'child did not exit after SIGKILL')
    child.kill('SIGKILL')
    await killed
  }
}
