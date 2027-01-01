import { mkdirSync, utimesSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { describe, expect, it } from 'vitest'
import { sessionCases, type SessionFiles } from '../../history/session-cases.ts'
import { line, testRoot } from '../../history/test-files.ts'
import { codexHistory, codexSessionFile, codexSessionHead, codexWorkspaces } from './history.ts'

const root = testRoot()

const write: SessionFiles['write'] = (home, id, age, start, cwd) => {
  const day = join(home, '.codex', 'sessions', '2026', '03', '01')
  mkdirSync(day, { recursive: true })
  const used = new Date(Date.UTC(2026, 2, 1) - age * 1000)
  const file = join(day, `rollout-${used.toISOString().replaceAll(':', '-')}-${id}.jsonl`)
  writeFileSync(file, line({ type: 'session_meta', payload: { id, cwd, source: start } }))
  utimesSync(file, used, used)
}

describe('the folders Codex trusts', () => {
  const toml = [
    'model = "x"',
    '[projects."/a b"]',
    'trust_level = "trusted"',
    '',
    "[projects.'/lit']",
    'trust_level = "trusted"  # approved',
    '[projects."/untrusted"]',
    'trust_level = "untrusted"',
    '[projects."/with \\"quote\\""]',
    'trust_level = "trusted"',
    '[other]',
    'trust_level = "trusted"',
  ].join('\n')

  it('are the trusted tables, the last one in the file first', () => {
    expect(codexWorkspaces(toml)).toEqual([
      { path: '/with "quote"', lastUsed: null },
      { path: '/lit', lastUsed: null },
      { path: '/a b', lastUsed: null },
    ])
  })

  it('are read from CODEX_HOME, else the .codex folder of the home folder', async () => {
    const home = root.folder('home')
    mkdirSync(join(home, '.codex'))
    writeFileSync(join(home, '.codex', 'config.toml'), toml)
    expect(await codexHistory({ env: {}, home }).workspaces()).toHaveLength(3)
    const other = root.folder('codex-home')
    writeFileSync(join(other, 'config.toml'), '[projects."/x"]\ntrust_level = "trusted"\n')
    const named = codexHistory({ env: { CODEX_HOME: other }, home })
    expect(await named.workspaces()).toEqual([{ path: '/x', lastUsed: null }])
  })
})

describe('what a Codex rollout file says of its session', () => {
  const meta = line({ type: 'session_meta', payload: { id: 'abc', cwd: '/work' } })
  const context = line({
    type: 'response_item',
    payload: {
      type: 'message',
      role: 'user',
      content: [{ type: 'input_text', text: '<environment_context>\n  <cwd>/work</cwd>' }],
    },
  })
  const prompt = (text: string) =>
    line({
      type: 'response_item',
      payload: { type: 'message', role: 'user', content: [{ type: 'input_text', text }] },
    })

  it('is its id, its folder and the first prompt that is not context', () => {
    expect(codexSessionHead(meta + context + prompt('check the design') + prompt('later'))).toEqual(
      {
        id: 'abc',
        cwd: '/work',
        title: 'check the design',
        headless: false,
      },
    )
  })

  it('has no title before a prompt, and no id without a session_meta', () => {
    expect(codexSessionHead(meta + context)).toEqual({
      id: 'abc',
      cwd: '/work',
      title: null,
      headless: false,
    })
    expect(codexSessionHead(prompt('hi'))).toEqual({
      id: null,
      cwd: null,
      title: 'hi',
      headless: false,
    })
  })

  it('does not take a message of the assistant for a prompt', () => {
    const reply = line({
      type: 'response_item',
      payload: { type: 'message', role: 'assistant', content: [{ text: 'Sure' }] },
    })
    expect(codexSessionHead(meta + reply).title).toBeNull()
  })
})

describe('the sessions Codex has kept', () => {
  it('are the newest rollout files of Codex, the newest day first', async () => {
    const home = root.folder('home')
    const a = root.folder('a')
    const b = root.folder('b')
    const day = (d: string) => {
      const path = join(home, '.codex', 'sessions', ...d.split('-'))
      mkdirSync(path, { recursive: true })
      return path
    }
    const rollout = (id: string, cwd: string, text: string) =>
      line({ type: 'session_meta', payload: { id, cwd } }) +
      line({
        type: 'response_item',
        payload: { type: 'message', role: 'user', content: [{ type: 'input_text', text }] },
      })
    writeFileSync(
      join(day('2026-03-01'), 'rollout-2026-03-01T10-00-00-old.jsonl'),
      rollout('old', a, 'older'),
    )
    writeFileSync(
      join(day('2026-03-02'), 'rollout-2026-03-02T09-00-00-new.jsonl'),
      rollout('new', b, 'newer'),
    )
    writeFileSync(join(day('2026-03-02'), 'other.jsonl'), rollout('x', '/c', 'not a rollout'))
    // Last used is when the file last changed.
    utimesSync(
      join(day('2026-03-01'), 'rollout-2026-03-01T10-00-00-old.jsonl'),
      new Date('2026-03-01'),
      new Date('2026-03-01'),
    )
    utimesSync(
      join(day('2026-03-02'), 'rollout-2026-03-02T09-00-00-new.jsonl'),
      new Date('2026-03-02'),
      new Date('2026-03-02'),
    )
    const found = await codexHistory({ env: {}, home }).sessions()
    expect(found.map((s) => [s.id, s.path, s.title])).toEqual([
      ['new', b, 'newer'],
      ['old', a, 'older'],
    ])
  })

  it('leave a headless rollout of Codex to be found by its id', async () => {
    const home = root.folder('home')
    write(home, 'run', 0, 'exec', root.folder('work'))
    const sessions = join(home, '.codex', 'sessions')
    expect(await codexSessionFile(sessions, 'run')).toMatch(/-run\.jsonl$/)
  })
})

sessionCases(root, {
  history: codexHistory,
  headless: 'exec',
  kept: ['cli', 'vscode', undefined],
  write,
})
