// What the app knows about its connection to a private Synapse gateway, and
// how it reconnects. Only a private session (the gateway answered /auth/me
// with a login) uses this; the desktop app and localhost development keep a
// fixed one-second retry.
//
// When the connection closes, the app asks /auth/me before retrying:
// 401 means the login has ended and retrying stops; 200 means the login is
// fine and the user's host is not answering; anything else, or no answer,
// means the gateway or the network is unavailable.
//
// The gateway's close code says the rest: CLOSE_REPLACED means a newer
// connection of the same login took this one's place, and the page waits
// until the person asks to use it here (`useHere`), so that open tabs do not
// keep replacing each other; CLOSE_TOO_MANY means the account has as many
// connections as allowed, and the page retries with growing waits.

import { CLOSE_REPLACED, CLOSE_TOO_MANY } from '../../shared/constants.ts'

export type ConnectionState =
  'connected' | 'expired' | 'host-unavailable' | 'gateway-unavailable' | 'replaced' | 'too-many'

export type FetchLike = (input: string, init?: RequestInit) => Promise<{ readonly status: number }>

export async function diagnoseClose(
  fetchFn: FetchLike,
  signal?: AbortSignal,
): Promise<ConnectionState> {
  try {
    const response = await fetchFn('/auth/me', {
      cache: 'no-store',
      credentials: 'same-origin',
      ...(signal ? { signal } : {}),
    })
    if (response.status === 401) return 'expired'
    if (response.status === 200) return 'host-unavailable'
    return 'gateway-unavailable'
  } catch {
    return 'gateway-unavailable'
  }
}

// How long the app waits for /auth/me after a close. A request can stall without failing, on a
// half-open connection after a phone changes network or behind a proxy that holds it; without a
// bound the page would keep showing "connected" and never retry.
export const DIAGNOSIS_TIMEOUT_MS = 5000

export const LOCAL_RETRY_MS = 1000
export const FIRST_RETRY_MS = 1000
export const MAX_RETRY_MS = 30_000

// Waits growing from FIRST_RETRY_MS, doubling up to MAX_RETRY_MS.
// How long a connection must stay open before a close of it waits the shortest time again.
export const STABLE_CONNECTION_MS = 10_000

export function retryDelay(attempt: number): number {
  return Math.min(MAX_RETRY_MS, FIRST_RETRY_MS * 2 ** Math.max(0, attempt))
}

type Listener = (state: ConnectionState) => void

export interface ReconnectorOptions {
  // Opens a new connection. Must call `opened` once it is open and `closed`
  // once it has closed (also when it never opened), with the close code if
  // there is one.
  readonly connect: (events: { opened(): void; closed(code?: number): void }) => void
  readonly fetch: FetchLike
  readonly setTimeout: (run: () => void, ms: number) => unknown
  readonly clearTimeout: (handle: unknown) => void
  // The clock, to tell a connection that stayed open from one cut at once. Date.now by default.
  readonly now?: () => number
}

// Keeps one connection going and reports its state. `private` switches from
// the fixed local retry to diagnosis with growing waits.
export class Reconnector {
  private state: ConnectionState = 'connected'
  private readonly listeners = new Set<Listener>()
  private attempt = 0
  private timer: unknown = null
  private privateSession = false
  private generation = 0
  // True while /auth/me is asked after a close, before a retry is scheduled.
  private diagnosing = false
  // When the current connection opened, or null while none is open.
  private openedAt: number | null = null

  private readonly options: ReconnectorOptions

  constructor(options: ReconnectorOptions) {
    this.options = options
  }

  start(): void {
    this.open()
  }

  current(): ConnectionState {
    return this.state
  }

  onChange(listener: Listener): () => void {
    this.listeners.add(listener)
    return () => this.listeners.delete(listener)
  }

  setPrivateSession(value: boolean): void {
    this.privateSession = value
  }

  // The login ended, for instance as reported by an activity request.
  markExpired(): void {
    this.cancelTimer()
    this.set('expired')
  }

  // Retry now: the browser came back online or the app returned to the
  // foreground. Does nothing while connected or after the login ended; while
  // /auth/me is still being asked, that answer is no longer waited for.
  retryNow(): void {
    if (this.state === 'expired') return
    if (this.diagnosing) {
      this.diagnosing = false
      this.open()
      return
    }
    if (this.state === 'connected' || this.timer === null) return
    this.cancelTimer()
    this.open()
  }

