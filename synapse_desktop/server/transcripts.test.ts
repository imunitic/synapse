import { mkdir, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { describe, expect, it } from 'vitest'
import { followed } from './harness/watch-cases.ts'
import { watchTranscripts } from './transcripts.ts'

const files = followed()

const claudeFile = (id: string) => join(files.home, '.claude', 'projects', '-work', `${id}.jsonl`)

describe('registrations', () => {
  it('are read once, a file that is not one is ignored, and a run the server knows is followed too', async () => {
    await files.register('claude-a.json', {
      harness: 'claude',
      sessionId: 'aaa',
      cwd: '/w',
      startedAt: 1,
    })
    await writeFile(join(files.sessions, 'notes.json'), 'not json')
    await files.register('other.json', { harness: 'gemini', cwd: '/w', startedAt: 1 })
    await files.register('.hidden.json', {
      harness: 'claude',
      sessionId: 'hhh',
      cwd: '/w',
      startedAt: 1,
    })
    await files.watcher.poll()
    await files.watcher.poll()
    expect(files.sources).toEqual([
      { id: 'aaa', harness: 'Claude', cwd: '/work'.replace('work', 'w') },
    ])

    files.watcher.register('direct', {
      harness: 'claude',
      sessionId: 'ddd',
      cwd: '/d',
      startedAt: 1,
    })
    expect(files.sources.at(-1)).toEqual({ id: 'direct', harness: 'Claude', cwd: '/d' })
    await mkdir(join(claudeFile('ddd'), '..'), { recursive: true })
    await writeFile(claudeFile('ddd'), '{"d":1}\n')
    await files.watcher.poll()
    expect(files.lines.direct).toEqual(['{"d":1}'])
  })

  it('passes lines on in batches that are not too big', async () => {
    files.watcher.register('big', { harness: 'claude', sessionId: 'big', cwd: '/d', startedAt: 1 })
    await mkdir(join(claudeFile('big'), '..'), { recursive: true })
    const batches: number[] = []
    files.watcher.stop()
    files.watcher = watchTranscripts({
      dir: files.sessions,
      home: files.home,
      intervalMs: 1_000_000,
      events: { onSource: () => undefined, onLines: (_id, batch) => batches.push(batch.length) },
    })
    files.watcher.register('big', { harness: 'claude', sessionId: 'big', cwd: '/d', startedAt: 1 })
    await writeFile(
      claudeFile('big'),
      Array.from({ length: 450 }, (_, i) => `{"n":${i}}`).join('\n') + '\n',
    )
    await files.watcher.poll()
    expect(batches).toEqual([200, 200, 50])
  })
})
