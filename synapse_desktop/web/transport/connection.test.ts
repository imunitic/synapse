import { describe, expect, it } from 'vitest'
import { CLOSE_REPLACED, CLOSE_TOO_MANY } from '../../shared/constants.ts'
import {
  ACTIVITY_INTERVAL_MS,
  ActivityReporter,
  diagnoseClose,
  DIAGNOSIS_TIMEOUT_MS,
  LOCAL_RETRY_MS,
  MAX_RETRY_MS,
  Reconnector,
  STABLE_CONNECTION_MS,
  retryDelay,
  type ConnectionState,
} from './connection.ts'

const answer = (status: number) => () => Promise.resolve({ status })
const flush = () => new Promise<void>((resolve) => setTimeout(resolve, 0))

// A Reconnector with a manual clock and a connection the test opens and closes.
function harness(status: number | 'offline' | 'stalled' = 401) {
  const timers: { run: () => void; ms: number }[] = []
  const connections: { opened(): void; closed(code?: number): void }[] = []
  const states: ConnectionState[] = []
  let meCalls = 0
  let clock = 0
  const reconnector = new Reconnector({
    now: () => clock,
    connect: (events) => connections.push(events),
    fetch: () => {
      meCalls += 1
      if (status === 'stalled') return new Promise<{ status: number }>(() => {})
      return status === 'offline' ? Promise.reject(new Error('offline')) : answer(status)()
    },
    setTimeout: (run, ms) => {
      const timer = { run, ms }
      timers.push(timer)
      return timer
    },
    clearTimeout: (handle) => {
      const index = timers.indexOf(handle as (typeof timers)[number])
      if (index >= 0) timers.splice(index, 1)
    },
  })
  reconnector.onChange((state) => states.push(state))
  reconnector.start()
  return {
    reconnector,
    timers,
    connections,
    states,
    meCalls: () => meCalls,
    last: () => connections[connections.length - 1],
    fire: () => timers.shift()?.run(),
    setStatus: (next: number | 'offline' | 'stalled') => {
      status = next
    },
    advance: (ms: number) => {
      clock += ms
    },
  }
}

describe('connection diagnosis', () => {
  it('maps the /auth/me answer to the reason the connection closed', async () => {
    expect(await diagnoseClose(answer(401))).toBe('expired')
    expect(await diagnoseClose(answer(200))).toBe('host-unavailable')
    expect(await diagnoseClose(answer(502))).toBe('gateway-unavailable')
    expect(await diagnoseClose(answer(403))).toBe('gateway-unavailable')
    expect(await diagnoseClose(() => Promise.reject(new Error('offline')))).toBe(
      'gateway-unavailable',
    )
  })

  it('waits longer each time, up to a limit', () => {
    expect([0, 1, 2, 3, 4, 5, 6].map(retryDelay)).toEqual([
      1000, 2000, 4000, 8000, 16_000, 30_000, 30_000,
    ])
    expect(retryDelay(100)).toBe(MAX_RETRY_MS)
  })
})