  // Connect again after another tab of this login took the connection's
  // place; that tab is then the one replaced.
  useHere(): void {
    if (this.state !== 'replaced') return
    this.attempt = 0
    this.open()
  }

  // After signing in again: start from the shortest wait.
  resume(): void {
    this.cancelTimer()
    this.attempt = 0
    this.set('connected')
    this.open()
  }

  private now(): number {
    return (this.options.now ?? Date.now)()
  }

  private open(): void {
    const generation = ++this.generation
    this.options.connect({
      opened: () => {
        if (generation !== this.generation) return
        this.openedAt = this.now()
        this.set('connected')
      },
      closed: (code) => {
        if (generation !== this.generation) return
        // Only a connection that stayed open starts the waits again from the shortest: one cut
        // soon after it opened (a message too large for the gateway, a host that fails at once)
        // would otherwise be retried every second for as long as it keeps happening.
        if (this.openedAt !== null && this.now() - this.openedAt >= STABLE_CONNECTION_MS)
          this.attempt = 0
        this.openedAt = null
        void this.handleClose(generation, code)
      },
    })
  }

  private async handleClose(generation: number, code?: number): Promise<void> {
    if (!this.privateSession) {
      this.schedule(LOCAL_RETRY_MS)
      return
    }
    if (this.state === 'expired') return
    if (code === CLOSE_REPLACED) {
      this.cancelTimer()
      this.set('replaced')
      return
    }
    if (code === CLOSE_TOO_MANY) {
      this.set('too-many')
      this.schedule(retryDelay(this.attempt))
      this.attempt += 1
      return
    }
    this.diagnosing = true
    const state = await this.diagnose()
    if (generation === this.generation) this.diagnosing = false
    // The login may have been marked expired while /auth/me was asked, or a
    // retry started without waiting for the answer.
    if (generation !== this.generation || this.current() === 'expired') return
    this.set(state)
    if (state === 'expired') return
    this.schedule(retryDelay(this.attempt))
    this.attempt += 1
  }

  // Asks /auth/me, giving up after DIAGNOSIS_TIMEOUT_MS: no answer in time
  // counts as the gateway being unavailable.
  private diagnose(): Promise<ConnectionState> {
    const abort = typeof AbortController === 'function' ? new AbortController() : null
    return new Promise((resolve) => {
      let settled = false
      const finish = (state: ConnectionState) => {
        if (settled) return
        settled = true
        this.options.clearTimeout(timer)
        resolve(state)
      }
      const timer = this.options.setTimeout(() => {
        abort?.abort()
        finish('gateway-unavailable')
      }, DIAGNOSIS_TIMEOUT_MS)
      void diagnoseClose(this.options.fetch, abort?.signal).then(finish)
    })
  }

  private schedule(ms: number): void {
    this.cancelTimer()
    this.timer = this.options.setTimeout(() => {
      this.timer = null
      this.open()
    }, ms)
  }

  private cancelTimer(): void {
    if (this.timer !== null) this.options.clearTimeout(this.timer)
    this.timer = null
  }

  private set(state: ConnectionState): void {
    if (state === this.state) return
    this.state = state
    for (const listener of this.listeners) listener(state)
  }
}

export const ACTIVITY_INTERVAL_MS = 5 * 60 * 1000

export interface ActivityReporterOptions {
  readonly fetch: FetchLike
  readonly now: () => number
  readonly onExpired: () => void
}

// Reports real use to the gateway at most once per ACTIVITY_INTERVAL_MS.
// Call `activity()` for typing, tapping and returning to the app; an
// untouched tab therefore reports nothing and its login can expire.
export class ActivityReporter {
  private lastSent = Number.NEGATIVE_INFINITY
  private inFlight = false

  private readonly options: ActivityReporterOptions

  constructor(options: ActivityReporterOptions) {
    this.options = options
  }

  activity(): void {
    const time = this.options.now()
    if (this.inFlight || time - this.lastSent < ACTIVITY_INTERVAL_MS) return
    this.lastSent = time
    this.inFlight = true
    void this.options
      .fetch('/auth/activity', { method: 'POST', cache: 'no-store', credentials: 'same-origin' })
      .then((response) => {
        if (response.status === 401) this.options.onExpired()
      })
      .catch(() => undefined)
      .finally(() => {
        this.inFlight = false
      })
  }
}
