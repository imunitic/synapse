// The files a test of a history writes, in a folder of its own.

import { mkdirSync, mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, beforeEach } from 'vitest'

// A folder made anew for each test of the file that calls this, and `folder` to make one in it.
export function testRoot() {
  let root = ''
  beforeEach(() => {
    root = mkdtempSync(join(tmpdir(), 'history-'))
  })
  afterEach(() => rmSync(root, { recursive: true, force: true }))
  return {
    path: () => root,
    folder(name: string): string {
      const path = join(root, name)
      mkdirSync(path, { recursive: true })
      return path
    },
  }
}

export const line = (value: unknown) => JSON.stringify(value) + '\n'
