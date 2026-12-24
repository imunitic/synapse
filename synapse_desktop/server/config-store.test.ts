import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { defaultConfig, defaultHomeLayout, vaultViewCards } from '../shared/calls.ts'
import { handleMessage, type Context } from './calls.ts'
import { loadConfig, loadStoredConfig } from './config-store.ts'
import { createNoteRuns } from './note-runs.ts'

let dir: string
let file: string

beforeEach(async () => {
  dir = await mkdtemp(join(tmpdir(), 'synapse-desktop-config-'))
  file = join(dir, 'config.json')
})

afterEach(async () => {
  await rm(dir, { recursive: true, force: true })
})

function contextFor(): Context {
  return {
    environment: { env: { XDG_CONFIG_HOME: dir }, home: dir },
    configFile: file,
    runCli: () => Promise.reject(new Error('not used')),
    runs: {
      start: () => Promise.reject(new Error('not used')),
      continueRun: () => Promise.reject(new Error('not used')),
      stop: () => undefined,
      stopAll: () => undefined,
    },
    agent: () => Promise.reject(new Error('not used')),
    noteSession: () => Promise.reject(new Error('not used')),
    noteRuns: createNoteRuns(),
    openFile: () => Promise.reject(new Error('not used')),
  }
}

describe('the configuration file', () => {
  it('reads a file written before variables and recent vaults existed', async () => {
    await writeFile(
      file,
      JSON.stringify({ workDir: '/w', definitionPaths: [], defaultHarness: 'Codex' }),
    )
    expect(await loadStoredConfig(file)).toEqual({
      workDir: '/w',
      definitionPaths: [],
      defaultHarness: 'Codex',
      env: {},
      recentVaults: [],
      terminalFolder: null,
      defaultModels: {},
      defaultEfforts: {},
      // Its layout had the Vault card, whose place the cards over the shipped views took.
      homeCards: vaultViewCards,
      homeLayout: defaultHomeLayout,
      homeRefreshHours: 2,
      appFont: null,
      terminalFont: null,
      appFontSize: 18,
      terminalFontSize: 15,
      fontScale: 100,
      notifyWhenWaiting: true,
      brainGlow: true,
    })
  })

  it('a file without home cards reads as the cards over the shipped views and two hours', async () => {
    await writeFile(
      file,
      JSON.stringify({
        ...defaultConfig,
        homeCards: undefined,
        homeLayout: undefined,
        homeRefreshHours: undefined,
      }),
    )
    const stored = await loadStoredConfig(file)
    expect(stored.homeCards).toEqual(vaultViewCards)
    expect(stored.homeLayout).toEqual(defaultHomeLayout)
    expect(stored.homeRefreshHours).toBe(2)
  })

  it('is the default when there is no file', async () => {
    expect(await loadStoredConfig(file)).toEqual(defaultConfig)
  })
})

