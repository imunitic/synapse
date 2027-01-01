import { mkdirSync, utimesSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { describe, expect, it } from 'vitest'
import { sessionCases } from '../../history/session-cases.ts'
import { line, testRoot } from '../../history/test-files.ts'
import { claudeHistory, claudeSessionHead, claudeWorkspaces, projectFolderName } from './history.ts'

const root = testRoot()

describe('the folders Claude Code is allowed to work in', () => {
  const file = JSON.stringify({
    oauthAccount: { emailAddress: 'someone@example.com' },
    projects: {
      '/a': { hasTrustDialogAccepted: true, lastSessionModified: 1000 },
      '/b': { hasTrustDialogAccepted: true, lastSessionModified: 3000 },
      '/c': { hasTrustDialogAccepted: false, lastSessionModified: 9000 },
      '/d': { hasTrustDialogAccepted: true },
      '/e': { allowedTools: [] },
      '/f': 'not an entry',
    },
  })

  it('are the allowed ones, the most recently used first, those with no time last', () => {
    expect(claudeWorkspaces(file)).toEqual([
      { path: '/b', lastUsed: new Date(3000).toISOString() },
      { path: '/a', lastUsed: new Date(1000).toISOString() },
      { path: '/d', lastUsed: null },
    ])
  })

  it('say nothing of the rest of the file', () => {
    expect(JSON.stringify(claudeWorkspaces(file))).not.toContain('someone@example.com')
  })

  it('are none for a file that is not JSON or has no projects', () => {
    expect(claudeWorkspaces('{ nope')).toEqual([])
    expect(claudeWorkspaces('{"projects": []}')).toEqual([])
    expect(claudeWorkspaces('')).toEqual([])
  })

  it('are read from the folder CLAUDE_CONFIG_DIR names, else the home folder', async () => {
    const other = root.folder('claude-config')
    writeFileSync(join(other, '.claude.json'), file)
    const named = claudeHistory({ env: { CLAUDE_CONFIG_DIR: other }, home: '/nowhere' })
    expect((await named.workspaces()).map((w) => w.path)).toEqual(['/b', '/a', '/d'])
    const home = root.folder('home')
    writeFileSync(join(home, '.claude.json'), file)
    expect(await claudeHistory({ env: {}, home }).workspaces()).toHaveLength(3)
    expect(await claudeHistory({ env: {}, home: '/nowhere' }).workspaces()).toEqual([])
  })

  it('name a folder with no time by when its sessions folder last changed', () => {
    expect(projectFolderName('/Users/a/.emacs.d')).toBe('-Users-a--emacs-d')
    expect(projectFolderName('/Users/a/Development/synapse/main')).toBe(
      '-Users-a-Development-synapse-main',
    )
  })

  it('are ordered by the sessions folders for the folders the file has no time for', async () => {
    const home = root.folder('home')
    const projects = join(home, '.claude', 'projects')
    const older = join(projects, projectFolderName('/older'))
    const newer = join(projects, projectFolderName('/newer'))
    mkdirSync(older, { recursive: true })
    mkdirSync(newer, { recursive: true })
    utimesSync(older, new Date('2026-01-01'), new Date('2026-01-01'))
    utimesSync(newer, new Date('2026-03-01'), new Date('2026-03-01'))
    writeFileSync(
      join(home, '.claude.json'),
      JSON.stringify({
        projects: {
          '/older': { hasTrustDialogAccepted: true },
          '/never': { hasTrustDialogAccepted: true },
          '/newer': { hasTrustDialogAccepted: true },
        },
      }),
    )
    const found = await claudeHistory({ env: {}, home }).workspaces()
    expect(found.map((w) => w.path)).toEqual(['/newer', '/older', '/never'])
    expect(found[0]?.lastUsed).toBe(new Date('2026-03-01').toISOString())
    expect(found[2]?.lastUsed).toBeNull()
  })
})

describe('what a Claude session file says of its session', () => {
  it('is its folder and its title, the last the harness gave it', () => {
    const text =
      line({ type: 'file-history-snapshot' }) +
      line({ type: 'user', cwd: '/work/one', message: { content: 'hello' } }) +
      line({ type: 'ai-title', aiTitle: 'First title' }) +
      line({ type: 'last-prompt', lastPrompt: 'the last prompt' }) +
      line({ type: 'ai-title', aiTitle: 'Better title' }) +
      line({ type: 'user', cwd: '/work/two' })
    expect(claudeSessionHead(text)).toEqual({
      cwd: '/work/one',
      title: 'Better title',
      headless: false,
    })
  })

  it('has the last prompt as its title when it has no title', () => {
    const text = line({ cwd: '/w' }) + line({ type: 'last-prompt', lastPrompt: 'fix\nthe   bug' })
    expect(claudeSessionHead(text)).toEqual({ cwd: '/w', title: 'fix the bug', headless: false })
  })

  it('does not read a line that is long, and ignores a line cut off at the end', () => {
    const long = line({ type: 'user', cwd: '/in/a/long/line', blob: 'x'.repeat(300_000) })
    const cut = '{"type":"ai-title","aiTitle":"Cut of'
    expect(claudeSessionHead(long + line({ cwd: '/short' }) + cut)).toEqual({
      cwd: '/short',
      title: null,
      headless: false,
    })
  })

  it('has no folder when the file does not say', () => {
    expect(claudeSessionHead('not json\n')).toEqual({ cwd: null, title: null, headless: false })
  })
})

describe('the sessions Claude Code has kept', () => {
  it('are the newest files of Claude Code, by the folder and title they say', async () => {
    const home = root.folder('home')
    const work = root.folder('work')
    const projects = join(home, '.claude', 'projects', '-work-one')
    mkdirSync(projects, { recursive: true })
    writeFileSync(
      join(projects, 'aaa-111.jsonl'),
      line({ type: 'user', cwd: work }) + line({ type: 'ai-title', aiTitle: 'Old one' }),
    )
    writeFileSync(
      join(projects, 'bbb-222.jsonl'),
      line({ type: 'user', cwd: work }) + line({ type: 'ai-title', aiTitle: 'New one' }),
    )
    writeFileSync(join(projects, 'empty.jsonl'), '')
    writeFileSync(join(projects, 'notes.txt'), 'x')
    utimesSync(join(projects, 'aaa-111.jsonl'), new Date('2026-01-01'), new Date('2026-01-01'))
    utimesSync(join(projects, 'bbb-222.jsonl'), new Date('2026-02-01'), new Date('2026-02-01'))
    const found = await claudeHistory({ env: {}, home }).sessions()
    expect(found).toEqual([
      {
        id: 'bbb-222',
        path: work,
        title: 'New one',
        lastUsed: new Date('2026-02-01').toISOString(),
      },
      {
        id: 'aaa-111',
        path: work,
        title: 'Old one',
        lastUsed: new Date('2026-01-01').toISOString(),
      },
    ])
  })
})

sessionCases(root, {
  history: claudeHistory,
  headless: 'sdk-cli',
  kept: ['cli', undefined],
  write(home, id, age, start, cwd) {
    const projects = join(home, '.claude', 'projects', '-work')
    mkdirSync(projects, { recursive: true })
    const file = join(projects, `${id}.jsonl`)
    writeFileSync(file, line({ type: 'user', cwd, entrypoint: start }))
    const used = new Date(Date.UTC(2026, 2, 1) - age * 1000)
    utimesSync(file, used, used)
  },
})
