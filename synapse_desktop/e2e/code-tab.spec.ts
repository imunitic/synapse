import { execFileSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { basename, join } from 'node:path'
import type { CodeIndexState } from '../shared/transport.ts'
import { overrideBus } from './bus.ts'
import { expect, test, type Page } from './fixtures.ts'
import { launchCard, openLaunch, openSection, sidePanel, world } from './helpers.ts'

function commitAll(dir: string, message: string) {
  const git = (...args: string[]) =>
    execFileSync('git', ['-c', 'user.name=A', '-c', 'user.email=a@example.com', ...args], {
      cwd: dir,
    })
  git('add', '-A')
  git('commit', '-q', '-m', message)
}

// A repository with one commit. No file of it is in a language with a grammar, so that nothing is
// fetched when its index is built.
function repository(): string {
  const dir = mkdtempSync(join(tmpdir(), 'sd-code-'))
  execFileSync('git', ['init', '-q', '-b', 'main'], { cwd: dir })
  mkdirSync(join(dir, 'docs'))
  writeFileSync(join(dir, 'docs', 'guide.txt'), 'one\n')
  writeFileSync(join(dir, 'notes.txt'), 'two\n')
  commitAll(dir, 'first')
  return dir
}

async function startShellIn(page: Page, folder: string) {
  await page.goto('/')
  await openLaunch(page)
  await page.getByLabel('Start in').fill(folder)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await expect(page.getByRole('tab', { name: 'Shell 1' })).toBeVisible()
}

const toggle = (page: Page) => page.getByRole('button', { name: /^Show or hide the changes/ })
const sidebar = (page: Page) => page.getByRole('complementary', { name: 'Changes' })
const indexes = (page: Page) => sidebar(page).getByRole('list', { name: 'Code indexes' })
const arrow = (page: Page) => sidebar(page).getByRole('button', { name: 'Refresh the code index' })
const tree = (page: Page) => sidebar(page).getByRole('tree')
const row = (page: Page, name: string) =>
  tree(page)
    .getByRole('treeitem', { name, exact: true })
    .locator(':scope > .action-row > .area-row')
const item = (page: Page, name: string) => tree(page).getByRole('treeitem', { name, exact: true })

async function openCodeTab(page: Page, folder: string) {
  await startShellIn(page, folder)
  await toggle(page).click()
  await sidebar(page).getByRole('tab', { name: 'Code' }).click()
}

async function addRepository(page: Page, folder: string) {
  await sidebar(page).getByRole('button', { name: 'Add a repository' }).click()
  await sidebar(page).getByLabel('Repository to add').fill(folder)
  await page.keyboard.press('Enter')
  await expect(sidebar(page).getByRole('button', { name: `Remove ${folder}` })).toBeVisible()
}

test('a terminal session has the Code tab, and the page of a run has not', async ({ page }) => {
  const dir = repository()
  try {
    await openCodeTab(page, dir)
    await expect(sidebar(page).getByRole('tab')).toHaveText(['Changes', 'Git', 'Code', 'Activity'])
    await expect(sidebar(page).getByRole('button', { name: /^Folder: / })).toBeVisible()

    await openSection(page, 'Executions')
    await sidePanel(page).locator('.list-row[data-execution="exec-fixture1"] .list-item').click()
    await expect(page.getByRole('heading', { level: 1, name: 'exec-fixture1' })).toBeVisible()
    await toggle(page).click()
    await expect(sidebar(page).getByRole('tab')).toHaveText(['Changes', 'Activity'])
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('a repository without an index is built, and one that is behind is refreshed', async ({
  page,
}) => {
  const dir = repository()
  try {
    await openCodeTab(page, dir)
    await expect(indexes(page)).toContainText(basename(dir))
    await expect(indexes(page)).toContainText('No code index yet.')
    await indexes(page).getByRole('button', { name: 'Build' }).click()
    await expect(indexes(page)).toHaveCount(0, { timeout: 15_000 })
    await expect(sidebar(page).getByRole('alert')).toHaveCount(0)
    // All of so small a repository is one cluster in one area, both named after its top folder.
    await expect(row(page, '(root)')).toContainText('1 cluster, 2 files')
    await row(page, '(root)').click()
    await row(page, '(root)').nth(1).click()
    await expect(item(page, 'guide.txt')).toBeVisible()
    await expect(item(page, 'notes.txt')).toBeVisible()

    writeFileSync(join(dir, 'docs', 'more.txt'), 'three\n')
    commitAll(dir, 'second')
    // The states are read again when the window comes back into use.
    await page.evaluate(() => window.dispatchEvent(new Event('focus')))
    await expect(indexes(page)).toContainText('The index is behind the checkout.')
    // It can still be read.
    await expect(item(page, 'guide.txt')).toBeVisible()
    await expect(item(page, 'more.txt')).toHaveCount(0)
    await indexes(page).getByRole('button', { name: 'Refresh' }).click()
    // What was open stays open, with what is new in it.
    await expect(item(page, 'more.txt')).toBeVisible({ timeout: 15_000 })
    await expect(indexes(page)).toHaveCount(0, { timeout: 15_000 })
    await expect(sidebar(page).getByRole('alert')).toHaveCount(0)

    writeFileSync(join(dir, 'docs', 'third.txt'), 'four\n')
    commitAll(dir, 'third')
    await arrow(page).click()
    await expect(item(page, 'third.txt')).toBeVisible({ timeout: 15_000 })
    await expect(indexes(page)).toHaveCount(0, { timeout: 15_000 })
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('the arrow refreshes the chosen index when it is behind or missing, and only reads one that is current', async ({
  page,
}) => {
  const dir = repository()
  const other = repository()
  let state: CodeIndexState['state'] = 'behind'
  const refreshed: string[] = []
  await overrideBus(
    page,
    {
      'code.states': async (_real, params) => {
        // Longer than the button turns at the least, so that only the index can keep it turning.
        await new Promise((resolve) => setTimeout(resolve, 700))
        const states = (params as { folders: string[] }).folders.map((folder) => ({
          folder,
          state: basename(folder) === basename(dir) ? state : 'behind',
          namespace: null,
          stamp: null,
          root: folder,
          error: null,
        }))
        return { result: { states } }
      },
    },
    {
      answers: {
        'code.refresh': (params) => {
          refreshed.push(basename((params as { folder: string }).folder))
          state = 'running'
          return { result: null }
        },
      },
    },
  )
  try {
    await openCodeTab(page, dir)
    await addRepository(page, other)
    await expect(indexes(page).getByRole('listitem')).toHaveCount(2)
    for (const stale of ['behind', 'missing'] as const) {
      state = stale
      refreshed.length = 0
      await arrow(page).click()
      await expect(indexes(page)).toContainText('Building the index…')
      expect(refreshed).toEqual([basename(dir)])
      await page.waitForTimeout(1000)
      await expect(arrow(page)).toHaveAttribute('aria-busy', 'true')
      state = 'current'
      await expect(arrow(page)).toHaveAttribute('aria-busy', 'false', { timeout: 10_000 })
      await expect(indexes(page).getByRole('listitem')).toHaveCount(1)
    }

    refreshed.length = 0
    await arrow(page).click()
    await expect(arrow(page)).toHaveAttribute('aria-busy', 'true')
    await expect(arrow(page)).toHaveAttribute('aria-busy', 'false')
    expect(refreshed).toEqual([])
  } finally {
    rmSync(dir, { recursive: true, force: true })
    rmSync(other, { recursive: true, force: true })
  }
})

test('a folder outside git says so, alone and beside a repository', async ({ page }) => {
  const outside = mkdtempSync(join(tmpdir(), 'sd-plain-'))
  const dir = repository()
  try {
    await openCodeTab(page, outside)
    await expect(sidebar(page)).toContainText('No folder here is in a git repository.')
    await expect(indexes(page)).toHaveCount(0)

    await addRepository(page, dir)
    const lines = indexes(page).getByRole('listitem')
    await expect(lines).toHaveCount(2)
    await expect(lines.nth(0)).toContainText('Not in a git repository.')
    await expect(lines.nth(0).getByRole('button')).toHaveCount(0)
    await expect(lines.nth(1)).toContainText('No code index yet.')
    await expect(sidebar(page)).not.toContainText('No folder here is in a git repository.')
  } finally {
    rmSync(outside, { recursive: true, force: true })
    rmSync(dir, { recursive: true, force: true })
  }
})

test('the repository chosen in the Code tab is the one of the Git tab', async ({ page }) => {
  const dir = repository()
  const other = repository()
  try {
    await openCodeTab(page, dir)
    await addRepository(page, other)
    const choice = sidebar(page).getByRole('button', { name: `Show the code of ${other}` })
    await expect(choice).toHaveAttribute('aria-pressed', 'false')
    await choice.click()
    await expect(choice).toHaveAttribute('aria-pressed', 'true')
    await sidebar(page).getByRole('tab', { name: 'Git' }).click()
    await expect(
      sidebar(page).getByRole('button', { name: `Show the commits of ${other}` }),
    ).toHaveAttribute('aria-pressed', 'true')
  } finally {
    rmSync(dir, { recursive: true, force: true })
    rmSync(other, { recursive: true, force: true })
  }
})

test('a refresh that runs is followed until it ends, but not while the tab is hidden', async ({
  page,
}) => {
  const dir = repository()
  let now: Partial<CodeIndexState> = { state: 'running', namespace: null }
  let reads = 0
  await overrideBus(page, {
    // The real refresh of the repository changes nothing here: the states are the ones below.
    'code.states': (_real, params) => {
      reads += 1
      const states = (params as { folders: string[] }).folders.map((folder) => ({
        folder,
        state: 'current',
        namespace: 'widget@main',
        stamp: '2026-12-15 10:26 abc',
        root: folder,
        error: null,
        ...now,
      }))
      return { result: { states } }
    },
  })
  try {
    await openCodeTab(page, dir)
    await expect(indexes(page)).toContainText('Building the index…')
    await expect(indexes(page).getByRole('button')).toHaveCount(0)

    now = { state: 'running' }
    await expect(indexes(page)).toContainText('Refreshing the index…')

    await sidebar(page).getByRole('tab', { name: 'Changes' }).click()
    const before = reads
    // Longer than the time between two reads.
    await page.waitForTimeout(4000)
    expect(reads).toBe(before)

    now = { state: 'failed', namespace: null, error: 'no files to index' }
    await sidebar(page).getByRole('tab', { name: 'Code' }).click()
    await expect(indexes(page).getByRole('alert')).toHaveText('no files to index')
    await expect(indexes(page).getByRole('button', { name: 'Try again' })).toBeVisible()

    now = { state: 'behind', error: 'the disk is full' }
    await arrow(page).click()
    await expect(indexes(page).getByRole('alert')).toContainText('the disk is full')

    now = {}
    const again = arrow(page)
    // A click while the button still turns does nothing.
    await expect(again).toHaveAttribute('aria-busy', 'false')
    await again.click()
    await expect(indexes(page)).toHaveCount(0)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('the answer for other folders is let go', async ({ page }) => {
  const dir = repository()
  const other = repository()
  let release: () => void = () => undefined
  const held = new Promise<void>((resolve) => {
    release = resolve
  })
  let answered = false
  await overrideBus(page, {
    'code.states': async (_real, params) => {
      const { folders } = params as { folders: string[] }
      const late = folders.length === 1
      if (late) await held
      const states = folders.map((folder) => ({
        folder,
        state: late ? 'failed' : 'missing',
        namespace: null,
        stamp: null,
        root: folder,
        error: late ? 'the late answer' : null,
      }))
      answered ||= late
      return { result: { states } }
    },
  })
  try {
    await openCodeTab(page, dir)
    await expect(sidebar(page)).toContainText('Reading the code index…')
    await addRepository(page, other)
    await expect(indexes(page).getByRole('listitem')).toHaveCount(2)
    release()
    await expect.poll(() => answered).toBe(true)
    await page.waitForTimeout(300)
    await expect(indexes(page).getByRole('listitem')).toHaveCount(2)
    await expect(sidebar(page)).not.toContainText('the late answer')
  } finally {
    rmSync(dir, { recursive: true, force: true })
    rmSync(other, { recursive: true, force: true })
  }
})

// What the stand-in index holds under one area or cluster: one answer of `index show`.
interface Shown {
  // The area an area is in.
  parent?: string
  areas?: object[]
  clusters?: object[]
  files?: string[]
  reading_set?: string[]
}

const area = (key: string, more: object = {}) => ({
  key,
  name: basename(key),
  folder: key,
  parent: '',
  cluster_count: 1,
  file_count: 3,
  words: [],
  entry_symbols: [],
  uses: [],
  ...more,
})

const cluster = (key: string, inArea: string, more: object = {}) => ({
  key,
  name: basename(key),
  folder: key,
  area: inArea,
  file_count: 3,
  words: [],
  entry_symbols: [],
  uses: [],
  ...more,
})

const AREAS = [
  area('app', {
    cluster_count: 3,
    file_count: 81,
    words: ['window', 'tabs'],
    entry_symbols: ['Shell', 'startApp'],
    uses: ['shared', ''],
  }),
  area('shared'),
]

const SHOWN: Record<string, Shown> = {
  app: {
    parent: '',
    areas: [area('app/server', { parent: 'app' }), area('app/web', { parent: 'app' })],
  },
  'app/server': {
    parent: 'app',
    clusters: [cluster('app/server#bus', 'app/server', { name: 'bus' })],
  },
  'app/server#bus --cluster': {
    files: ['app/server/a.ts', 'app/server/b.ts', 'app/server/main.ts'],
    reading_set: ['app/server/main.ts'],
  },
  shared: { clusters: [cluster('shared', 'shared', { name: 'messages' })] },
}

// Answers the states and the index of every folder: the one named `other` has an area of its own.
// `commands` gets each index command asked for, without the namespace.
async function standInIndex(
  page: Page,
  options: {
    other?: string
    commands?: string[]
    state?: () => Partial<CodeIndexState>
    map?: () => object[]
    fails?: (command: string) => boolean
    // The answer to `index find` and `callers`, by the words of the command up to its flags.
    searches?: (command: string, namespace: string) => object | Promise<object>
  } = {},
) {
  await overrideBus(page, {
    'code.states': (_real, params) => ({
      result: {
        states: (params as { folders: string[] }).folders.map((folder) => ({
          folder,
          state: 'current',
          namespace: folder === options.other ? 'other@main' : 'widget@main',
          stamp: '2026-12-15 10:26 abc',
          root: folder,
          error: null,
          ...options.state?.(),
        })),
      },
    }),
    cli: async (real, params) => {
      const { args } = params as { args: string[] }
      if (args[0] === 'callers' || args[1] === 'find') {
        const words = args.slice(0, args[0] === 'callers' ? 2 : 3)
        const command = [...words, ...(args.includes('--defs') ? ['--defs'] : [])].join(' ')
        if (options.fails?.(`${command} in ${args.at(-1)}`) === true) {
          return { result: { code: 1, stdout: '', stderr: 'synapse-index: the disk is gone\n' } }
        }
        const answer = await options.searches?.(command, args.at(-1) ?? '')
        return { result: { code: 0, stdout: JSON.stringify(answer), stderr: '' } }
      }
      if (args[0] !== 'index') return { result: real }
      const namespace = args.at(-1)
      const command = args
        .slice(1, -2)
        .filter((one) => one !== '--json')
        .join(' ')
      options.commands?.push(command)
      if (options.fails?.(command) === true) {
        return { result: { code: 1, stdout: '', stderr: 'synapse-index: the disk is gone\n' } }
      }
      const areas =
        namespace === 'other@main'
          ? [area('lib', { words: ['shelf'] })]
          : (options.map?.() ?? AREAS)
      const answer =
        command === 'map' ? { repo: 'r', branch: 'main', areas } : SHOWN[command.slice(5)]
      return { result: { code: 0, stdout: JSON.stringify(answer), stderr: '' } }
    },
  })
}

test('the areas open down to the files of a cluster, each level read once', async ({ page }) => {
  const dir = repository()
  const commands: string[] = []
  await standInIndex(page, { commands })
  try {
    await openCodeTab(page, dir)
    await expect(tree(page).getByRole('treeitem')).toHaveCount(2)
    await expect(row(page, 'app')).toContainText('3 clusters, 81 files')
    await expect(row(page, 'app').getByTitle('window, tabs')).toBeVisible()
    await expect(row(page, 'app')).not.toContainText('startApp')

    await row(page, 'app').click()
    await expect(item(page, 'app')).toHaveAttribute('aria-expanded', 'true')
    await expect(row(page, 'app')).toContainText(
      'Entry symbols: Shell, startApp · Uses: shared, (root)',
    )
    await row(page, 'server').click()
    await row(page, 'bus').click()
    const files = item(page, 'bus').getByRole('group').getByRole('treeitem')
    await expect(files.locator('.area-name')).toHaveText(['main.ts', 'a.ts', 'b.ts'])
    await expect(files.nth(0)).toContainText('read first')
    await expect(files.nth(1)).not.toContainText('read first')
    await expect(files.nth(1).getByTitle('app/server/a.ts')).toBeVisible()

    // Shut and opened again, and after another tab of the sidebar, nothing is read a second time.
    await row(page, 'app').click()
    await expect(tree(page).getByRole('treeitem')).toHaveCount(2)
    await row(page, 'app').click()
    await expect(files).toHaveCount(3)
    await sidebar(page).getByRole('tab', { name: 'Changes' }).click()
    await sidebar(page).getByRole('tab', { name: 'Code' }).click()
    await expect(files).toHaveCount(3)
    expect(commands).toEqual([
      'map',
      'show app',
      'show app/server',
      'show app/server#bus --cluster',
    ])
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('the tree is walked with the keyboard', async ({ page }) => {
  const dir = repository()
  await standInIndex(page)
  try {
    await openCodeTab(page, dir)
    await item(page, 'app').focus()
    await page.keyboard.press('ArrowDown')
    await expect(item(page, 'shared')).toBeFocused()
    await page.keyboard.press('ArrowUp')
    await page.keyboard.press('ArrowRight')
    await expect(item(page, 'app')).toHaveAttribute('aria-expanded', 'true')
    await expect(item(page, 'server')).toBeVisible()
    await expect(item(page, 'app')).toBeFocused()
    await page.keyboard.press('ArrowRight')
    await expect(item(page, 'server')).toBeFocused()
    await page.keyboard.press('Enter')
    await expect(item(page, 'bus')).toBeVisible()
    await page.keyboard.press('Enter')
    await expect(item(page, 'bus')).toHaveCount(0)
    await page.keyboard.press('End')
    await expect(item(page, 'shared')).toBeFocused()
    await page.keyboard.press('ArrowUp')
    await expect(item(page, 'web')).toBeFocused()
    // Tab leaves the tree from the row it is on, and comes back to it.
    await expect(tree(page).locator('[role="treeitem"][tabindex="0"]')).toHaveCount(1)
    await expect(item(page, 'web')).toHaveAttribute('tabindex', '0')
    await page.keyboard.press('ArrowLeft')
    await expect(item(page, 'app')).toBeFocused()
    await page.keyboard.press('ArrowLeft')
    await expect(item(page, 'app')).toHaveAttribute('aria-expanded', 'false')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('the tree is of the repository chosen, and what is open in each is kept', async ({ page }) => {
  const dir = repository()
  const other = repository()
  await standInIndex(page, { other })
  try {
    await openCodeTab(page, dir)
    await row(page, 'app').click()
    await expect(item(page, 'server')).toBeVisible()
    await addRepository(page, other)
    await expect(item(page, 'server')).toBeVisible()
    await sidebar(page)
      .getByRole('button', { name: `Show the code of ${other}` })
      .click()
    await expect(item(page, 'lib')).toBeVisible()
    await expect(tree(page).getByRole('treeitem')).toHaveCount(1)
    await expect(tree(page)).toHaveAccessibleName(`Areas of ${basename(other)}`)
    await sidebar(page)
      .getByRole('button', { name: `Show the code of ${dir}` })
      .click()
    await expect(item(page, 'server')).toBeVisible()
  } finally {
    rmSync(dir, { recursive: true, force: true })
    rmSync(other, { recursive: true, force: true })
  }
})

test('a level that cannot be read says why and is read again when asked', async ({ page }) => {
  const dir = repository()
  let broken = 'map'
  await standInIndex(page, { fails: (command) => command === broken })
  try {
    await openCodeTab(page, dir)
    const alert = sidebar(page).getByRole('alert')
    await expect(alert).toHaveText('synapse-index: the disk is gone')
    broken = 'show app'
    await sidebar(page).getByRole('button', { name: 'Read again', exact: true }).click()
    await row(page, 'app').click()
    await expect(item(page, 'app').getByRole('alert')).toHaveText('synapse-index: the disk is gone')
    await expect(item(page, 'shared')).toBeVisible()
    broken = ''
    await item(page, 'app').getByRole('button', { name: 'Read again' }).press('Enter')
    await expect(item(page, 'server')).toBeVisible()
    await expect(alert).toHaveCount(0)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('the tree is read again when a refresh ends, and when asked', async ({ page }) => {
  const dir = repository()
  let state: Partial<CodeIndexState> = { state: 'running' }
  let areas = AREAS
  await standInIndex(page, { state: () => state, map: () => areas })
  try {
    await openCodeTab(page, dir)
    await expect(indexes(page)).toContainText('Refreshing the index…')
    await row(page, 'app').click()
    await expect(item(page, 'server')).toBeVisible()

    areas = [...AREAS, area('tools')]
    state = {}
    await expect(item(page, 'tools')).toBeVisible({ timeout: 10_000 })
    await expect(item(page, 'server')).toBeVisible()

    areas = [...AREAS, area('scripts')]
    await arrow(page).click()
    await expect(item(page, 'scripts')).toBeVisible()
    await expect(item(page, 'tools')).toHaveCount(0)
    await expect(item(page, 'server')).toBeVisible()
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('the tree and an open search are read again when the index changed while it stayed current', async ({
  page,
}) => {
  const dir = repository()
  let state: Partial<CodeIndexState> = {}
  let areas = AREAS
  let found = 'app/old.ts'
  const commands: string[] = []
  await standInIndex(page, {
    commands,
    state: () => state,
    map: () => areas,
    searches: () => ({ ...NONE_FOUND, files: [file(found)] }),
  })
  // What the page does when its window comes back into use.
  const comeBack = async () => {
    const answered = page.waitForTimeout(500)
    await page.evaluate(() => window.dispatchEvent(new Event('focus')))
    await answered
  }
  try {
    await openCodeTab(page, dir)
    await row(page, 'app').click()
    await expect(item(page, 'server')).toBeVisible()
    const before = commands.length
    await comeBack()
    expect(commands).toHaveLength(before)

    areas = [...AREAS, area('tools')]
    state = { stamp: '2026-12-15 10:31 def' }
    await comeBack()
    await expect(item(page, 'tools')).toBeVisible()
    await expect(item(page, 'server')).toBeVisible()

    await searchBox(page).fill('app')
    await expect(results(page)).toContainText('app/old.ts')
    found = 'app/new.ts'
    state = { stamp: '2026-12-15 10:40 fed' }
    await comeBack()
    await expect(results(page)).toContainText('app/new.ts')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

const searchBox = (page: Page) => sidebar(page).getByLabel('Search the code')
const results = (page: Page) => sidebar(page).getByRole('group', { name: 'Search results' })
const searchFor = (page: Page, mode: string) =>
  sidebar(page).getByLabel('What to search for').selectOption(mode)

const NONE_FOUND = {
  files: [],
  areas: [],
  clusters: [],
  more: { files: false, areas: false, clusters: false },
}

const file = (path: string) => ({
  path,
  cluster: 'app/server#bus',
  cluster_name: 'bus',
  area: 'app/server',
  area_name: 'server',
})

test('the four searches find files, areas, definitions and calls in a real index', async ({
  page,
}) => {
  const dir = repository()
  try {
    await openCodeTab(page, dir)
    await indexes(page).getByRole('button', { name: 'Build' }).click()
    await expect(row(page, '(root)')).toBeVisible({ timeout: 15_000 })

    await searchBox(page).fill('GUIDE')
    const hits = results(page).getByRole('listitem')
    await expect(hits).toHaveCount(1)
    await expect(hits).toContainText('docs/guide.txt')
    await expect(hits).toContainText('(root)')
    await expect(tree(page)).toHaveCount(0)
    // One repository needs no heading.
    await expect(results(page).getByRole('heading')).toHaveCount(0)
    await searchBox(page).fill('no such file')
    await expect(results(page)).toHaveText('Nothing found.')

    await searchFor(page, 'Symbols')
    await searchBox(page).fill('render')
    await searchBox(page).press('Enter')
    const noGrammar =
      "No grammar for this repository's languages. The synapse-grammar skill adds one."
    await expect(results(page)).toHaveText(noGrammar)
    await searchFor(page, 'Callers')
    await searchBox(page).press('Enter')
    await expect(results(page)).toHaveText(noGrammar)

    // The same index as one with a grammar for the files would be, its lines counted from 0. Its one area has no words and no
    // entry symbols then either, since both come from comparing areas.
    const work = join(world().work, `${basename(dir)}@main`)
    writeFileSync(
      join(work, '_refs.tsv'),
      [
        'render\tdef\tfunction\tdocs/guide.txt:0\tfunction render() {',
        'render\tref\tcall\tnotes.txt:6\trender()',
        '',
      ].join('\n'),
    )

    await searchBox(page).press('Enter')
    await expect(hits).toHaveCount(1)
    await expect(hits).toContainText('notes.txt:7')
    await expect(hits.getByTitle('render()')).toBeVisible()
    await expect(hits).toContainText('(root)')
    await searchFor(page, 'Symbols')
    await searchBox(page).press('Enter')
    await expect(hits).toHaveCount(1)
    await expect(hits).toContainText('docs/guide.txt:1')
    await expect(hits.getByTitle('function render() {')).toBeVisible()

    const index = JSON.parse(readFileSync(join(work, '_code_index.json'), 'utf8')) as {
      areas: { words: string[]; entry_symbols: string[] }[]
    }
    expect(index.areas).toMatchObject([{ words: [], entry_symbols: [] }])
    index.areas[0]!.words = ['draw']
    writeFileSync(join(work, '_code_index.json'), JSON.stringify(index))
    await searchFor(page, 'Areas')
    await searchBox(page).fill('draw')
    await expect(hits).toHaveCount(1)
    await expect(hits).toContainText('1 cluster, 2 files')
    await expect(hits.getByTitle('draw')).toBeVisible()

    await searchBox(page).press('Escape')
    await expect(searchBox(page)).toHaveValue('')
    await expect(results(page)).toHaveCount(0)
    await expect(row(page, '(root)')).toBeVisible()
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('files are searched from two characters, names only on Enter', async ({ page }) => {
  const dir = repository()
  const asked: string[] = []
  await standInIndex(page, {
    searches: (command) => {
      asked.push(command)
      return command.startsWith('callers')
        ? { name: 'x', rows: [], more: false, symbols: true }
        : {
            ...NONE_FOUND,
            files: [file('app/server/a.ts')],
            more: { ...NONE_FOUND.more, files: true },
          }
    },
  })
  try {
    await openCodeTab(page, dir)
    await expect(item(page, 'app')).toBeVisible()
    await searchBox(page).pressSequentially('a')
    // Longer than the wait after the last key.
    await page.waitForTimeout(600)
    expect(asked).toEqual([])
    await expect(item(page, 'app')).toBeVisible()
    await searchBox(page).pressSequentially('pp')
    await expect(results(page)).toContainText('More than 50: type more to narrow it.')
    expect(asked).toEqual(['index find app'])
    await searchBox(page).press('Backspace')
    await searchBox(page).press('Backspace')
    await expect(item(page, 'app')).toBeVisible()
    await searchBox(page).fill('-tests')
    await expect(results(page).getByRole('alert')).toHaveText("A search cannot start with '-'.")
    expect(asked).toEqual(['index find app'])

    await searchFor(page, 'Symbols')
    await searchBox(page).fill('startApp')
    await page.waitForTimeout(600)
    expect(asked).toEqual(['index find app'])
    await expect(item(page, 'app')).toBeVisible()
    await searchBox(page).press('Enter')
    await expect(results(page)).toHaveText('Nothing found.')
    await searchFor(page, 'Callers')
    await searchBox(page).press('Enter')
    await expect(results(page)).toHaveText('Nothing found.')
    expect(asked).toEqual(['index find app', 'callers startApp --defs', 'callers startApp'])

    await searchBox(page).fill('')
    await expect(item(page, 'app')).toBeVisible()
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('each repository answers in its own group, and one that fails leaves the other', async ({
  page,
}) => {
  const dir = repository()
  const other = repository()
  let broken = false
  await standInIndex(page, {
    other,
    fails: (command) => broken && command.endsWith('in other@main'),
    searches: (_command, namespace) => ({
      ...NONE_FOUND,
      files: [file(namespace === 'other@main' ? 'lib/main.ts' : 'app/main.ts')],
    }),
  })
  try {
    await openCodeTab(page, dir)
    await addRepository(page, other)
    await searchBox(page).fill('main')
    const first = results(page).getByRole('region', { name: basename(dir) })
    const second = results(page).getByRole('region', { name: basename(other) })
    await expect(first.getByRole('heading')).toHaveText(basename(dir))
    await expect(first.getByRole('listitem')).toContainText('app/main.ts')
    await expect(second.getByRole('heading')).toHaveText(basename(other))
    await expect(second.getByRole('listitem')).toContainText('lib/main.ts')

    broken = true
    await searchBox(page).fill('main.ts')
    await expect(second.getByRole('alert')).toHaveText('synapse-index: the disk is gone')
    await expect(first.getByRole('listitem')).toContainText('app/main.ts')
  } finally {
    rmSync(dir, { recursive: true, force: true })
    rmSync(other, { recursive: true, force: true })
  }
})

test('the answer to an earlier search is let go', async ({ page }) => {
  const dir = repository()
  let release: () => void = () => undefined
  const held = new Promise<void>((resolve) => {
    release = resolve
  })
  let answered = false
  await standInIndex(page, {
    searches: async (command) => {
      if (command !== 'index find old') return { ...NONE_FOUND, files: [file('app/new.ts')] }
      await held
      answered = true
      return { ...NONE_FOUND, files: [file('app/old.ts')] }
    },
  })
  try {
    await openCodeTab(page, dir)
    await searchBox(page).fill('old')
    await expect(results(page)).toHaveText('Searching…')
    await searchBox(page).fill('new')
    await expect(results(page)).toContainText('app/new.ts')
    release()
    await expect.poll(() => answered).toBe(true)
    await page.waitForTimeout(300)
    await expect(results(page)).toContainText('app/new.ts')
    await expect(results(page)).not.toContainText('app/old.ts')
  } finally {
    release()
    rmSync(dir, { recursive: true, force: true })
  }
})

test('an area or a cluster found opens in the tree of its repository', async ({ page }) => {
  const dir = repository()
  const other = repository()
  await standInIndex(page, {
    other,
    searches: (_command, namespace) =>
      namespace === 'other@main'
        ? NONE_FOUND
        : {
            ...NONE_FOUND,
            areas: [area('app/server', { parent: 'app' })],
            clusters: [cluster('app/server#bus', 'app/server', { name: 'bus' })],
          },
  })
  try {
    await openCodeTab(page, dir)
    await addRepository(page, other)
    await sidebar(page)
      .getByRole('button', { name: `Show the code of ${other}` })
      .click()
    await expect(item(page, 'lib')).toBeVisible()

    await searchFor(page, 'Areas')
    await searchBox(page).fill('server')
    await results(page).getByRole('button', { name: 'bus', exact: true }).click()
    await expect(item(page, 'bus')).toBeFocused()
    await expect(item(page, 'main.ts')).toBeVisible()
    await expect(item(page, 'app')).toHaveAttribute('aria-expanded', 'true')
    await expect(results(page)).toHaveCount(0)
    await expect(searchBox(page)).toHaveValue('')
    await expect(
      sidebar(page).getByRole('button', { name: `Show the code of ${dir}` }),
    ).toHaveAttribute('aria-pressed', 'true')

    await searchBox(page).fill('server')
    await results(page).getByRole('button', { name: 'server', exact: true }).click()
    await expect(item(page, 'server')).toBeFocused()
    await expect(item(page, 'server')).toHaveAttribute('aria-expanded', 'true')
  } finally {
    rmSync(dir, { recursive: true, force: true })
    rmSync(other, { recursive: true, force: true })
  }
})

// Puts the files that the stand-in index names in the repository, each of five lines.
function writeIndexed(dir: string) {
  mkdirSync(join(dir, 'app', 'server'), { recursive: true })
  for (const name of ['a.ts', 'b.ts', 'main.ts']) {
    const lines = [1, 2, 3, 4, 5].map((n) => `const line${n} = '${name}'\n`)
    writeFileSync(join(dir, 'app', 'server', name), lines.join(''))
  }
}

async function openBus(page: Page) {
  await row(page, 'app').click()
  await row(page, 'server').click()
  await row(page, 'bus').click()
}

const site = (path: string, line: number) => ({
  ...file(path),
  role: 'ref',
  kind: 'call',
  line,
  text: 'startApp()',
})

const view = (page: Page, path: string) => page.getByRole('dialog', { name: path, exact: true })

test('a file opens from the tree and from a search, and a call at its line', async ({ page }) => {
  const dir = repository()
  writeIndexed(dir)
  await standInIndex(page, {
    searches: (command) =>
      command.startsWith('callers')
        ? { name: 'startApp', rows: [site('app/server/b.ts', 3)], more: false, symbols: true }
        : { ...NONE_FOUND, files: [file('app/server/a.ts')] },
  })
  try {
    await openCodeTab(page, dir)
    await openBus(page)
    await row(page, 'main.ts').click()
    const main = view(page, 'app/server/main.ts')
    await expect(main).toContainText("const line1 = 'main.ts'")
    await expect(main).toContainText(basename(dir))
    await expect(main.locator('.cm-marked-line')).toHaveCount(0)
    await page.keyboard.press('Escape')
    await expect(page.getByRole('dialog')).toHaveCount(0)

    await item(page, 'a.ts').focus()
    await page.keyboard.press('Enter')
    await expect(view(page, 'app/server/a.ts')).toContainText("const line1 = 'a.ts'")
    await page.keyboard.press('Escape')

    await searchBox(page).fill('a.ts')
    const hit = results(page).getByRole('button', { name: 'app/server/a.ts', exact: true })
    await expect(hit.getByTitle('In the area server')).toContainText('bus')
    await hit.click()
    await expect(view(page, 'app/server/a.ts')).toBeVisible()
    await page.keyboard.press('Escape')
    // The search is still there.
    await expect(searchBox(page)).toHaveValue('a.ts')

    await searchFor(page, 'Callers')
    await searchBox(page).fill('startApp')
    await searchBox(page).press('Enter')
    await results(page).getByRole('button', { name: 'app/server/b.ts:3', exact: true }).click()
    await expect(view(page, 'app/server/b.ts').locator('.cm-marked-line')).toHaveText(
      "const line3 = 'b.ts'",
    )
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('a file that cannot be shown says why under its row', async ({ page }) => {
  const dir = repository()
  writeIndexed(dir)
  rmSync(join(dir, 'app', 'server', 'a.ts'))
  writeFileSync(join(dir, 'app', 'server', 'b.ts'), Buffer.from([1, 0, 2]))
  writeFileSync(join(dir, 'app', 'server', 'main.ts'), Buffer.alloc(5 * 1024 * 1024 + 1, 'a'))
  await standInIndex(page)
  try {
    await openCodeTab(page, dir)
    await openBus(page)
    await row(page, 'a.ts').click()
    await expect(item(page, 'a.ts').getByRole('alert')).toHaveText(
      'there is no file app/server/a.ts',
    )
    await row(page, 'b.ts').click()
    await expect(item(page, 'b.ts').getByRole('alert')).toContainText('This is a binary file')
    await expect(item(page, 'a.ts').getByRole('alert')).toHaveCount(0)
    await row(page, 'main.ts').click()
    await expect(item(page, 'main.ts').getByRole('alert')).toContainText('This file is over 5 MB')
    await expect(page.getByRole('dialog')).toHaveCount(0)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('an open file stays open when the index is refreshed under it', async ({ page }) => {
  const dir = repository()
  writeIndexed(dir)
  let state: Partial<CodeIndexState> = { state: 'running' }
  let shown = AREAS
  await standInIndex(page, { state: () => state, map: () => shown })
  try {
    await openCodeTab(page, dir)
    await openBus(page)
    await row(page, 'main.ts').click()
    const main = view(page, 'app/server/main.ts')
    await expect(main).toBeVisible()
    // The area the file was chosen in is gone after the refresh.
    shown = [area('tools')]
    state = {}
    await expect(sidebar(page).locator('.area-name', { hasText: 'tools' })).toBeAttached({
      timeout: 10_000,
    })
    await expect(sidebar(page).locator('.area-name', { hasText: 'main.ts' })).toHaveCount(0)
    await expect(main).toContainText("const line1 = 'main.ts'")
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('a question goes into the prompt of the agent, which the person sends', async ({ page }) => {
  const dir = repository()
  const other = repository()
  await standInIndex(page, {
    other,
    searches: () => ({
      name: 'startApp',
      rows: [site('app/main.ts', 7)],
      more: false,
      symbols: true,
    }),
  })
  const terminal = page.locator('.terminal-view:not([hidden]) .terminal-host')
  const ask = (name: string) =>
    sidebar(page).getByRole('button', { name: `Ask the agent about ${name}`, exact: true })
  try {
    await page.goto('/')
    await openLaunch(page)
    const card = launchCard(page, 'Claude Code')
    await card.getByLabel('Another folder').fill(dir)
    await card.getByRole('button', { name: 'Start' }).click()
    await expect(terminal).toContainText('STUB claude args:')
    await toggle(page).click()
    await sidebar(page).getByRole('tab', { name: 'Code' }).click()

    await row(page, 'shared').hover()
    await ask('shared').click()
    // The row itself was not chosen.
    await expect(item(page, 'shared')).toHaveAttribute('aria-expanded', 'false')
    await expect(terminal).toContainText('Explain the area shared')
    await expect(terminal.locator('textarea')).toBeFocused()
    // Longer than the stand-in takes to answer a line.
    await page.waitForTimeout(500)
    await expect(terminal).not.toContainText('typed:')
    await page.keyboard.press('Enter')
    await expect(terminal).toContainText('typed: Explain the area shared')

    await searchFor(page, 'Symbols')
    await searchBox(page).fill('startApp')
    await searchBox(page).press('Enter')
    await ask('app/main.ts:7').click()
    await page.keyboard.press('Enter')
    await expect(terminal).toContainText('typed: startApp (app/main.ts:7)')

    // An added repository is named by its whole path, which the agent has to be told.
    await addRepository(page, other)
    await searchFor(page, 'Callers')
    await searchBox(page).press('Enter')
    const added = results(page).getByRole('region', { name: basename(other) })
    await added.getByRole('button', { name: 'Ask the agent about app/main.ts:7' }).click()
    await page.keyboard.press('Enter')
    await expect
      .poll(async () => (await terminal.innerText()).replace(/\s/g, ''))
      .toContain(`typed:${other}/app/main.ts:7`)

    // Typed in the first row, it is shown there, but the agent still works in its own repository.
    await sidebar(page)
      .getByRole('button', { name: `Remove ${other}` })
      .click()
    await sidebar(page)
      .getByRole('button', { name: `Folder: ${dir}. Change it` })
      .click()
    await sidebar(page).getByLabel('Folder to look at').fill(other)
    await page.keyboard.press('Enter')
    // Before the new folder shows, the key would go to the search of the old one.
    await expect(
      sidebar(page).getByRole('button', { name: `Folder: ${other}. Change it` }),
    ).toBeVisible()
    await searchBox(page).press('Escape')
    await row(page, 'lib').hover()
    await ask('lib').click()
    await page.keyboard.press('Enter')
    await expect
      .poll(async () => (await terminal.innerText()).replace(/\s/g, ''))
      .toContain(`synapseindexshow'lib'--namespace'other@main'`)
  } finally {
    rmSync(dir, { recursive: true, force: true })
    rmSync(other, { recursive: true, force: true })
  }
})

test('nothing is asked in a shell, where no agent runs', async ({ page }) => {
  const dir = repository()
  await standInIndex(page)
  try {
    await openCodeTab(page, dir)
    await row(page, 'app').hover()
    const ask = sidebar(page).getByRole('button', { name: 'Ask the agent about app', exact: true })
    await expect(ask).toBeVisible()
    await expect(ask).toBeDisabled()
    await expect(ask).toHaveAttribute('title', 'No agent runs in this terminal.')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})