describe('Reconnector', () => {
  it('waits for the person after another tab of the login took the connection', async () => {
    const h = harness(200)
    h.reconnector.setPrivateSession(true)
    h.last()?.opened()
    h.last()?.closed(CLOSE_REPLACED)
    await flush()
    expect(h.reconnector.current()).toBe('replaced')
    expect(h.timers).toEqual([])
    expect(h.meCalls()).toBe(0)
    // Coming back online or to the foreground does not take the connection back.
    h.reconnector.retryNow()
    expect(h.connections).toHaveLength(1)
    h.reconnector.useHere()
    expect(h.connections).toHaveLength(2)
    h.last()?.opened()
    expect(h.reconnector.current()).toBe('connected')
    // Only a replaced connection is taken back.
    h.reconnector.useHere()
    expect(h.connections).toHaveLength(2)
  })

  it('says the account has too many connections and retries with growing waits', async () => {
    const h = harness(200)
    h.reconnector.setPrivateSession(true)
    h.last()?.closed(CLOSE_TOO_MANY)
    await flush()
    expect(h.reconnector.current()).toBe('too-many')
    expect(h.meCalls()).toBe(0)
    expect(h.timers.map((t) => t.ms)).toEqual([retryDelay(0)])
    h.fire()
    h.last()?.closed(CLOSE_TOO_MANY)
    await flush()
    expect(h.timers.map((t) => t.ms)).toEqual([retryDelay(1)])
    h.fire()
    h.last()?.opened()
    expect(h.reconnector.current()).toBe('connected')
  })

  it('keeps the fixed local retry for close codes outside a private session', async () => {
    const h = harness(200)
    h.last()?.closed(CLOSE_REPLACED)
    await flush()
    expect(h.timers.map((t) => t.ms)).toEqual([LOCAL_RETRY_MS])
    expect(h.reconnector.current()).toBe('connected')
  })

  it('keeps the fixed retry outside a private session and never asks /auth/me', async () => {
    const h = harness(401)
    h.last()?.closed()
    await flush()
    expect(h.timers.map((t) => t.ms)).toEqual([LOCAL_RETRY_MS])
    expect(h.meCalls()).toBe(0)
    expect(h.reconnector.current()).toBe('connected')
  })

  it('stops retrying once the login has ended', async () => {
    const h = harness(401)
    h.reconnector.setPrivateSession(true)
    h.last()?.closed()
    await flush()
    expect(h.reconnector.current()).toBe('expired')
    expect(h.timers).toEqual([])
    h.reconnector.retryNow()
    expect(h.connections).toHaveLength(1)
  })

  it('reports an unavailable host or gateway and retries with growing waits', async () => {
    const h = harness(200)
    h.reconnector.setPrivateSession(true)
    h.last()?.closed()
    await flush()
    expect(h.reconnector.current()).toBe('host-unavailable')
    expect(h.timers.map((t) => t.ms)).toEqual([1000])
    h.setStatus('offline')
    h.fire()
    h.last()?.closed()
    await flush()
    expect(h.reconnector.current()).toBe('gateway-unavailable')
    expect(h.timers.map((t) => t.ms)).toEqual([2000])
    h.fire()
    h.last()?.closed()
    await flush()
    expect(h.timers.map((t) => t.ms)).toEqual([4000])
  })

  it('starts again from the shortest wait after a successful connection', async () => {
    const h = harness(200)
    h.reconnector.setPrivateSession(true)
    for (let i = 0; i < 3; i++) {
      h.last()?.closed()
      await flush()
      h.fire()
    }
    h.last()?.opened()
    expect(h.reconnector.current()).toBe('connected')
    h.advance(STABLE_CONNECTION_MS)
    h.last()?.closed()
    await flush()
    expect(h.timers.map((t) => t.ms)).toEqual([1000])
    expect(h.states).toEqual(['host-unavailable', 'connected', 'host-unavailable'])
  })

  it('keeps waiting longer when each connection is cut soon after it opens', async () => {
    const h = harness(200)
    h.reconnector.setPrivateSession(true)
    const waits: number[] = []
    for (let i = 0; i < 4; i++) {
      h.last()?.opened()
      h.advance(STABLE_CONNECTION_MS - 1)
      h.last()?.closed(1009)
      await flush()
      waits.push(h.timers[0]?.ms ?? 0)
      h.fire()
    }
    expect(waits).toEqual([1000, 2000, 4000, 8000])
  })

  it('retries at once when asked, for instance on returning online', async () => {
    const h = harness(200)
    h.reconnector.setPrivateSession(true)
    h.last()?.closed()
    await flush()
    expect(h.connections).toHaveLength(1)
    h.reconnector.retryNow()
    expect(h.connections).toHaveLength(2)
    expect(h.timers).toEqual([])
  })

  it('gives up on a stalled /auth/me, says the gateway is unavailable and retries', async () => {
    const h = harness('stalled')
    h.reconnector.setPrivateSession(true)
    h.last()?.opened()
    h.last()?.closed()
    await flush()
    expect(h.timers.map((t) => t.ms)).toEqual([DIAGNOSIS_TIMEOUT_MS])
    h.fire()
    await flush()
    expect(h.reconnector.current()).toBe('gateway-unavailable')
    expect(h.timers.map((t) => t.ms)).toEqual([1000])
    h.fire()
    expect(h.connections).toHaveLength(2)
  })

  it('retries at once when asked while /auth/me has not answered yet', async () => {
    const h = harness('stalled')
    h.reconnector.setPrivateSession(true)
    h.last()?.opened()
    h.last()?.closed()
    await flush()
    h.reconnector.retryNow()
    expect(h.connections).toHaveLength(2)
    // The abandoned answer no longer changes anything.
    h.setStatus(200)
    h.fire()
    await flush()
    expect(h.reconnector.current()).toBe('connected')
    expect(h.timers).toEqual([])
  })

  it('reconnects in place after signing in again', async () => {
    const h = harness(401)
    h.reconnector.setPrivateSession(true)
    h.last()?.closed()
    await flush()
    expect(h.reconnector.current()).toBe('expired')
    h.reconnector.resume()
    expect(h.reconnector.current()).toBe('connected')
    expect(h.connections).toHaveLength(2)
    // A close from the old connection no longer counts.
    h.connections[0]?.closed()
    await flush()
    expect(h.timers).toEqual([])
  })

  it('can be marked expired by an activity answer', () => {
    const h = harness(200)
    h.reconnector.setPrivateSession(true)
    h.reconnector.markExpired()
    expect(h.reconnector.current()).toBe('expired')
  })
})

describe('ActivityReporter', () => {
  function reporter(status = 200) {
    let time = 0
    const calls: { input: string; init?: RequestInit }[] = []
    let expired = 0
    const r = new ActivityReporter({
      fetch: (input, init) => {
        calls.push({ input, init })
        return Promise.resolve({ status })
      },
      now: () => time,
      onExpired: () => {
        expired += 1
      },
    })
    return {
      r,
      calls,
      expired: () => expired,
      advance: (ms: number) => {
        time += ms
      },
    }
  }

  it('sends nothing for an untouched tab', () => {
    const { calls } = reporter()
    expect(calls).toEqual([])
  })

  it('reports use at most once per interval', async () => {
    const h = reporter()
    h.r.activity()
    await flush()
    h.advance(1000)
    h.r.activity()
    expect(h.calls).toHaveLength(1)
    expect(h.calls[0]).toMatchObject({ input: '/auth/activity', init: { method: 'POST' } })
    h.advance(ACTIVITY_INTERVAL_MS)
    h.r.activity()
    expect(h.calls).toHaveLength(2)
  })

  it('reports an ended login', async () => {
    const h = reporter(401)
    h.r.activity()
    await flush()
    expect(h.expired()).toBe(1)
  })
})
