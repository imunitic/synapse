// The cases every history that reads session files has to pass.

import { join } from 'node:path'
import { describe, expect, it } from 'vitest'
import type { Environment } from '../roots.ts'
import type { HarnessHistory } from './history.ts'
import type { testRoot } from './test-files.ts'

export interface SessionFiles {
  history: (environment: Environment) => HarnessHistory
  // Writes a session file, `age` places from the newest, started as `start` says and held in
  // `cwd`.
  write: (home: string, id: string, age: number, start: string | undefined, cwd: string) => void
  // How a headless session says it was started, and the others.
  headless: string
  kept: readonly (string | undefined)[]
}

export function sessionCases(
  root: ReturnType<typeof testRoot>,
  { history, write, headless, kept }: SessionFiles,
): void {
  const listed = async (home: string) =>
    (await history({ env: {}, home }).sessions()).map((s) => s.id)

  describe('the sessions listed', () => {
    it('leave out the headless ones and keep the others', async () => {
      const home = root.folder('home')
      const work = root.folder('work')
      write(home, 'headless', 0, headless, work)
      kept.forEach((start, i) => write(home, `kept${i}`, i + 1, start, work))
      expect(await listed(home)).toEqual(kept.map((_, i) => `kept${i}`))
    })

    it('include one older than many headless ones and ones whose folder is gone', async () => {
      const home = root.folder('home')
      const work = root.folder('work')
      for (let i = 0; i < 45; i++) write(home, `headless${i}`, i, headless, work)
      for (let i = 45; i < 90; i++) write(home, `gone${i}`, i, 'cli', join(root.path(), 'gone'))
      write(home, 'kept', 90, 'cli', work)
      expect(await listed(home)).toEqual(['kept'])
    })

    it('are at most 20, the newest', async () => {
      const home = root.folder('home')
      const work = root.folder('work')
      for (let i = 0; i < 50; i++) write(home, `s${i}`, i, i % 2 ? headless : 'cli', work)
      expect(await listed(home)).toEqual(Array.from({ length: 20 }, (_, i) => `s${i * 2}`))
    })
  })
}