describe('setConfig', () => {
  it('keeps the variables when another setting changes', async () => {
    const context = contextFor()
    await handleMessage('config.set', { patch: { env: { SYNAPSE_X: '1' } } }, context)
    await handleMessage('config.set', { patch: { workDir: '/w' } }, context)
    expect(await loadStoredConfig(file)).toMatchObject({ workDir: '/w', env: { SYNAPSE_X: '1' } })
  })

  it('refuses a variable with a name no shell takes, and too many variables', async () => {
    const context = contextFor()
    for (const env of [{ 'BAD NAME': '1' }, { '1X': '1' }, { 'A=B': '1' }, { '': '1' }]) {
      await expect(handleMessage('config.set', { patch: { env } }, context)).rejects.toMatchObject({
        code: 'bad_request',
      })
    }
    const many = Object.fromEntries(Array.from({ length: 65 }, (_, i) => [`V${i}`, 'x']))
    await expect(
      handleMessage('config.set', { patch: { env: many } }, context),
    ).rejects.toMatchObject({
      code: 'bad_request',
    })
  })

  it('a config file without defaultEfforts reads as none', async () => {
    await writeFile(file, JSON.stringify({ ...defaultConfig, defaultEfforts: undefined }))
    expect((await loadStoredConfig(file)).defaultEfforts).toEqual({})
  })

  it('a default effort is saved and read back', async () => {
    const context = contextFor()
    await handleMessage(
      'config.set',
      { patch: { defaultEfforts: { Claude: 'high', Opencode: 'max' } } },
      context,
    )
    expect((await loadStoredConfig(file)).defaultEfforts).toEqual({
      Claude: 'high',
      Opencode: 'max',
    })
  })

  it('a Codex default of extreme is refused', async () => {
    const context = contextFor()
    await expect(
      handleMessage('config.set', { patch: { defaultEfforts: { Codex: 'extreme' } } }, context),
    ).rejects.toMatchObject({ code: 'bad_request' })
    expect((await loadStoredConfig(file)).defaultEfforts).toEqual({})
  })

  it('home cards and the interval are saved and read back', async () => {
    const context = contextFor()
    const homeCards = [
      {
        id: 'open-prs',
        pipeline: 'Open_Prs',
        title: 'Open PRs',
        input: null,
        view: {
          layout: 'list',
          items: 'prs',
          title: 'title',
          link: 'url',
          tone: 'state_tone',
          link2: 'build_url',
          link2Label: 'Build',
          details: 'last_comment',
          detailsLabel: 'Last comment',
          group: 'kind',
        },
      },
      {
        id: 'vault_counts-2',
        pipeline: 'Vault_Counts',
        title: 'Vault',
        input: { repo: 'synapse' },
        view: { layout: 'tiles', tiles: [{ field: 'notes', label: 'Notes', tone: 'notes_tone' }] },
      },
      {
        id: 'digest',
        pipeline: 'Digest',
        title: 'Digest',
        input: 'today',
        view: { layout: 'text' },
      },
    ]
    await handleMessage('config.set', { patch: { homeCards, homeRefreshHours: 5 } }, context)
    const stored = await loadStoredConfig(file)
    expect(stored.homeCards).toEqual(homeCards)
    expect(stored.homeRefreshHours).toBe(5)
  })

  it('a second link or details without a label, or an empty tone, is refused', async () => {
    const context = contextFor()
    const list = { layout: 'list', items: 'prs', title: 'title' }
    const views = [
      { ...list, link2: 'build_url' },
      { ...list, link2: 'build_url', link2Label: 'x'.repeat(41) },
      { ...list, details: 'last_comment' },
      { ...list, details: 'last_comment', detailsLabel: 'x'.repeat(41) },
      { ...list, details: '', detailsLabel: 'Last comment' },
      { ...list, tone: '' },
      { layout: 'tiles', tiles: [{ field: 'notes', label: 'Notes', tone: '' }] },
    ]
    for (const view of views) {
      const card = { id: 'open-prs', pipeline: 'Open_Prs', title: 'Open PRs', input: null, view }
      await expect(
        handleMessage('config.set', { patch: { homeCards: [card] } }, context),
      ).rejects.toMatchObject({ code: 'bad_request' })
    }
  })

  it('a card with a bad id, or an interval of 0, is refused', async () => {
    const context = contextFor()
    const card = (id: string) => ({
      id,
      pipeline: 'Open_Prs',
      title: 'Open PRs',
      input: null,
      view: { layout: 'text' },
    })
    for (const id of ['', '../x', 'a/b', 'a.b', 'x'.repeat(65)]) {
      await expect(
        handleMessage('config.set', { patch: { homeCards: [card(id)] } }, context),
      ).rejects.toMatchObject({ code: 'bad_request' })
    }
    for (const homeRefreshHours of [0, 169, 1.5]) {
      await expect(
        handleMessage('config.set', { patch: { homeRefreshHours } }, context),
      ).rejects.toMatchObject({ code: 'bad_request' })
    }
    const stored = await loadStoredConfig(file)
    expect(stored.homeCards).toEqual(vaultViewCards)
    expect(stored.homeRefreshHours).toBe(2)
  })

  it('a home layout is saved and read back, and keeps ids it does not know', async () => {
    const context = contextFor()
    const homeLayout = {
      left: ['tasks-open', 'needs-attention', 'from-a-newer-version'],
      right: ['continue', 'pipelines', 'an-old-card'],
    }
    await handleMessage('config.set', { patch: { homeLayout } }, context)
    expect((await loadStoredConfig(file)).homeLayout).toEqual(homeLayout)
  })

  it('a file from before the code graph went reads, without its repositories', async () => {
    const old = {
      ...defaultConfig,
      graphRepos: { 'synapse@main': '/r' },
      homeLayout: {
        left: ['needs-attention', 'continue'],
        right: ['vault', 'pipelines', 'code-graph'],
      },
    }
    await writeFile(file, JSON.stringify(old))
    const stored = await loadStoredConfig(file)
    expect(stored).not.toHaveProperty('graphRepos')
    // The layout keeps the id as one it does not know; the page does not draw it.
    expect(stored.homeLayout.right).toEqual([
      ...vaultViewCards.map((card) => card.id),
      'pipelines',
      'code-graph',
    ])
  })

  it('a stored layout with the Vault card gets the cards over the shipped views in its place, once', async () => {
    const mine = {
      id: 'open-prs',
      pipeline: 'Open_Prs',
      title: 'Open PRs',
      input: null,
      view: { layout: 'text' },
    }
    await writeFile(
      file,
      JSON.stringify({
        ...defaultConfig,
        homeCards: [mine],
        homeLayout: { left: ['vault', 'needs-attention'], right: ['continue', 'open-prs'] },
      }),
    )
    const ids = vaultViewCards.map((card) => card.id)
    const migrated = await loadStoredConfig(file)
    expect(migrated.homeLayout).toEqual({
      left: [...ids, 'needs-attention'],
      right: ['continue', 'open-prs'],
    })
    expect(migrated.homeCards).toEqual([mine, ...vaultViewCards])

    // Once the person removes a card and the config is saved, it does not come back.
    const context = contextFor()
    const fewer = migrated.homeCards.filter((card) => card.id !== 'tasks-open')
    const layout = {
      left: migrated.homeLayout.left.filter((id) => id !== 'tasks-open'),
      right: migrated.homeLayout.right,
    }
    await handleMessage('config.set', { patch: { homeCards: fewer, homeLayout: layout } }, context)
    const again = await loadStoredConfig(file)
    expect(again.homeCards).toEqual(fewer)
    expect(again.homeLayout).toEqual(layout)
  })

  it('a card of its own with the id vault keeps its place, and a card already there is not added twice', async () => {
    const own = {
      id: 'vault',
      pipeline: 'Vault_Counts',
      title: 'Vault',
      input: null,
      view: { layout: 'text' },
    }
    await writeFile(
      file,
      JSON.stringify({
        ...defaultConfig,
        homeCards: [own],
        homeLayout: { left: ['vault'], right: [] },
      }),
    )
    expect(await loadStoredConfig(file)).toMatchObject({
      homeCards: [own],
      homeLayout: { left: ['vault'], right: [] },
    })

    const kept = vaultViewCards[3]!
    await writeFile(
      file,
      JSON.stringify({
        ...defaultConfig,
        homeCards: [{ ...kept, title: 'My open tasks' }],
        homeLayout: { left: ['tasks-open'], right: ['vault'] },
      }),
    )
    const stored = await loadStoredConfig(file)
    expect(stored.homeLayout).toEqual({
      left: ['tasks-open'],
      right: ['designs-discussing', 'ready-without-task', 'open-questions', 'tasks-in-review'],
    })
    expect(stored.homeCards.map((card) => card.title)).toEqual([
      'My open tasks',
      'Discussing',
      'Ready, not yet compiled',
      'Open questions',
      'Awaiting review',
    ])
  })

  it('a home layout with an id twice, more than 64 ids or a bad id, and a card with a built-in id, are refused', async () => {
    const context = contextFor()
    const many = Array.from({ length: 65 }, (_, i) => `card-${i}`)
    const layouts = [
      { left: ['vault', 'continue'], right: ['vault'] },
      { left: ['continue', 'continue'], right: [] },
      { left: many, right: [] },
      { left: many.slice(0, 33), right: many.slice(33) },
      { left: ['a/b'], right: [] },
      { left: [''], right: [] },
    ]
    for (const homeLayout of layouts) {
      await expect(
        handleMessage('config.set', { patch: { homeLayout } }, context),
      ).rejects.toMatchObject({ code: 'bad_request' })
    }
    const card = {
      id: 'pipelines',
      pipeline: 'Open_Prs',
      title: 'Open PRs',
      input: null,
      view: { layout: 'text' },
    }
    await expect(
      handleMessage('config.set', { patch: { homeCards: [card] } }, context),
    ).rejects.toMatchObject({ code: 'bad_request' })
    const stored = await loadStoredConfig(file)
    expect(stored.homeLayout).toEqual(defaultHomeLayout)
    expect(stored.homeCards).toEqual(vaultViewCards)
  })

  it('view and report cards are kept, and a card with two sources or none is refused', async () => {
    const context = contextFor()
    const view = { layout: 'list', items: 'rows', title: 'frontmatter.title' }
    const card = { id: 'tasks-open', vaultView: 'Tasks_Open', title: 'Open tasks', view }
    const report = {
      id: 'status',
      vaultReport: 'Status',
      title: 'Status',
      view: { ...view, group: 'section' },
    }
    await handleMessage('config.set', { patch: { homeCards: [card, report] } }, context)
    expect((await loadStoredConfig(file)).homeCards).toEqual([card, report])
    const refused = [
      [
        { ...card, id: 'c', pipeline: 'Open_Prs', input: null },
        'a card shows one of a pipeline, a view or a report',
      ],
      [
        { ...report, id: 'c', vaultView: 'Tasks_Open' },
        'a card shows one of a pipeline, a view or a report',
      ],
      [
        { id: 'c', title: 'C', input: null, view },
        'a card names its pipeline, its view or its report',
      ],
      [{ ...card, id: 'c', vaultView: '../Tasks_Open' }, 'a card names its view by its id'],
      [{ ...report, id: 'c', vaultReport: '../Status' }, 'a card names its report by its id'],
    ] as const
    for (const [bad, message] of refused) {
      await expect(
        handleMessage('config.set', { patch: { homeCards: [bad] } }, context),
      ).rejects.toMatchObject({ code: 'bad_request', message: expect.stringContaining(message) })
    }
    expect((await loadStoredConfig(file)).homeCards).toEqual([card, report])
  })

  it('keeps at most eight recent vaults', async () => {
    const context = contextFor()
    const nine = Array.from({ length: 9 }, (_, i) => `/v${i}`)
    await expect(
      handleMessage('config.set', { patch: { recentVaults: nine } }, context),
    ).rejects.toMatchObject({ code: 'bad_request' })
  })

  it('fonts are saved, read back and cleared', async () => {
    const context = contextFor()
    await handleMessage(
      'config.set',
      { patch: { appFont: '"Fira Code", Menlo', terminalFont: 'Iosevka' } },
      context,
    )
    expect(await loadStoredConfig(file)).toMatchObject({
      appFont: '"Fira Code", Menlo',
      terminalFont: 'Iosevka',
    })
    await handleMessage('config.set', { patch: { appFont: null } }, context)
    expect(await loadStoredConfig(file)).toMatchObject({ appFont: null, terminalFont: 'Iosevka' })
    await handleMessage('config.set', { patch: { terminalFont: null } }, context)
    expect(await loadStoredConfig(file)).toMatchObject({ appFont: null, terminalFont: null })
  })

  it('the sizes and the scale are saved and read back', async () => {
    const context = contextFor()
    await handleMessage(
      'config.set',
      { patch: { appFontSize: 20, terminalFontSize: 12, fontScale: 150 } },
      context,
    )
    expect(await loadStoredConfig(file)).toMatchObject({
      appFontSize: 20,
      terminalFontSize: 12,
      fontScale: 150,
    })
  })

  it('notifies when a run waits unless the setting is turned off, and keeps it off', async () => {
    const old = { ...defaultConfig } as Record<string, unknown>
    delete old.notifyWhenWaiting
    await writeFile(file, JSON.stringify(old))
    expect(await loadStoredConfig(file)).toMatchObject({ notifyWhenWaiting: true })

    const context = contextFor()
    await handleMessage('config.set', { patch: { notifyWhenWaiting: false } }, context)
    expect(await loadStoredConfig(file)).toMatchObject({ notifyWhenWaiting: false })
    await handleMessage('config.set', { patch: { appFontSize: 20 } }, context)
    expect(await loadStoredConfig(file)).toMatchObject({ notifyWhenWaiting: false })
  })

  it('lets the icon of the brain glow unless the setting is turned off, and keeps it off', async () => {
    const old = { ...defaultConfig } as Record<string, unknown>
    delete old.brainGlow
    await writeFile(file, JSON.stringify(old))
    expect(await loadStoredConfig(file)).toMatchObject({ brainGlow: true })

    const context = contextFor()
    await handleMessage('config.set', { patch: { brainGlow: false } }, context)
    expect(await loadStoredConfig(file)).toMatchObject({ brainGlow: false })
    await handleMessage('config.set', { patch: { appFontSize: 20 } }, context)
    expect(await loadStoredConfig(file)).toMatchObject({ brainGlow: false })
  })

  it('an invalid font setting is refused and the file is left as it was', async () => {
    const context = contextFor()
    await handleMessage('config.set', { patch: { appFont: 'Menlo', fontScale: 120 } }, context)
    const before = await readFile(file, 'utf8')
    const patches = [
      { appFont: 'a;b' },
      { terminalFont: 'url(x)' },
      { appFont: '' },
      { appFontSize: 9 },
      { terminalFontSize: 41 },
      { fontScale: 49 },
      { fontScale: 100.5 },
    ]
    for (const patch of patches) {
      await expect(handleMessage('config.set', { patch }, context)).rejects.toMatchObject({
        code: 'bad_request',
      })
    }
    expect(await readFile(file, 'utf8')).toBe(before)
  })

  it('a file written before the fonts existed reads as the defaults', async () => {
    const old = { ...defaultConfig } as Record<string, unknown>
    for (const key of ['appFont', 'terminalFont', 'appFontSize', 'terminalFontSize', 'fontScale'])
      delete old[key]
    await writeFile(file, JSON.stringify(old))
    expect(await loadStoredConfig(file)).toMatchObject({
      appFont: null,
      terminalFont: null,
      appFontSize: 18,
      terminalFontSize: 15,
      fontScale: 100,
    })
  })
})

