import { copyFileSync, mkdirSync } from 'node:fs'
import { DatabaseSync } from 'node:sqlite'
import { join } from 'node:path'
import { describe, expect, it } from 'vitest'
import { testRoot } from '../../history/test-files.ts'
import { opencodeHistory, opencodeSessions, opencodeWorkspaces } from './history.ts'

const root = testRoot()

describe('the folders OpenCode has sessions in', () => {
  const COLUMNS =
    '(id text primary key, parent_id text, directory text not null, time_updated integer not null)'

  function database(tables: readonly ('session' | 'session_v2')[], rows = ROWS): string {
    const file = join(root.path(), `opencode-${tables.join('-')}.db`)
    const db = new DatabaseSync(file)
    for (const table of tables) {
      db.exec(`create table ${table} ${COLUMNS}`)
      const add = db.prepare(`insert into ${table} values (?, ?, ?, ?)`)
      for (const row of rows) add.run(...row)
    }
    db.close()
    return file
  }

  const ROWS: readonly [string, string | null, string, number][] = [
    ['1', null, '/old', 1000],
    ['2', null, '/new', 5000],
    ['3', null, '/new', 4000],
    ['4', '1', '/child-only', 9000],
    ['5', null, '', 8000],
  ]

  const EXPECTED = [
    { path: '/new', lastUsed: new Date(5000).toISOString() },
    { path: '/old', lastUsed: new Date(1000).toISOString() },
  ]

  it('are the folders of its own sessions, once each, the most recent first', async () => {
    expect(await opencodeWorkspaces(database(['session_v2']))).toEqual(EXPECTED)
  })

  it('are read from the older table by a version that has no session_v2', async () => {
    expect(await opencodeWorkspaces(database(['session']))).toEqual(EXPECTED)
  })

  it('are read from session_v2 and not from the older table when both are there', async () => {
    const file = join(root.path(), 'both.db')
    const db = new DatabaseSync(file)
    db.exec(`create table session ${COLUMNS}`)
    db.exec(`create table session_v2 ${COLUMNS}`)
    db.prepare('insert into session values (?, ?, ?, ?)').run('1', null, '/stale', 9000)
    db.prepare('insert into session_v2 values (?, ?, ?, ?)').run('1', null, '/current', 1000)
    db.close()
    expect((await opencodeWorkspaces(file)).map((w) => w.path)).toEqual(['/current'])
  })

  it('are none when there is no database', async () => {
    expect(await opencodeWorkspaces(join(root.path(), 'missing.db'))).toEqual([])
  })

  it('are read from XDG_DATA_HOME, else the share folder of the home folder', async () => {
    const data = root.folder('data')
    mkdirSync(join(data, 'opencode'))
    const source = database(['session_v2'])
    copyFileSync(source, join(data, 'opencode', 'opencode.db'))
    const named = opencodeHistory({ env: { XDG_DATA_HOME: data }, home: '/nowhere' })
    expect(await named.workspaces()).toHaveLength(2)
    const home = root.folder('home')
    mkdirSync(join(home, '.local', 'share', 'opencode'), { recursive: true })
    copyFileSync(source, join(home, '.local', 'share', 'opencode', 'opencode.db'))
    expect(await opencodeHistory({ env: {}, home }).workspaces()).toHaveLength(2)
  })
})

describe('the sessions OpenCode has kept', () => {
  const SESSION_COLUMNS =
    '(id text primary key, parent_id text, directory text not null, title text, time_updated integer not null, time_archived integer)'

  it('are the newest top-level sessions of OpenCode, with their titles', async () => {
    const file = join(root.path(), 'sessions.db')
    const db = new DatabaseSync(file)
    db.exec(`create table session_v2 ${SESSION_COLUMNS}`)
    const add = db.prepare('insert into session_v2 values (?, ?, ?, ?, ?, null)')
    add.run('ses_1', null, '/a', 'Older', 1000)
    add.run('ses_2', null, '/b', null, 5000)
    add.run('ses_3', 'ses_1', '/a', 'A child', 9000)
    add.run('ses_4', null, '', 'No folder', 8000)
    db.close()
    expect(await opencodeSessions(file)).toEqual([
      { id: 'ses_2', path: '/b', title: null, lastUsed: new Date(5000).toISOString() },
      { id: 'ses_1', path: '/a', title: 'Older', lastUsed: new Date(1000).toISOString() },
    ])
    expect(await opencodeSessions(join(root.path(), 'missing.db'))).toEqual([])
  })

  it.each(['session_v2', 'session'])(
    'leave out the archived sessions of the %s table of OpenCode, however many are newer',
    async (table) => {
      const file = join(root.path(), `archived-${table}.db`)
      const db = new DatabaseSync(file)
      db.exec(`create table ${table} ${SESSION_COLUMNS}`)
      const add = db.prepare(`insert into ${table} values (?, null, '/a', null, ?, ?)`)
      add.run('kept', 1000, null)
      for (let i = 0; i < 41; i++) add.run(`archived${i}`, 2000 + i, 3000)
      db.close()
      expect((await opencodeSessions(file)).map((s) => s.id)).toEqual(['kept'])
    },
  )
})
