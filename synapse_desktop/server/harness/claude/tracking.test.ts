import { appendFile, mkdir, utimes, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { describe, expect, it } from 'vitest'
import { followed } from '../watch-cases.ts'

const files = followed()

const claudeFile = (id: string, project = '-work') =>
  join(files.home, '.claude', 'projects', project, `${id}.jsonl`)

describe('a Claude session', () => {
  const registration = (id: string) => ({
    harness: 'claude',
    sessionId: id,
    cwd: '/work',
    startedAt: Date.now(),
  })

  it('is made known when it is registered, and followed once its file is there', async () => {
    await files.register('claude-a.json', registration('aaa'))
    await files.watcher.poll()
    expect(files.sources).toEqual([{ id: 'aaa', harness: 'Claude', cwd: '/work' }])
    expect(files.lines).toEqual({})

    // The file of a session begins when the first prompt is sent.
    await mkdir(join(claudeFile('aaa'), '..'), { recursive: true })
    await writeFile(claudeFile('aaa'), '{"n":1}\n{"n":2}\n')
    await files.watcher.poll()
    expect(files.lines.aaa).toEqual(['{"n":1}', '{"n":2}'])
  })

  it('passes on only what was appended, and waits for the end of a line that is half written', async () => {
    await files.register('claude-a.json', registration('aaa'))
    await mkdir(join(claudeFile('aaa'), '..'), { recursive: true })
    await writeFile(claudeFile('aaa'), '{"n":1}\n{"n"')
    await files.watcher.poll()
    expect(files.lines.aaa).toEqual(['{"n":1}'])

    await appendFile(claudeFile('aaa'), ':2}\n{"n":3}\n')
    await files.watcher.poll()
    expect(files.lines.aaa).toEqual(['{"n":1}', '{"n":2}', '{"n":3}'])

    await files.watcher.poll()
    expect(files.lines.aaa).toHaveLength(3)
  })

  it('finds the file in whichever project folder it is, and does not mix two sessions up', async () => {
    await files.register('claude-a.json', registration('aaa'))
    await files.register('claude-b.json', registration('bbb'))
    await mkdir(join(claudeFile('aaa', '-one'), '..'), { recursive: true })
    await mkdir(join(claudeFile('bbb', '-two'), '..'), { recursive: true })
    await writeFile(claudeFile('aaa', '-one'), '{"from":"a"}\n')
    await writeFile(claudeFile('bbb', '-two'), '{"from":"b"}\n')
    await files.watcher.poll()
    expect(files.lines).toEqual({ aaa: ['{"from":"a"}'], bbb: ['{"from":"b"}'] })
  })

  it('uses the folder a registration names for Claude', async () => {
    const elsewhere = join(files.dir, 'config')
    await files.register('claude-a.json', { ...registration('aaa'), configDir: elsewhere })
    await mkdir(join(elsewhere, 'projects', '-w'), { recursive: true })
    await writeFile(join(elsewhere, 'projects', '-w', 'aaa.jsonl'), '{"ok":true}\n')
    await files.watcher.poll()
    expect(files.lines.aaa).toEqual(['{"ok":true}'])
  })

  it('is made known with the effort it was started with, else the one of its settings, else none', async () => {
    const config = join(files.dir, 'config')
    await mkdir(config, { recursive: true })
    await writeFile(join(config, 'settings.json'), '{"effortLevel":"medium"}')
    await files.register('claude-a.json', {
      ...registration('aaa'),
      effort: 'high',
      configDir: config,
    })
    await files.register('claude-b.json', { ...registration('bbb'), configDir: config })
    await files.register('claude-c.json', registration('ccc'))
    await files.watcher.poll()
    expect(files.sources).toEqual([
      { id: 'aaa', harness: 'Claude', cwd: '/work', effort: 'high' },
      { id: 'bbb', harness: 'Claude', cwd: '/work', effort: 'medium' },
      { id: 'ccc', harness: 'Claude', cwd: '/work' },
    ])
  })

  it('is made known with the model it was started with, else the one of its settings, else none', async () => {
    const config = join(files.dir, 'config')
    await mkdir(config, { recursive: true })
    await writeFile(join(config, 'settings.json'), '{"model":"sonnet","effortLevel":"medium"}')
    await files.register('claude-a.json', {
      ...registration('aaa'),
      model: 'claude-opus-5-5',
      configDir: config,
    })
    await files.register('claude-b.json', { ...registration('bbb'), configDir: config })
    await files.register('claude-c.json', registration('ccc'))
    await files.watcher.poll()
    expect(files.sources).toEqual([
      { id: 'aaa', harness: 'Claude', cwd: '/work', effort: 'medium', model: 'claude-opus-5-5' },
      { id: 'bbb', harness: 'Claude', cwd: '/work', effort: 'medium', model: 'sonnet' },
      { id: 'ccc', harness: 'Claude', cwd: '/work' },
    ])
  })

  it('reads a file that was replaced from its start', async () => {
    await files.register('claude-a.json', registration('aaa'))
    await mkdir(join(claudeFile('aaa'), '..'), { recursive: true })
    await writeFile(claudeFile('aaa'), '{"n":1}\n{"n":2}\n{"n":3}\n')
    await files.watcher.poll()
    await writeFile(claudeFile('aaa'), '{"n":9}\n')
    await files.watcher.poll()
    expect(files.lines.aaa).toEqual(['{"n":1}', '{"n":2}', '{"n":3}', '{"n":9}'])
  })
})

describe('a Claude session resumed without its id', () => {
  const now = Date.now()
  const registration = { harness: 'claude', cwd: '/work', startedAt: now }
  const line = (cwd: string, n: number) => JSON.stringify({ cwd, n })

  async function session(id: string, project: string, text: string, mtime = now + 1000) {
    const file = claudeFile(id, project)
    await mkdir(join(file, '..'), { recursive: true })
    await writeFile(file, text)
    await utimes(file, mtime / 1000, mtime / 1000)
    return file
  }

  it('is the session file written to since the run started, last in the folder of the run, read from its start', async () => {
    await session('old', '-work', `${line('/work', 1)}\n`, now - 600_000)
    await session('elsewhere', '-other', `${line('/other', 1)}\n`)
    // Resumed from another folder than the one it began in.
    await session('mine', '-before', `${line('/before', 1)}\n${line('/work', 2)}\n`)
    await files.register('claude-77.json', registration)
    await files.watcher.poll()
    expect(files.sources).toEqual([{ id: 'claude-77', harness: 'Claude', cwd: '/work' }])
    expect(files.lines['claude-77']).toEqual([line('/before', 1), line('/work', 2)])
  })

  it('waits until it is written to, and is not a file another run has', async () => {
    await files.register('claude-1.json', { ...registration, sessionId: 'taken' })
    await files.register('claude-2.json', registration)
    await files.watcher.poll()
    expect(files.lines).toEqual({})

    await session('taken', '-work', `${line('/work', 1)}\n`)
    await session('picked', '-work', `${line('/work', 2)}\n`, now + 500)
    await files.watcher.poll()
    expect(files.lines).toEqual({ taken: [line('/work', 1)], 'claude-2': [line('/work', 2)] })
  })
})
