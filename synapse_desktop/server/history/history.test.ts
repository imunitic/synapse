import { join } from 'node:path'
import { describe, expect, it } from 'vitest'
import { histories, listSessions, listWorkspaces, type HarnessHistory } from './history.ts'
import { newestFirst } from './order.ts'
import { testRoot } from './test-files.ts'

const root = testRoot()

describe('the order', () => {
  it('puts the newest first and keeps the order of those with no time, after', () => {
    expect(
      newestFirst([
        { path: 'x', lastUsed: null },
        { path: 'a', lastUsed: '2026-01-01T00:00:00.000Z' },
        { path: 'y', lastUsed: null },
        { path: 'b', lastUsed: '2026-02-01T00:00:00.000Z' },
      ]).map((w) => w.path),
    ).toEqual(['b', 'a', 'x', 'y'])
  })
})

describe('the same question of every harness', () => {
  function fake(harness: HarnessHistory['harness'], paths: string[] | Error): HarnessHistory {
    return {
      harness,
      sessions: () => Promise.resolve([]),
      workspaces: () =>
        paths instanceof Error
          ? Promise.reject(paths)
          : Promise.resolve(paths.map((path) => ({ path, lastUsed: null }))),
    }
  }

  it('gives a list for each harness, without the folders that are gone', async () => {
    const here = root.folder('here')
    const result = await listWorkspaces([
      fake('Claude', [here, join(root.path(), 'deleted')]),
      fake('Codex', []),
      fake('Opencode', [here]),
    ])
    expect(result).toEqual({
      Claude: [{ path: here, lastUsed: null }],
      Codex: [],
      Opencode: [{ path: here, lastUsed: null }],
    })
  })

  it('gives none for a harness that fails, and the others as they are', async () => {
    const here = root.folder('here')
    const result = await listWorkspaces([
      fake('Claude', new Error('unreadable')),
      fake('Codex', [here]),
      fake('Opencode', []),
    ])
    expect(result.Claude).toEqual([])
    expect(result.Codex).toHaveLength(1)
  })

  it('skips a harness that has no history', () => {
    const found = histories({ env: {}, home: root.path() }, [
      { harness: 'Claude', label: 'Claude Code' },
      { harness: 'Codex', label: 'Codex', history: () => fake('Codex', []) },
    ])
    expect(found.map((h) => h.harness)).toEqual(['Codex'])
  })

  it('has an adapter for each harness there is', () => {
    expect(
      histories({ env: {}, home: root.path() })
        .map((h) => h.harness)
        .sort(),
    ).toEqual(['Claude', 'Codex', 'Opencode'])
  })
})

describe('the sessions each harness has kept', () => {
  it('are listed for every harness, without those whose folder is gone, at most so many', async () => {
    const here = root.folder('here')
    const many = Array.from({ length: 30 }, (_, i) => ({
      id: `s${i}`,
      path: here,
      title: null,
      lastUsed: null,
    }))
    const history = (
      harness: HarnessHistory['harness'],
      sessions: HarnessHistory['sessions'],
    ): HarnessHistory => ({ harness, workspaces: () => Promise.resolve([]), sessions })
    const result = await listSessions([
      history('Claude', () =>
        Promise.resolve([
          { id: 'a', path: join(root.path(), 'gone'), title: null, lastUsed: null },
          ...many,
        ]),
      ),
      history('Codex', () => Promise.reject(new Error('unreadable'))),
      history('Opencode', () => Promise.resolve([])),
    ])
    expect(result.Claude).toHaveLength(20)
    expect(result.Claude.every((s) => s.path === here)).toBe(true)
    expect(result.Codex).toEqual([])
    expect(result.Opencode).toEqual([])
  })
})
