import { existsSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { createSessionFile } from './gateway-session-file.ts'
import { createGatewaySessions, SESSION_COOKIE } from './gateway-sessions.ts'
import type { IncomingMessage } from 'node:http'

let dir: string
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), 'gateway-sessions-'))
})
afterEach(() => {
  rmSync(dir, { recursive: true, force: true })
  vi.restoreAllMocks()
})

const request = (token: string) =>
  ({ headers: { cookie: `${SESSION_COOKIE}=${token}` } }) as IncomingMessage

describe('gateway session file', () => {
  it('keeps logins across a restart in a file readable only by its owner, without tokens', async () => {
    const path = join(dir, 'sessions.json')
    const store = createGatewaySessions({ persistence: createSessionFile(path) })
    const issued = store.issue('alice', true)
    expect(statSync(path).mode & 0o777).toBe(0o600)
    expect(readFileSync(path, 'utf8')).not.toContain(issued.token)
    const restarted = createGatewaySessions({ persistence: createSessionFile(path) })
    expect(await restarted.authenticate(request(issued.token))).toEqual(issued.session)
  })

  it('starts with no logins when the file is missing or damaged', () => {
    expect(createSessionFile(join(dir, 'missing.json')).load()).toEqual([])
    for (const content of ['{', '[]', '{"version":2,"sessions":[]}', '{"version":1}']) {
      writeFileSync(join(dir, 'bad.json'), content)
      expect(createSessionFile(join(dir, 'bad.json')).load()).toEqual([])
    }
  })

  it('logs a failed write without details and keeps sign-in working', async () => {
    const error = vi.spyOn(console, 'error').mockImplementation(() => {})
    const path = join(dir, 'no-such-folder', 'sessions.json')
    const store = createGatewaySessions({ persistence: createSessionFile(path) })
    const issued = store.issue('alice')
    store.issue('alice')
    expect(await store.authenticate(request(issued.token))).toEqual(issued.session)
    expect(existsSync(path)).toBe(false)
    expect(error).toHaveBeenCalledTimes(1)
    expect(String(error.mock.calls[0]?.[0])).not.toContain(dir)
  })
})
