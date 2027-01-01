import { appendFile, mkdir, utimes, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { describe, expect, it } from 'vitest'
import { followed } from '../watch-cases.ts'

const files = followed()

describe('a Codex session', () => {
  const now = Date.now()
  const registration = (cwd = '/work') => ({ harness: 'codex', cwd, startedAt: now })
  const rollout = (day: string, name: string) =>
    join(files.home, '.codex', 'sessions', '2026', '11', day, `rollout-${name}.jsonl`)

  async function rolloutFile(
    day: string,
    name: string,
    cwd: string,
    mtime = now + 1000,
  ): Promise<string> {
    const file = rollout(day, name)
    await mkdir(join(file, '..'), { recursive: true })
    await writeFile(file, `${JSON.stringify({ type: 'session_meta', payload: { cwd } })}\n`)
    await utimes(file, mtime / 1000, mtime / 1000)
    return file
  }

  it('is the rollout file that began where and when the run did', async () => {
    const wrong = await rolloutFile('07', 'wrong', '/elsewhere')
    const old = await rolloutFile('07', 'old', '/work', now - 600_000)
    const mine = await rolloutFile('07', 'mine', '/work')
    await files.register('codex-1.json', registration())
    await files.watcher.poll()
    expect(files.sources).toEqual([{ id: 'codex-1', harness: 'Codex', cwd: '/work' }])
    expect(files.lines['codex-1']).toEqual([
      JSON.stringify({ type: 'session_meta', payload: { cwd: '/work' } }),
    ])

    await appendFile(mine, '{"type":"response_item"}\n')
    await appendFile(wrong, '{"x":1}\n')
    await appendFile(old, '{"x":2}\n')
    await files.watcher.poll()
    expect(files.lines['codex-1']).toHaveLength(2)
    expect(files.lines['codex-1']?.[1]).toBe('{"type":"response_item"}')
  })

  it('gives two runs in one folder a file each', async () => {
    await rolloutFile('07', 'first', '/work', now + 1000)
    await rolloutFile('07', 'second', '/work', now + 2000)
    await files.register('codex-1.json', registration())
    await files.watcher.poll()
    await files.register('codex-2.json', registration())
    await files.watcher.poll()
    expect(Object.keys(files.lines).sort()).toEqual(['codex-1', 'codex-2'])
    expect(files.lines['codex-1']).toHaveLength(1)
    expect(files.lines['codex-2']).toHaveLength(1)
  })

  it('reads the exact resumed rollout from the start, including an older session', async () => {
    const sessionId = 'picked-session'
    const first = JSON.stringify({
      type: 'session_meta',
      payload: { id: sessionId, cwd: '/before' },
    })
    const mine = await rolloutFile('01', `old-${sessionId}`, '/before', now - 600_000)
    await writeFile(mine, `${first}\n{"type":"response_item","old":true}\n`)
    await utimes(mine, (now - 600_000) / 1000, (now - 600_000) / 1000)
    for (const day of ['02', '03', '04']) {
      await rolloutFile(day, `different-${sessionId}`, '/work')
    }

    files.watcher.register(sessionId, { harness: 'codex', cwd: '/work', startedAt: now, sessionId })
    await files.watcher.poll()
    expect(files.lines[sessionId]).toEqual([first, '{"type":"response_item","old":true}'])

    await appendFile(mine, '{"type":"response_item","old":false}\n')
    await files.watcher.poll()
    expect(files.lines[sessionId]).toEqual([
      first,
      '{"type":"response_item","old":true}',
      '{"type":"response_item","old":false}',
    ])
  })

  it('waits for a file that is not there yet', async () => {
    await files.register('codex-1.json', registration())
    await files.watcher.poll()
    expect(files.lines).toEqual({})
    await rolloutFile('07', 'late', '/work')
    await files.watcher.poll()
    expect(files.lines['codex-1']).toHaveLength(1)
  })
})