describe('the work directory in force', () => {
  const at = (env: Record<string, string>, home = '/h') => ({ env, home })

  it('is the variable of the app, else of the server, else the saved one, else the default', async () => {
    expect((await loadConfig(file, at({}))).workDir).toBe(join('/h', '.cache', 'synapse', 'work'))
    expect((await loadConfig(file, at({ SYNAPSE_WORK_DIR: '/started' }))).workDir).toBe('/started')

    await writeFile(file, JSON.stringify({ ...defaultConfig, workDir: '/saved' }))
    expect((await loadConfig(file, at({}))).workDir).toBe('/saved')
    expect((await loadConfig(file, at({ SYNAPSE_WORK_DIR: '/started' }))).workDir).toBe('/started')

    await writeFile(
      file,
      JSON.stringify({ ...defaultConfig, workDir: '/saved', env: { SYNAPSE_WORK_DIR: '/app' } }),
    )
    expect((await loadConfig(file, at({ SYNAPSE_WORK_DIR: '/started' }))).workDir).toBe('/app')
  })

  it('is none only when there is no home to put the default in', async () => {
    expect((await loadConfig(file, at({}, ''))).workDir).toBeNull()
  })

  it('does not replace the saved one when another setting is changed', async () => {
    const context = contextFor()
    context.environment.env.SYNAPSE_WORK_DIR = '/started'
    await handleMessage('config.set', { patch: { workDir: '/saved' } }, context)
    const answer = (await handleMessage(
      'config.set',
      { patch: { defaultHarness: 'Codex' } },
      context,
    )) as {
      config: { workDir: string }
    }
    expect(answer.config.workDir).toBe('/started')
    expect((await loadStoredConfig(file)).workDir).toBe('/saved')
  })

  it('is not from an empty variable', async () => {
    expect((await loadConfig(file, at({ SYNAPSE_WORK_DIR: '' }))).workDir).toBe(
      join('/h', '.cache', 'synapse', 'work'),
    )
  })
})
