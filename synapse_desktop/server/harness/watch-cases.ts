// A folder of registrations that is watched, made anew for each case, and what the watching told.

import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, beforeEach } from 'vitest'
import { watchTranscripts, type Source, type Watcher } from '../transcripts.ts'

export function followed() {
  const files = {
    dir: '',
    home: '',
    sessions: '',
    sources: [] as Source[],
    lines: {} as Record<string, string[]>,
    watcher: undefined as unknown as Watcher,
    register: (name: string, registration: Record<string, unknown>): Promise<void> =>
      writeFile(join(files.sessions, name), JSON.stringify(registration)),
  }
  beforeEach(async () => {
    files.dir = await mkdtemp(join(tmpdir(), 'synapse-desktop-transcripts-'))
    files.home = join(files.dir, 'home')
    files.sessions = join(files.dir, 'sessions')
    await mkdir(files.sessions, { recursive: true })
    files.sources = []
    files.lines = {}
    files.watcher = watchTranscripts({
      dir: files.sessions,
      home: files.home,
      intervalMs: 1_000_000,
      events: {
        onSource: (source) => files.sources.push(source),
        onLines: (id, batch) => {
          files.lines[id] = [...(files.lines[id] ?? []), ...batch]
        },
      },
    })
  })
  afterEach(async () => {
    files.watcher.stop()
    await rm(files.dir, { recursive: true, force: true })
  })
  return files
}
