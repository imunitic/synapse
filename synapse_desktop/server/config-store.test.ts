import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { defaultConfig, defaultHomeLayout } from '../shared/calls.ts'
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
      homeCards: [],
      homeLayout: defaultHomeLayout,
      homeRefreshHours: 2,
      appFont: null,
      terminalFont: null,
      appFontSize: 18,
      terminalFontSize: 15,
      fontScale: 100,
      notifyWhenWaiting: true,
    })
  })

  it('a file without home cards reads as none and two hours', async () => {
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
    expect(stored.homeCards).toEqual([])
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
    expect(stored.homeCards).toEqual([])
    expect(stored.homeRefreshHours).toBe(2)
  })

  it('a home layout is saved and read back, and keeps ids it does not know', async () => {
    const context = contextFor()
    const homeLayout = {
      left: ['vault', 'needs-attention', 'from-a-newer-version'],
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
    expect(stored.homeLayout.right).toEqual(['vault', 'pipelines', 'code-graph'])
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
      id: 'vault',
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
    expect(stored.homeCards).toEqual([])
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
